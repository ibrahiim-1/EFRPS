"""Opt-in real-Auth/real-FCM listener with isolated emulator storage.

Importing or parsing never opens credentials, binds a port, or calls Google.
Run manually only with explicit, distinct external Auth and FCM credentials.
Caretaker role is an operator-provisioned emulator fixture, not production
Firestore authorization. The launcher never seeds/promotes that profile.
"""

from __future__ import annotations

import json
import os
import socket
import sys
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Callable, Mapping

import firebase_admin
from firebase_admin import credentials

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fcm_enrollment_challenge_delivery import FcmEnrollmentChallengeDelivery
from ai.runtime.records.fcm_http_v1 import (
    FCM_PROJECT_ID, FCM_SEND_ENDPOINT, GoogleServiceAccountTokenProvider,
    UrllibFcmPoster, load_service_account_info, service_account_readiness,
)
from ai.runtime.records.production_auth_verifier import (
    PRODUCTION_AUTH_APP_NAME, ProductionAuthRejected, VerifiedFirebaseIdentity,
)
from ai.runtime.records.production_registration_confirmation import (
    PROPOSED_ENROLLMENT_CHALLENGE_POLICY, RegistrationConfirmationRejected,
    RegistrationConfirmationService, compose_production_registration_confirmation,
)
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, FIRESTORE_HOST, HOST, PORT, AuthenticatedEnrollmentRefused,
    parse_options, require_active_emulator_profile, require_caretaker_uid,
    require_firestore_host,
)

_REPO_ROOT = Path(__file__).resolve().parents[3]
_ACTIONS = {
    '/v1/proof-of-receipt-enrollments:begin': 'begin',
    '/v1/proof-of-receipt-enrollments:status': 'status',
    '/v1/proof-of-receipt-enrollments:confirm': 'confirm',
    '/v1/proof-of-receipt-enrollments:deactivate': 'deactivate',
}
MAX_BODY_BYTES = 8192
_POLICY = 'proposed_default'
_SWITCHES = frozenset({'--real-auth', '--real-delivery'})
_VALUES = frozenset({'--auth-credentials', '--fcm-credentials', '--caretaker-uid', '--policy'})


@dataclass(frozen=True, repr=False)
class AuthenticatedEnrollmentPlan:
    auth_credential_path: Path
    fcm_credential_path: Path
    caretaker_uid: str
    policy_name: str


def _external_path(raw: str | Path) -> Path:
    path = Path(raw)
    if not path.is_absolute():
        raise AuthenticatedEnrollmentRefused('external_credential_path_required')
    resolved = path.resolve()
    if resolved.is_relative_to(_REPO_ROOT):
        raise AuthenticatedEnrollmentRefused('external_credential_path_required')
    return resolved


def validate_plan(plan: AuthenticatedEnrollmentPlan) -> AuthenticatedEnrollmentPlan:
    auth_path = _external_path(plan.auth_credential_path)
    fcm_path = _external_path(plan.fcm_credential_path)
    if auth_path == fcm_path:
        raise AuthenticatedEnrollmentRefused('separate_credentials_required')
    uid = require_caretaker_uid(plan.caretaker_uid)
    if plan.policy_name != _POLICY:
        raise AuthenticatedEnrollmentRefused('policy_required')
    return AuthenticatedEnrollmentPlan(auth_path, fcm_path, uid, _POLICY)


def parse_authenticated_args(argv: list[str]) -> AuthenticatedEnrollmentPlan:
    options = parse_options(argv, switches=_SWITCHES, values=_VALUES)
    return validate_plan(AuthenticatedEnrollmentPlan(
        Path(options['--auth-credentials']), Path(options['--fcm-credentials']),
        options['--caretaker-uid'], options['--policy'],
    ))


