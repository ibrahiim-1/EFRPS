"""Emulator-only authenticated device-registration bridge.

Standalone loopback HTTP service. It reuses Slice A registration storage
contracts and refuses live projects, credential fallback, and cross-owner or
cross-installation token transfers.

Auth emulator ``accounts:lookup`` resolves an account. It is not proof that
the emulator issued the token or that the token is cryptographically
authentic. The installed Auth emulator accepts some unsigned tokens by
decoding ``user_id``. This bridge still requires lookup, then applies
audience, issuer, expiry, tenant, and identity-agreement checks. Decoded
claims alone never authorize a request. A well-formed unsigned token whose
claims match an existing account can still pass; that is an emulator
limitation, not production authentication. Lookup also does not prove
possession of an FCM registration token.
"""

from __future__ import annotations

import base64
import json
import os
import threading
import urllib.error
import urllib.request
from dataclasses import dataclass
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable, Mapping, Protocol
from urllib.parse import urlparse

from .caretaker_emergency_alert_push import (
    ANDROID_APPLICATION_ID,
    OwnershipTransferRejected,
    RegistrationConflict,
    deactivate_android_device_registration_outcome,
    registration_document_id,
    upsert_android_device_registration,
)
from .emulator_storage import (
    EmulatorFirestoreStorage,
    _NoRedirect,
    format_emulator_netloc,
    require_emulator_destination,
)
from .errors import PublicationValidationError
from .storage import RecordStorage
from .validation import require_safe_patient_id

UPSERT_PATH = '/v1/device-registrations:upsert'
DEACTIVATE_PATH = '/v1/device-registrations:deactivate'
MAX_BODY_BYTES = 8192
MAX_TOKEN_CHARS = 4096
_LOOPBACK_BIND = frozenset({'127.0.0.1', 'localhost', '::1'})
DEDICATED_PROJECT_ID = 'demo-efrps-accounts'
DEDICATED_AUTH_EMULATOR = '127.0.0.1:9260'
DEDICATED_FIRESTORE_EMULATOR = '127.0.0.1:8260'
DEFAULT_BRIDGE_HOST = '127.0.0.1'
DEFAULT_BRIDGE_PORT = 18260
_ISSUER_PREFIX = 'https://securetoken.google.com/'

_UPSERT_FIELDS = frozenset({
    'projectId',
    'androidAppId',
    'installationId',
    'registrationToken',
    'ownerUid',
})
_DEACTIVATE_FIELDS = frozenset({
    'projectId',
    'androidAppId',
    'installationId',
    'bindingGeneration',
    'ownerUid',
})


class BridgeError(Exception):
    def __init__(self, status: int, code: str):
        super().__init__(code)
        self.status = status
        self.code = code


class EmulatorTokenVerifier(Protocol):
    def verify(self, id_token: str) -> str:
        """Return the lookup ``localId`` after token consistency checks.

        Decoded claims alone must not be returned as the caller.
        """


def uid_from_accounts_lookup(payload: Mapping[str, Any] | None) -> str:
    """Read ``localId`` from an Auth ``accounts:lookup`` body.

    Ignores any caller-supplied JWT claims. A missing or ambiguous user list
    is an authentication failure.
    """
    if not isinstance(payload, Mapping):
        raise BridgeError(401, 'unauthenticated')
    users = payload.get('users')
    if not isinstance(users, list) or len(users) != 1 or not isinstance(users[0], Mapping):
        raise BridgeError(401, 'unauthenticated')
    local_id = users[0].get('localId')
    if not isinstance(local_id, str) or not local_id.strip():
        raise BridgeError(401, 'unauthenticated')
    try:
        return require_safe_patient_id(local_id)
    except PublicationValidationError:
        raise BridgeError(401, 'unauthenticated') from None


def decode_jwt_payload_unverified(token: str) -> dict[str, Any]:
    """Parse a JWT payload without checking its signature.

    This is not authentication. Callers must already have an
    ``accounts:lookup`` result and must not treat this dict as the caller.
    """
    parts = str(token or '').split('.')
    if len(parts) != 3 or not parts[0] or not parts[1]:
        raise BridgeError(401, 'unauthenticated')
    try:
        padded = parts[1] + '=' * (-len(parts[1]) % 4)
        raw = base64.urlsafe_b64decode(padded.encode('ascii'))
        payload = json.loads(raw.decode('utf-8'))
    except (ValueError, UnicodeError, json.JSONDecodeError):
        raise BridgeError(401, 'unauthenticated') from None
    if not isinstance(payload, dict):
        raise BridgeError(401, 'unauthenticated')
    return payload


def enforce_emulator_token_consistency(
    claims: Mapping[str, Any],
    *,
    project_id: str,
    lookup_uid: str,
    now: datetime,
) -> None:
    """Reject a lookup hit whose token claims do not match this demo project.

    Does not verify a signature. The lookup ``localId`` is the only identity
    that can proceed, and only when audience, issuer, expiry, tenant, and
    ``sub`` / ``user_id`` agree with it.
    """
    if claims.get('aud') != project_id:
        raise BridgeError(401, 'unauthenticated')
    if claims.get('iss') != f'{_ISSUER_PREFIX}{project_id}':
        raise BridgeError(401, 'unauthenticated')
    exp = claims.get('exp')
    if isinstance(exp, bool) or not isinstance(exp, int):
        raise BridgeError(401, 'unauthenticated')
    if exp <= int(now.timestamp()):
        raise BridgeError(401, 'unauthenticated')
    firebase = claims.get('firebase')
    if firebase is not None:
        if not isinstance(firebase, dict):
            raise BridgeError(401, 'unauthenticated')
        tenant = firebase.get('tenant')
        if tenant not in (None, ''):
            raise BridgeError(401, 'unauthenticated')
    sub = claims.get('sub')
    user_id = claims.get('user_id')
    if (
        not isinstance(sub, str)
        or not isinstance(user_id, str)
        or sub != user_id
        or sub != lookup_uid
    ):
        raise BridgeError(401, 'unauthenticated')


class EmulatorAccountsLookupVerifier:
    """Resolve an ID token through Auth emulator ``accounts:lookup``.

    Lookup success is emulator account-resolution evidence. The Auth emulator
    can accept an unsigned token by reading ``user_id``; that does not prove
    the emulator issued the token or that any signature is valid. This class
    still requires lookup, then checks audience, issuer, expiry, tenant, and
    identity agreement. The returned uid is the lookup ``localId``, never a
    claim used on its own. It does not prove FCM token possession.

    ``lookup_response`` is an injectable double. When it is set, no network
    client is constructed. The dedicated service launcher does not use it.
    """

    def __init__(
        self,
        *,
        project_id: str,
        auth_emulator_host: str,
        now: Callable[[], datetime] | None = None,
        lookup_response: Callable[[str], Mapping[str, Any] | None] | None = None,
    ):
        project, hostname, port = require_emulator_destination(
            project_id=project_id, emulator_host=auth_emulator_host
        )
        self.project_id = project
        self.hostname = hostname
        self.port = port
        self._now = now or (lambda: datetime.now(timezone.utc))
        self._lookup_response = lookup_response
        netloc = format_emulator_netloc(hostname, port)
        self._url = (
            f'http://{netloc}'
            '/identitytoolkit.googleapis.com/v1/accounts:lookup?key=fake-api-key'
        )
        self._opener = None
        if lookup_response is None:
            if project != DEDICATED_PROJECT_ID or netloc != DEDICATED_AUTH_EMULATOR:
                raise PublicationValidationError(
                    'Auth lookup client for the registration bridge must use '
                    f'{DEDICATED_PROJECT_ID} at {DEDICATED_AUTH_EMULATOR}.'
                )
            self._opener = urllib.request.build_opener(
                urllib.request.ProxyHandler({}),
                _NoRedirect,
            )

    def verify(self, id_token: str) -> str:
        token = str(id_token or '')
        if not token or any(ch in token for ch in '\r\n\x00'):
            raise BridgeError(401, 'unauthenticated')
        lookup_uid = uid_from_accounts_lookup(self._lookup(token))
        claims = decode_jwt_payload_unverified(token)
        enforce_emulator_token_consistency(
            claims,
            project_id=self.project_id,
            lookup_uid=lookup_uid,
            now=self._now(),
        )
        return lookup_uid

    def _lookup(self, token: str) -> Mapping[str, Any] | None:
        if self._lookup_response is not None:
            return self._lookup_response(token)
        opener = self._opener
        if opener is None:
            raise BridgeError(401, 'unauthenticated')
        parsed = urlparse(self._url)
        if parsed.scheme != 'http' or not parsed.hostname:
            raise BridgeError(401, 'unauthenticated')
        body = json.dumps({'idToken': token}).encode('utf-8')
        request = urllib.request.Request(
            self._url,
            data=body,
            headers={'Content-Type': 'application/json'},
            method='POST',
        )
        try:
            with opener.open(request, timeout=15) as response:
                raw = response.read().decode('utf-8')
                status = response.status
                payload = json.loads(raw) if raw else None
        except urllib.error.HTTPError as exc:
            exc.read()
            raise BridgeError(401, 'unauthenticated') from None
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
            raise BridgeError(401, 'unauthenticated') from None
        if status != 200:
            raise BridgeError(401, 'unauthenticated')
        return payload