def require_environment(environment: Mapping[str, str]) -> str:
    checked = require_firestore_host(environment.get('FIRESTORE_EMULATOR_HOST', ''))
    if (environment.get('FIREBASE_AUTH_EMULATOR_HOST', '').strip()
            or os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', '').strip()):
        raise AuthenticatedEnrollmentRefused('auth_emulator_rejected')
    return checked


def _require_fresh_auth_app() -> None:
    try:
        firebase_admin.get_app(PRODUCTION_AUTH_APP_NAME)
    except ValueError:
        return
    # The shared verifier otherwise reuses a named app's existing credential.
    raise AuthenticatedEnrollmentRefused('auth_app_already_initialized')


def load_separated_credentials(plan: AuthenticatedEnrollmentPlan) -> tuple[dict, dict]:
    """Only called after explicit opt-in, environment, bind, and profile checks."""
    plan = validate_plan(plan)
    if (plan.auth_credential_path.exists() and plan.fcm_credential_path.exists()
            and plan.auth_credential_path.samefile(plan.fcm_credential_path)):
        raise AuthenticatedEnrollmentRefused('separate_credentials_required')
    auth_info = load_service_account_info(plan.auth_credential_path)
    fcm_info = load_service_account_info(plan.fcm_credential_path)
    for info in (auth_info, fcm_info):
        readiness = service_account_readiness(info)
        if readiness != 'ready':
            code = {
                'project_mismatch': 'credential_project_rejected',
                'token_endpoint_rejected': 'credential_endpoint_rejected',
            }.get(readiness, 'credential_unavailable')
            raise AuthenticatedEnrollmentRefused(code)
    if auth_info['client_email'].strip().casefold() == fcm_info['client_email'].strip().casefold():
        raise AuthenticatedEnrollmentRefused('separate_credentials_required')
    return auth_info, fcm_info


class SelectedCaretakerVerifier:
    def __init__(self, inner: Any, uid: str) -> None:
        self.inner = inner
        self.uid = require_caretaker_uid(uid)

    def verify(self, id_token: str) -> VerifiedFirebaseIdentity:
        # Local rejection is not authentication; all other tokens go through
        # signature, issuer/audience, expiry, revocation and user-state checks.
        if isinstance(id_token, str) and id_token.startswith('mock:'):
            raise ProductionAuthRejected('unauthenticated')
        identity = self.inner.verify(id_token)
        if identity.uid != self.uid:
            raise RegistrationConfirmationRejected(403, 'uid_mismatch')
        return identity


def compose_authenticated_service(
    *, auth_credential: Any, storage: Any, delivery: Any, caretaker_uid: str,
    policy_name: str,
) -> RegistrationConfirmationService:
    uid = require_caretaker_uid(caretaker_uid)
    if policy_name != _POLICY:
        raise AuthenticatedEnrollmentRefused('policy_required')
    service = compose_production_registration_confirmation(
        credential=auth_credential, storage=storage, delivery=delivery,
        policy=PROPOSED_ENROLLMENT_CHALLENGE_POLICY,
    )
    service.verifier = SelectedCaretakerVerifier(service.verifier, uid)
    return service


def build_delivery(info: dict) -> FcmEnrollmentChallengeDelivery:
    return FcmEnrollmentChallengeDelivery(
        project_id=FCM_PROJECT_ID, endpoint=FCM_SEND_ENDPOINT,
        token_provider=GoogleServiceAccountTokenProvider(info),
        http_post=UrllibFcmPoster(),
    )


class AuthenticatedEnrollmentHandler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    actions = _ACTIONS

    def setup(self) -> None:
        self.request.settimeout(10)
        super().setup()

    def log_message(self, fmt: str, *args: Any) -> None:
        return

    def send_error(self, code: int, message=None, explain=None) -> None:
        self._send(code, {'error': 'invalid_request'})

    def do_GET(self) -> None:
        self._send(404, {'error': 'not_found'})

    def do_POST(self) -> None:
        action = self.actions.get(self.path)
        if action is None:
            self._send(404, {'error': 'not_found'})
            return
        authorization = self.headers.get_all('Authorization', [])
        if len(authorization) != 1 or not authorization[0].startswith('Bearer '):
            self._send(401, {'error': 'unauthenticated'})
            return
        token = authorization[0][7:]
        if not token or len(token) > 8192 or any(c in token for c in '\r\n\x00 '):
            self._send(401, {'error': 'unauthenticated'})
            return
        lengths = self.headers.get_all('Content-Length', [])
        if (len(lengths) != 1 or len(lengths[0]) > 4 or not lengths[0].isascii()
                or not lengths[0].isdigit() or self.headers.get('Transfer-Encoding')):
            self._send(400, {'error': 'invalid_argument'})
            return
        length = int(lengths[0])
        if not 0 < length <= MAX_BODY_BYTES:
            self._send(400, {'error': 'invalid_argument'})
            return
        try:
            raw = self.rfile.read(length)
            if len(raw) != length:
                self._send(400, {'error': 'invalid_argument'})
                return
            body = json.loads(raw.decode('utf-8'))
        except (UnicodeError, json.JSONDecodeError, RecursionError):
            self._send(400, {'error': 'invalid_argument'})
            return
        if not isinstance(body, dict):
            self._send(400, {'error': 'invalid_argument'})
            return
        try:
            status, payload = self.server.service.handle(action, id_token=token, body=body)
        except Exception:
            self._send(500, {'error': 'internal_failure'})
            return
        self._send(status, payload)

    def _send(self, status: int, payload: dict) -> None:
        encoded = json.dumps(payload).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(encoded)))
        self.send_header('Connection', 'close')
        self.end_headers()
        self.close_connection = True
        self.wfile.write(encoded)