def public_registration(record) -> dict[str, Any]:
    """Registration result with the token and ownership fingerprint removed."""
    return {
        'registrationDocId': record.registration_doc_id,
        'ownerUid': record.owner_uid,
        'platform': record.platform,
        'projectId': record.project_id,
        'androidAppId': record.android_app_id,
        'installationId': record.installation_id,
        'bindingGeneration': record.binding_generation,
        'active': record.active,
        'createdAt': record.created_at,
        'updatedAt': record.updated_at,
    }


def _require_object(body: Any, allowed: frozenset[str]) -> dict[str, Any]:
    if not isinstance(body, dict):
        raise BridgeError(400, 'invalid_argument')
    extra = set(body) - allowed
    if extra:
        raise BridgeError(400, 'invalid_argument')
    return body


def _require_matching_binding(body: Mapping[str, Any], *, project_id: str) -> None:
    raw_project = body.get('projectId')
    raw_app = body.get('androidAppId')
    if not isinstance(raw_project, str) or raw_project.strip() != project_id:
        raise BridgeError(400, 'project_mismatch')
    if not isinstance(raw_app, str) or raw_app.strip() != ANDROID_APPLICATION_ID:
        raise BridgeError(400, 'app_mismatch')


def _owner_from_body(body: Mapping[str, Any], verified_uid: str) -> str:
    if 'ownerUid' not in body:
        return verified_uid
    raw = body.get('ownerUid')
    if not isinstance(raw, str):
        raise BridgeError(400, 'invalid_argument')
    try:
        declared = require_safe_patient_id(raw)
    except PublicationValidationError:
        raise BridgeError(400, 'invalid_argument') from None
    if declared != verified_uid:
        raise BridgeError(403, 'uid_mismatch')
    return verified_uid


def _require_active_caretaker(storage: RecordStorage, uid: str) -> None:
    stored = storage.get(f'users/{uid}')
    if stored is None:
        raise BridgeError(403, 'profile_ineligible')
    role = stored.data.get('role')
    status = stored.data.get('status')
    if role != 'caretaker' or status != 'active':
        raise BridgeError(403, 'profile_ineligible')


@dataclass
class PushRegistrationBridge:
    """Request handler. Storage writes use the validated emulator adapter."""

    project_id: str
    storage: RecordStorage
    verifier: EmulatorTokenVerifier
    now: Callable[[], datetime] | None = None

    def __post_init__(self) -> None:
        project, _host, _port = require_emulator_destination(
            project_id=self.project_id,
            emulator_host='127.0.0.1:9',
        )
        self.project_id = project

    def _clock(self) -> datetime:
        if self.now is not None:
            return self.now()
        return datetime.now(timezone.utc)

    def _verified_uid(self, id_token: str) -> str:
        if not id_token:
            raise BridgeError(401, 'unauthenticated')
        return self.verifier.verify(id_token)

    def upsert(self, *, id_token: str, body: Any) -> dict[str, Any]:
        payload = _require_object(body, _UPSERT_FIELDS)
        _require_matching_binding(payload, project_id=self.project_id)
        uid = self._verified_uid(id_token)
        _owner_from_body(payload, uid)
        _require_active_caretaker(self.storage, uid)
        installation_id = payload.get('installationId')
        token = payload.get('registrationToken')
        if not isinstance(installation_id, str) or not isinstance(token, str):
            raise BridgeError(400, 'invalid_argument')
        if len(token) > MAX_TOKEN_CHARS:
            raise BridgeError(400, 'invalid_argument')
        try:
            record = upsert_android_device_registration(
                self.storage,
                project_id=self.project_id,
                owner_uid=uid,
                installation_id=installation_id,
                registration_token=token,
                android_app_id=ANDROID_APPLICATION_ID,
                now=self._clock(),
                allow_ownership_transfer=False,
            )
        except OwnershipTransferRejected:
            raise BridgeError(409, 'ownership_conflict') from None
        except RegistrationConflict:
            raise BridgeError(409, 'conflict') from None
        except PublicationValidationError:
            raise BridgeError(400, 'invalid_argument') from None
        result = public_registration(record)
        if 'registrationToken' in result or record.registration_doc_id != registration_document_id(
            project_id=self.project_id,
            owner_uid=uid,
            installation_id=record.installation_id,
        ):
            raise BridgeError(500, 'invalid_argument')
        return result

    def deactivate(self, *, id_token: str, body: Any) -> dict[str, Any]:
        payload = _require_object(body, _DEACTIVATE_FIELDS)
        _require_matching_binding(payload, project_id=self.project_id)
        uid = self._verified_uid(id_token)
        _owner_from_body(payload, uid)
        # Cleanup stays available after the profile is inactive, changed role,
        # or removed. Upsert still requires an active caretaker. This does not
        # release token ownership.
        installation_id = payload.get('installationId')
        generation = payload.get('bindingGeneration')
        if not isinstance(installation_id, str):
            raise BridgeError(400, 'invalid_argument')
        if isinstance(generation, bool) or not isinstance(generation, int):
            raise BridgeError(400, 'invalid_argument')
        try:
            outcome = deactivate_android_device_registration_outcome(
                self.storage,
                project_id=self.project_id,
                owner_uid=uid,
                installation_id=installation_id,
                binding_generation=generation,
                now=self._clock(),
            )
        except PublicationValidationError:
            raise BridgeError(400, 'invalid_argument') from None
        deactivated = outcome in ('deactivated', 'already_inactive')
        return {
            'deactivated': deactivated,
            'outcome': outcome,
            'bindingGeneration': generation,
        }


def _json_response(handler: BaseHTTPRequestHandler, status: int, payload: dict) -> None:
    raw = json.dumps(payload).encode('utf-8')
    handler.send_response(status)
    handler.send_header('Content-Type', 'application/json')
    handler.send_header('Content-Length', str(len(raw)))
    handler.send_header('Cache-Control', 'no-store')
    handler.end_headers()
    handler.wfile.write(raw)


def _bearer_token(header_value: str | None) -> str:
    if not header_value:
        raise BridgeError(401, 'unauthenticated')
    prefix = 'Bearer '
    if not header_value.startswith(prefix):
        raise BridgeError(401, 'unauthenticated')
    token = header_value[len(prefix):]
    if not token or ' ' in token:
        raise BridgeError(401, 'unauthenticated')
    return token