class AuthenticatedEnrollmentServer(ThreadingHTTPServer):
    allow_reuse_address = False
    daemon_threads = True
    service: RegistrationConfirmationService

    def __init__(self) -> None:
        super().__init__((HOST, PORT), AuthenticatedEnrollmentHandler)

    def server_bind(self) -> None:
        if hasattr(socket, 'SO_EXCLUSIVEADDRUSE'):
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        super().server_bind()

    def handle_error(self, request, client_address) -> None:
        # Never print request bodies, bearer tokens, or raw exception text.
        return


def _delete_owned_auth_app() -> None:
    try:
        app = firebase_admin.get_app(PRODUCTION_AUTH_APP_NAME)
    except ValueError:
        return
    firebase_admin.delete_app(app)


def run_authenticated_enrollment(
    plan: AuthenticatedEnrollmentPlan, environment: Mapping[str, str],
    *, server_factory: Callable[[], Any] | None = None,
    service_wrapper: Callable[[RegistrationConfirmationService, Any], Any] | None = None,
) -> None:
    """Manual operation only. Tests replace every external boundary."""
    plan = validate_plan(plan)
    checked = require_environment(environment)
    _require_fresh_auth_app()
    try:
        server = (server_factory or AuthenticatedEnrollmentServer)()
    except OSError:
        raise AuthenticatedEnrollmentRefused('port_occupied') from None
    try:
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=checked)
        require_active_emulator_profile(storage, plan.caretaker_uid)
        auth_info, fcm_info = load_separated_credentials(plan)
        # Certificate is explicit: never ApplicationDefault or the FCM principal.
        auth_credential = credentials.Certificate(auth_info)
        server.service = compose_authenticated_service(
            auth_credential=auth_credential, storage=storage,
            delivery=build_delivery(fcm_info), caretaker_uid=plan.caretaker_uid,
            policy_name=plan.policy_name,
        )
        if service_wrapper is not None:
            server.service = service_wrapper(server.service, storage)
        http_port = getattr(server, 'server_port', PORT)
        print(
            'evidence_kind=authenticated_enrollment_demo identity=production_token_verifier '
            'role_source=operator_emulator_fixture delivery=fcm storage=firestore_emulator '
            f'http={HOST}:{http_port} firestore={checked} ownerUid={plan.caretaker_uid}',
            flush=True,
        )
        print('policy=proposed_default lifetime_seconds=300 not_an_approved_production_policy', flush=True)
        print(f'authenticated_enrollment_ready port={http_port} auth_access=not_yet_verified', flush=True)
        server.serve_forever()
    finally:
        try:
            server.server_close()
        finally:
            _delete_owned_auth_app()


def main(argv: list[str] | None = None) -> None:
    try:
        plan = parse_authenticated_args(list(sys.argv[1:] if argv is None else argv))
        run_authenticated_enrollment(plan, os.environ)
    except KeyboardInterrupt:
        return
    except AuthenticatedEnrollmentRefused as exc:
        print(f'FAIL {exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except ProductionAuthRejected as exc:
        print(f'FAIL auth_{exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except Exception:
        print('FAIL startup_failed', file=sys.stderr)
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