def make_bridge_handler(bridge: PushRegistrationBridge):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = 'HTTP/1.1'

        def log_message(self, fmt: str, *args: Any) -> None:
            return

        def do_POST(self) -> None:  # noqa: N802
            try:
                self._post()
            except BridgeError as exc:
                _json_response(self, exc.status, {'error': exc.code})
            except Exception:
                _json_response(self, 400, {'error': 'invalid_argument'})

        def do_GET(self) -> None:  # noqa: N802
            _json_response(self, 405, {'error': 'method_not_allowed'})

        def _post(self) -> None:
            path = urlparse(self.path).path
            if path not in {UPSERT_PATH, DEACTIVATE_PATH}:
                raise BridgeError(404, 'not_found')
            length_raw = self.headers.get('Content-Length')
            if length_raw is None or not length_raw.isdigit():
                raise BridgeError(400, 'invalid_argument')
            length = int(length_raw)
            if length > MAX_BODY_BYTES:
                raise BridgeError(413, 'invalid_argument')
            raw = self.rfile.read(length)
            try:
                body = json.loads(raw.decode('utf-8'))
            except (UnicodeError, json.JSONDecodeError):
                raise BridgeError(400, 'invalid_argument') from None
            token = _bearer_token(self.headers.get('Authorization'))
            if path == UPSERT_PATH:
                result = bridge.upsert(id_token=token, body=body)
                _json_response(self, 200, result)
                return
            result = bridge.deactivate(id_token=token, body=body)
            _json_response(self, 200, result)

    return Handler


def require_loopback_bind(host: str, port: int) -> tuple[str, int]:
    hostname = str(host or '').strip().lower()
    if hostname.startswith('[') and hostname.endswith(']'):
        hostname = hostname[1:-1]
    if hostname not in _LOOPBACK_BIND:
        raise PublicationValidationError(
            f'Registration bridge must bind to loopback, got {host!r}.'
        )
    if not isinstance(port, int) or isinstance(port, bool) or not (0 <= port <= 65535):
        raise PublicationValidationError(f'Invalid bridge port: {port!r}.')
    return hostname, port


def serve_registration_bridge(
    bridge: PushRegistrationBridge,
    *,
    host: str = '127.0.0.1',
    port: int = 18260,
) -> ThreadingHTTPServer:
    """Bind a loopback HTTP server. Caller starts ``serve_forever``."""
    hostname, port = require_loopback_bind(host, port)
    server = ThreadingHTTPServer((hostname, port), make_bridge_handler(bridge))
    return server


def start_registration_bridge_thread(
    bridge: PushRegistrationBridge,
    *,
    host: str = '127.0.0.1',
    port: int = 0,
) -> tuple[ThreadingHTTPServer, threading.Thread]:
    server = serve_registration_bridge(bridge, host=host, port=port)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, thread


@dataclass(frozen=True)
class DedicatedBridgeConfig:
    """Executable service destinations. Not used by in-memory test doubles."""

    project_id: str
    auth_emulator_host: str
    firestore_emulator_host: str
    bind_host: str
    bind_port: int


def _exact_emulator_netloc(project_id: str, emulator_host: str) -> str:
    project, hostname, port = require_emulator_destination(
        project_id=project_id, emulator_host=emulator_host
    )
    if project != DEDICATED_PROJECT_ID:
        raise PublicationValidationError(
            f'Registration bridge accepts only {DEDICATED_PROJECT_ID}.'
        )
    return format_emulator_netloc(hostname, port)


def require_dedicated_bridge_config(
    *,
    project_id: str,
    auth_emulator_host: str,
    firestore_emulator_host: str,
    bind_host: str = DEFAULT_BRIDGE_HOST,
    bind_port: int = DEFAULT_BRIDGE_PORT,
) -> DedicatedBridgeConfig:
    """Validate the dedicated demo stack before any socket or network client.

    Accepts only ``demo-efrps-accounts``, Auth ``127.0.0.1:9260``, Firestore
    ``127.0.0.1:8260``, and a loopback listener. Other demo ports, including
    Auth ``9250``, and live destinations are rejected here.
    """
    auth_netloc = _exact_emulator_netloc(project_id, auth_emulator_host)
    firestore_netloc = _exact_emulator_netloc(project_id, firestore_emulator_host)
    if auth_netloc != DEDICATED_AUTH_EMULATOR:
        raise PublicationValidationError(
            f'Auth emulator must be {DEDICATED_AUTH_EMULATOR}, got {auth_netloc}.'
        )
    if firestore_netloc != DEDICATED_FIRESTORE_EMULATOR:
        raise PublicationValidationError(
            'Firestore emulator must be '
            f'{DEDICATED_FIRESTORE_EMULATOR}, got {firestore_netloc}.'
        )
    hostname, port = require_loopback_bind(bind_host, bind_port)
    return DedicatedBridgeConfig(
        project_id=DEDICATED_PROJECT_ID,
        auth_emulator_host=auth_netloc,
        firestore_emulator_host=firestore_netloc,
        bind_host=hostname,
        bind_port=port,
    )


def build_dedicated_registration_bridge(
    config: DedicatedBridgeConfig,
) -> PushRegistrationBridge:
    """Construct emulator clients only after ``require_dedicated_bridge_config``."""
    if (
        config.project_id != DEDICATED_PROJECT_ID
        or config.auth_emulator_host != DEDICATED_AUTH_EMULATOR
        or config.firestore_emulator_host != DEDICATED_FIRESTORE_EMULATOR
    ):
        raise PublicationValidationError(
            'Dedicated registration bridge config was not validated.'
        )
    storage = EmulatorFirestoreStorage(
        project_id=config.project_id,
        emulator_host=config.firestore_emulator_host,
    )
    verifier = EmulatorAccountsLookupVerifier(
        project_id=config.project_id,
        auth_emulator_host=config.auth_emulator_host,
    )
    return PushRegistrationBridge(
        project_id=config.project_id,
        storage=storage,
        verifier=verifier,
    )


@dataclass(frozen=True)
class StartedRegistrationBridge:
    server: ThreadingHTTPServer
    bridge: PushRegistrationBridge


def launch_dedicated_registration_bridge(
    *,
    project_id: str,
    auth_emulator_host: str,
    firestore_emulator_host: str,
    bind_host: str = DEFAULT_BRIDGE_HOST,
    bind_port: int = DEFAULT_BRIDGE_PORT,
) -> StartedRegistrationBridge:
    """Validate destinations, then construct clients, then bind the listener."""
    config = require_dedicated_bridge_config(
        project_id=project_id,
        auth_emulator_host=auth_emulator_host,
        firestore_emulator_host=firestore_emulator_host,
        bind_host=bind_host,
        bind_port=bind_port,
    )
    bridge = build_dedicated_registration_bridge(config)
    server = serve_registration_bridge(
        bridge, host=config.bind_host, port=config.bind_port
    )
    return StartedRegistrationBridge(server=server, bridge=bridge)


def dedicated_bridge_config_from_environ(
    environ: Mapping[str, str],
) -> DedicatedBridgeConfig:
    project_id = (
        environ.get('GCLOUD_PROJECT')
        or environ.get('GOOGLE_CLOUD_PROJECT')
        or ''
    ).strip()
    auth_host = (environ.get('FIREBASE_AUTH_EMULATOR_HOST') or '').strip()
    firestore_host = (environ.get('FIRESTORE_EMULATOR_HOST') or '').strip()
    bind_host = (
        environ.get('EFRPS_PUSH_REGISTRATION_BRIDGE_HOST') or DEFAULT_BRIDGE_HOST
    ).strip()
    port_raw = (
        environ.get('EFRPS_PUSH_REGISTRATION_BRIDGE_PORT') or str(DEFAULT_BRIDGE_PORT)
    ).strip()
    if not port_raw.isdigit():
        raise PublicationValidationError(
            f'Invalid bridge port: {port_raw!r}.'
        )
    return require_dedicated_bridge_config(
        project_id=project_id,
        auth_emulator_host=auth_host,
        firestore_emulator_host=firestore_host,
        bind_host=bind_host,
        bind_port=int(port_raw),
    )


def main(environ: Mapping[str, str] | None = None) -> None:
    """Start the dedicated loopback service. Does not open a client first."""
    source = os.environ if environ is None else environ
    config = dedicated_bridge_config_from_environ(source)
    started = launch_dedicated_registration_bridge(
        project_id=config.project_id,
        auth_emulator_host=config.auth_emulator_host,
        firestore_emulator_host=config.firestore_emulator_host,
        bind_host=config.bind_host,
        bind_port=config.bind_port,
    )
    server = started.server
    host, port = server.server_address[:2]
    print(
        f'push registration bridge listening on http://{host}:{port}',
        flush=True,
    )
    try:
        server.serve_forever()
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
