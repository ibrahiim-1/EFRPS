"""FCM HTTP v1 transport for one development project.

The emergency worker can select this through the explicit
``fcm_emergency_alert_transport`` composition; no clinical pipeline starts it.
One ``send``
performs one OAuth POST (retries disabled) and, only if that finishes inside
the combined deadline, one FCM POST. A deadline stops local reads and closes
the socket; it does not cancel work Google or FCM may already have accepted.
Acceptance means FCM accepted the message, not that a phone displayed it.

The only allowed endpoint is:

``https://fcm.googleapis.com/v1/projects/efrps-development-35b58/messages:send``
"""

from __future__ import annotations

import argparse
import getpass
import http.client
import json
import os
import re
import socket
import ssl
import sys
import time
import urllib.parse
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime
from pathlib import Path
from typing import Any, Callable, Mapping, Protocol

from ai.runtime.records.caretaker_emergency_alert_push import (
    TRANSPORT_ACCEPTED,
    TRANSPORT_MALFORMED,
    TRANSPORT_RATE_LIMITED,
    TRANSPORT_TRANSIENT,
    TRANSPORT_UNCERTAIN,
    TRANSPORT_UNREGISTERED,
    FakeTransportResult,
    PushNotificationContent,
    PushSendRequest,
)
from ai.runtime.records.errors import PublicationValidationError

FCM_PROJECT_ID = 'efrps-development-35b58'
FCM_SEND_ENDPOINT = (
    'https://fcm.googleapis.com/v1/projects/'
    f'{FCM_PROJECT_ID}/messages:send'
)
FCM_MESSAGING_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging'
GOOGLE_OAUTH_TOKEN_ENDPOINT = 'https://oauth2.googleapis.com/token'
FCM_TEST_NOTIFICATION_TITLE = 'EFRPS test'
FCM_TEST_NOTIFICATION_BODY = 'Notification delivery test only.'
FCM_TEST_ANDROID_TTL = '60s'
FCM_MAX_TTL_SECONDS = 3600
FCM_CREDENTIAL_TIMEOUT_SECONDS = 10.0
FCM_HTTP_TIMEOUT_SECONDS = 15.0
FCM_MAX_RESPONSE_BYTES = 16384
FCM_MAX_CREDENTIAL_BYTES = 65536

_MESSAGE_ID_CHARS = set(
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789:_%.-'
)


_CREDENTIAL_STAGES = frozenset({
    'metadata',
    'key_loading',
    'signing',
    'connectivity',
    'oauth_response',
    'deadline',
    'token_validation',
})
_OAUTH_ERROR_CODES = frozenset({
    'invalid_request',
    'invalid_client',
    'invalid_grant',
    'unauthorized_client',
    'unsupported_grant_type',
    'invalid_scope',
    'access_denied',
    'server_error',
    'temporarily_unavailable',
    'internal_failure',
})
_RPC_STATUS_CODES = frozenset({
    'permission_denied',
    'unauthenticated',
    'invalid_argument',
    'not_found',
    'unavailable',
    'internal',
    'resource_exhausted',
})
_HTTP_STATUS_CODES = frozenset({
    400, 401, 403, 404, 408, 411, 413, 429, 500, 502, 503, 504,
})
_SAFE_CREDENTIAL_CODE = re.compile(r'^[a-z0-9_]{1,64}$')


class FcmCredentialRejected(Exception):
    """Credential failure. ``stage`` and ``code`` are allowlisted."""

    def __init__(
        self,
        stage: str = 'metadata',
        code: str = 'credential_unavailable',
    ) -> None:
        if stage not in _CREDENTIAL_STAGES:
            stage = 'metadata'
        if not isinstance(code, str) or _SAFE_CREDENTIAL_CODE.fullmatch(code) is None:
            code = 'credential_unavailable'
        self.stage = stage
        self.code = code
        super().__init__(f'{stage}:{code}')


class FcmHttpCallError(Exception):
    """HTTP exchange failed before a usable status line.

    ``kind`` is ``uncertain`` when the POST may already have been accepted,
    otherwise ``transient``.
    """

    def __init__(self, kind: str) -> None:
        if kind not in ('uncertain', 'transient'):
            kind = 'uncertain'
        self.kind = kind
        super().__init__(kind)


class FcmRedirectRefused(Exception):
    """A redirect was not followed. The message does not include the target."""

    def __init__(self) -> None:
        super().__init__('redirect_refused')


class FcmPostDeclined(Exception):
    """The caller refused the POST before any request bytes were sent."""

    def __init__(self) -> None:
        super().__init__('post_declined')


class OperationDeadline(Exception):
    """This process stopped waiting. The peer may still complete the request."""

    def __init__(self) -> None:
        super().__init__('operation_deadline')


class OperationBudget:
    """Monotonic budget. Expiry stops local reads; it does not cancel the peer."""

    def __init__(
        self,
        seconds: float,
        *,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self._clock = clock or time.monotonic
        self._deadline = self._clock() + float(seconds)

    def remaining(self) -> float:
        return self._deadline - self._clock()

    def expired(self) -> bool:
        return self.remaining() <= 0


class AccessTokenProvider(Protocol):
    def fetch_access_token(self, *, timeout_seconds: float) -> str:
        ...


@dataclass(frozen=True)
class FcmHttpResponse:
    status: int
    body: bytes
    truncated: bool = False
    retry_after: str | None = None


class FcmHttpPoster(Protocol):
    def __call__(
        self,
        url: str,
        body: bytes,
        headers: Mapping[str, str],
        timeout: float,
    ) -> FcmHttpResponse:
        ...


def assert_fcm_target(project_id: str, endpoint: str) -> None:
    """Reject any project or URL other than the development send endpoint."""
    if project_id != FCM_PROJECT_ID or endpoint != FCM_SEND_ENDPOINT:
        raise PublicationValidationError(
            'FCM HTTP v1 transport only allows the development project '
            'send endpoint.'
        )


def require_android_ttl(ttl: str) -> str:
    """Require an explicit short duration. Omission would default to 4 weeks."""
    text = str(ttl or '').strip()
    if not text.endswith('s') or not text[:-1].isdigit():
        raise PublicationValidationError(
            'android TTL must be an explicit duration in seconds.'
        )
    if text.startswith('0') and text != '0s':
        raise PublicationValidationError(
            'android TTL must be an explicit duration in seconds.'
        )
    seconds = int(text[:-1])
    if seconds < 1 or seconds > FCM_MAX_TTL_SECONDS:
        raise PublicationValidationError(
            f'android TTL must be from 1s to {FCM_MAX_TTL_SECONDS}s.'
        )
    return f'{seconds}s'


def _access_token_problem(value: object) -> str | None:
    """Return an allowlisted rejection code, or None when the token may be sent.

    Google's token endpoint returns an opaque access token. That token may
    contain dots, including the ``ya29.c.`` form, and is not a JWT. A Firebase
    Auth or emulator ID token is a JWT whose header begins with ``eyJ``.
    """
    if not isinstance(value, str):
        return 'token_not_text'
    if len(value) < 20 or len(value) > 4096:
        return 'token_length'
    if any(char in value for char in ' \r\n\t'):
        return 'token_whitespace'
    parts = value.split('.')
    if len(parts) == 3 and all(parts) and parts[0].startswith('eyJ'):
        return 'token_jwt'
    return None


def _usable_access_token(value: object) -> bool:
    return _access_token_problem(value) is None


def _default_service_account_credentials(info: Mapping[str, Any], scopes: list[str]):
    from google.oauth2 import service_account

    return service_account.Credentials.from_service_account_info(
        dict(info),
        scopes=scopes,
    )


def service_account_readiness(info: Mapping[str, Any] | None) -> str:
    """Classify account material. The result never includes key contents."""
    if not isinstance(info, dict):
        return 'invalid'
    if info.get('type') != 'service_account':
        return 'invalid'
    private_key = info.get('private_key')
    if not isinstance(private_key, str) or not private_key.strip():
        return 'invalid'
    client_email = info.get('client_email')
    if not isinstance(client_email, str) or not client_email.strip():
        return 'invalid'
    if info.get('project_id') != FCM_PROJECT_ID:
        return 'project_mismatch'
    if info.get('token_uri') != GOOGLE_OAUTH_TOKEN_ENDPOINT:
        return 'token_endpoint_rejected'
    return 'ready'


def _require_service_account_info(info: Mapping[str, Any]) -> None:
    state = service_account_readiness(info)
    if state != 'ready':
        raise FcmCredentialRejected('metadata', state)


class _InboundResponse:
    """Object google-auth reads. ``data`` is already size-limited."""

    def __init__(self, status: int, headers: Mapping[str, str], data: bytes) -> None:
        self.status = status
        self.headers = headers
        self.data = data


def _default_https_connection(host: str, port: int, timeout: float):
    return http.client.HTTPSConnection(host, port, timeout=timeout)


def _close_quietly(resource: Any) -> None:
    close = getattr(resource, 'close', None)
    if close is None:
        return
    try:
        close()
    except Exception:
        return


def _read_bounded(
    stream,
    limit: int,
    budget: OperationBudget | None = None,
    arm_timeout: Callable[[float], None] | None = None,
) -> tuple[bytes, bool]:
    """Read at most ``limit`` bytes. A budget stops further reads.

    Stopping a read does not cancel a request the server may already have
    accepted. One extra byte is attempted only to notice truncation.
    """
    chunks: list[bytes] = []
    total = 0
    while total < limit:
        if budget is not None and budget.expired():
            raise OperationDeadline()
        if arm_timeout is not None and budget is not None:
            arm_timeout(max(budget.remaining(), 0.001))
        try:
            piece = stream.read(1)
        except (TimeoutError, socket.timeout):
            raise OperationDeadline() from None
        if not piece:
            return b''.join(chunks), False
        chunks.append(piece)
        total += len(piece)
    if budget is not None and budget.expired():
        raise OperationDeadline()
    if arm_timeout is not None and budget is not None:
        arm_timeout(min(0.05, max(budget.remaining(), 0.001)))
    try:
        extra = stream.read(1)
    except (TimeoutError, socket.timeout):
        extra = b''
    return b''.join(chunks), bool(extra)


class BoundedOAuthRequest:
    """One POST to the pinned Google token endpoint.

    Redirects are refused without reading their bodies. The response is capped
    and the connection is closed on every path. This does not retry.
    """

    def __init__(
        self,
        budget: OperationBudget,
        *,
        connection_factory: Callable[[str, int, float], Any] | None = None,
    ) -> None:
        self._budget = budget
        self._connection_factory = connection_factory or _default_https_connection
        self._resources: list[Any] = []

    def close(self) -> None:
        while self._resources:
            _close_quietly(self._resources.pop())

    def __call__(
        self,
        url,
        method='POST',
        body=None,
        headers=None,
        timeout=None,
        **kwargs,
    ):
        if url != GOOGLE_OAUTH_TOKEN_ENDPOINT:
            raise FcmCredentialRejected('metadata', 'token_endpoint_rejected')
        if self._budget.expired():
            raise OperationDeadline()
        parsed = urllib.parse.urlparse(url)
        connection = self._connection_factory(
            parsed.hostname or '',
            parsed.port or 443,
            max(self._budget.remaining(), 0.001),
        )
        self._resources.append(connection)
        response = None
        try:
            if self._budget.expired():
                raise OperationDeadline()
            connection.timeout = max(self._budget.remaining(), 0.001)
            connection.request(
                method,
                parsed.path,
                body=body,
                headers=dict(headers or {}),
            )
            response = connection.getresponse()
            self._resources.append(response)
            if 300 <= int(response.status) < 400:
                raise FcmRedirectRefused()
            payload, truncated = _read_bounded(
                response,
                FCM_MAX_RESPONSE_BYTES,
                self._budget,
                _arm_socket(connection),
            )
            if truncated:
                raise FcmCredentialRejected('oauth_response', 'response_truncated')
            if self._budget.expired():
                raise OperationDeadline()
            header_map = {key: value for key, value in response.getheaders()}
            return _InboundResponse(int(response.status), header_map, payload)
        finally:
            self.close()


def _http_status_code(value: object) -> str | None:
    try:
        status = int(value)  # type: ignore[arg-type]
    except (TypeError, ValueError):
        return None
    if status in _HTTP_STATUS_CODES:
        return f'http_{status}'
    return None


def _oauth_error_code(data: object) -> str | None:
    if not isinstance(data, dict):
        return None
    error = data.get('error')
    if isinstance(error, str) and error in _OAUTH_ERROR_CODES:
        return error
    if isinstance(error, dict):
        status = error.get('status')
        if isinstance(status, str) and status.lower() in _RPC_STATUS_CODES:
            return status.lower()
    return None


def _indicates_assertion_time(data: object) -> bool:
    """True only for Google's assertion-clock wording. The text is not kept."""
    if not isinstance(data, dict):
        return False
    description = data.get('error_description')
    if not isinstance(description, str) or len(description) > 500:
        return False
    text = description.lower()
    if 'private' in text or 'begin ' in text:
        return False
    return ('iat' in text and 'exp' in text) or 'clock' in text


def _reject_credential(
    exc: BaseException,
    *,
    stage: str,
    status: int | None = None,
) -> FcmCredentialRejected:
    """Map a failure to an allowlisted stage and code. No exception text."""
    if isinstance(exc, FcmCredentialRejected):
        return exc
    if isinstance(exc, FcmRedirectRefused):
        return FcmCredentialRejected('oauth_response', 'redirect_refused')
    if isinstance(exc, (OperationDeadline, TimeoutError)):
        return FcmCredentialRejected('deadline', 'deadline')
    if isinstance(exc, socket.gaierror):
        return FcmCredentialRejected('connectivity', 'dns_failed')
    if isinstance(exc, ssl.SSLError):
        return FcmCredentialRejected('connectivity', 'tls_failed')
    if isinstance(exc, ConnectionRefusedError):
        return FcmCredentialRejected('connectivity', 'connection_refused')
    if isinstance(exc, OSError):
        return FcmCredentialRejected('connectivity', 'connection_failed')
    try:
        from google.auth import exceptions as google_exceptions
    except ImportError:
        google_exceptions = None  # type: ignore[assignment]
    refresh_error = (
        google_exceptions.RefreshError if google_exceptions is not None else ()
    )
    if refresh_error and isinstance(exc, refresh_error):
        data = exc.args[1] if len(exc.args) > 1 else None
        error = _oauth_error_code(data)
        if error == 'invalid_grant' and _indicates_assertion_time(data):
            error = 'assertion_time'
        elif error is None and _indicates_assertion_time(data):
            error = 'assertion_time'
        http_code = _http_status_code(status)
        if error == 'assertion_time':
            code = 'assertion_time'
        elif http_code and error:
            code = f'{http_code}_{error}'
        elif error:
            code = error
        elif http_code:
            code = http_code
        else:
            code = 'oauth_rejected'
        return FcmCredentialRejected('oauth_response', code)
    if stage == 'signing':
        return FcmCredentialRejected('signing', 'sign_failed')
    if stage == 'key_loading' and isinstance(exc, ValueError):
        return FcmCredentialRejected('key_loading', 'invalid_key')
    return FcmCredentialRejected(stage, 'credential_unavailable')


class _StatusRecordingRequest:
    """Remember the HTTP status. Response bodies stay on the inner request."""

    def __init__(self, inner: Any) -> None:
        self._inner = inner
        self.status: int | None = None

    def close(self) -> None:
        close = getattr(self._inner, 'close', None)
        if close is not None:
            close()

    def __call__(self, *args, **kwargs):
        response = self._inner(*args, **kwargs)
        status = getattr(response, 'status', None)
        if isinstance(status, int):
            self.status = status
        return response


def _arm_socket(connection: Any) -> Callable[[float], None]:
    def arm(seconds: float) -> None:
        sock = getattr(connection, 'sock', None)
        if sock is not None:
            sock.settimeout(seconds)

    return arm


class GoogleServiceAccountTokenProvider:
    """Service-account OAuth for the Firebase Messaging scope only.

    google-auth signs the assertion. The token POST uses ``can_retry=False``,
    so a retryable token response is not attempted again. A Firebase Auth ID
    token, an emulator ID token, a legacy server key, or any ``token_uri``
    other than :data:`GOOGLE_OAUTH_TOKEN_ENDPOINT` is refused before that POST.
    """

    def __init__(
        self,
        info: Mapping[str, Any],
        *,
        loader: Callable[[Mapping[str, Any], list[str]], Any] | None = None,
        connection_factory: Callable[[str, int, float], Any] | None = None,
        request_factory: Callable[[OperationBudget], Any] | None = None,
        clock: Callable[[], float] | None = None,
    ) -> None:
        if not isinstance(info, Mapping):
            raise FcmCredentialRejected()
        self._info = dict(info)
        _require_service_account_info(self._info)
        self._loader = loader or _default_service_account_credentials
        self._connection_factory = connection_factory
        self._request_factory = request_factory
        self._clock = clock or time.monotonic

    def fetch_access_token(self, *, timeout_seconds: float) -> str:
        _require_service_account_info(self._info)
        if timeout_seconds <= 0:
            raise FcmCredentialRejected('deadline', 'deadline')
        budget = OperationBudget(timeout_seconds, clock=self._clock)
        oauth_request = (
            self._request_factory(budget)
            if self._request_factory is not None
            else BoundedOAuthRequest(
                budget,
                connection_factory=self._connection_factory,
            )
        )
        recorded = _StatusRecordingRequest(oauth_request)
        try:
            try:
                credentials = self._loader(self._info, [FCM_MESSAGING_SCOPE])
            except FcmCredentialRejected:
                raise
            except Exception as exc:
                raise _reject_credential(exc, stage='key_loading') from None
            token_uri = getattr(credentials, '_token_uri', None)
            if token_uri != GOOGLE_OAUTH_TOKEN_ENDPOINT:
                raise FcmCredentialRejected('metadata', 'token_endpoint_rejected')
            if budget.expired():
                raise FcmCredentialRejected('deadline', 'deadline')
            from google.oauth2 import _client

            try:
                assertion = credentials._make_authorization_grant_assertion()
            except FcmCredentialRejected:
                raise
            except Exception as exc:
                raise _reject_credential(exc, stage='signing') from None
            if budget.expired():
                raise FcmCredentialRejected('deadline', 'deadline')
            try:
                access_token, _expiry, _extra = _client.jwt_grant(
                    recorded,
                    GOOGLE_OAUTH_TOKEN_ENDPOINT,
                    assertion,
                    can_retry=False,
                )
            except FcmCredentialRejected:
                raise
            except Exception as exc:
                raise _reject_credential(
                    exc,
                    stage='oauth_response',
                    status=recorded.status,
                ) from None
        finally:
            recorded.close()
        if budget.expired():
            raise FcmCredentialRejected('deadline', 'deadline')
        problem = _access_token_problem(access_token)
        if problem is not None:
            raise FcmCredentialRejected('token_validation', problem)
        return access_token


def inspect_service_account_file(path: Path | None) -> str:
    """Return a readiness code. Does not refresh tokens or print key material."""
    if path is None:
        return 'absent'
    try:
        raw = path.read_bytes()
    except OSError:
        return 'unreadable'
    if len(raw) > FCM_MAX_CREDENTIAL_BYTES:
        return 'invalid'
    try:
        info = json.loads(raw.decode('utf-8'))
    except (UnicodeError, json.JSONDecodeError):
        return 'invalid'
    return service_account_readiness(info if isinstance(info, dict) else None)


def load_service_account_info(path: Path) -> dict[str, Any]:
    state = inspect_service_account_file(path)
    if state != 'ready':
        raise FcmCredentialRejected()
    info = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(info, dict):
        raise FcmCredentialRejected()
    return info


class UrllibFcmPoster:
    """One POST to the pinned FCM URL.

    ``timeout`` is an absolute monotonic budget for this call, including
    response bytes. A socket timeout alone is not the budget. Closing the
    socket does not cancel FCM if the POST was already written.
    """

    def __init__(
        self,
        connection_factory: Callable[[str, int, float], Any] | None = None,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self._connection_factory = connection_factory or _default_https_connection
        self._clock = clock or time.monotonic

    def __call__(
        self,
        url: str,
        body: bytes,
        headers: Mapping[str, str],
        timeout: float,
    ) -> FcmHttpResponse:
        assert_fcm_target(FCM_PROJECT_ID, url)
        if timeout <= 0:
            raise FcmHttpCallError('transient')
        budget = OperationBudget(timeout, clock=self._clock)
        parsed = urllib.parse.urlparse(url)
        connection = None
        response = None
        sent = False
        try:
            if budget.expired():
                raise FcmHttpCallError('transient')
            connection = self._connection_factory(
                parsed.hostname or '',
                parsed.port or 443,
                max(budget.remaining(), 0.001),
            )
            if budget.expired():
                raise FcmHttpCallError('transient')
            connection.timeout = max(budget.remaining(), 0.001)
            connection.request(
                'POST',
                parsed.path,
                body=body,
                headers=dict(headers),
            )
            sent = True
            response = connection.getresponse()
            status = int(response.status)
            if 300 <= status < 400:
                raise FcmRedirectRefused()
            payload, truncated = _read_bounded(
                response,
                FCM_MAX_RESPONSE_BYTES,
                budget,
                _arm_socket(connection),
            )
            retry_after = response.getheader('Retry-After')
            return FcmHttpResponse(
                status=status,
                body=payload,
                truncated=truncated,
                retry_after=retry_after,
            )
        except FcmRedirectRefused:
            raise FcmHttpCallError('uncertain') from None
        except OperationDeadline:
            raise FcmHttpCallError('uncertain' if sent else 'transient') from None
        except FcmHttpCallError:
            raise
        except ConnectionRefusedError:
            raise FcmHttpCallError('transient' if not sent else 'uncertain') from None
        except (TimeoutError, socket.timeout):
            raise FcmHttpCallError('uncertain' if sent else 'transient') from None
        except OSError:
            raise FcmHttpCallError('uncertain' if sent else 'transient') from None
        finally:
            _close_quietly(response)
            _close_quietly(connection)


def _local_request_error(request: PushSendRequest, ttl: str) -> str | None:
    token = request.registration_token
    if not isinstance(token, str) or not token.strip():
        return 'empty_token'
    if token != token.strip() or any(char in token for char in '\r\n\t '):
        return 'invalid_token'
    if len(token) > 4096:
        return 'invalid_token'
    content = request.content
    title = content.title
    body = content.body
    if not isinstance(title, str) or not isinstance(body, str):
        return 'invalid_notification'
    if not title.strip() or not body.strip():
        return 'invalid_notification'
    if len(title) > 200 or len(body) > 1024:
        return 'invalid_notification'
    if any(char in title or char in body for char in '\r\n\x00'):
        return 'invalid_notification'
    data = content.data
    if not isinstance(data, Mapping):
        return 'invalid_data'
    for key, value in data.items():
        if not isinstance(key, str) or not isinstance(value, str):
            return 'invalid_data'
        if not key or len(key) > 64 or len(value) > 1024:
            return 'invalid_data'
        if any(char in key or char in value for char in '\r\n\x00'):
            return 'invalid_data'
    try:
        require_android_ttl(ttl)
    except PublicationValidationError:
        return 'invalid_ttl'
    return None


def build_fcm_message_body(request: PushSendRequest, *, android_ttl: str) -> bytes:
    """Single-device message. No topic, condition, or multicast."""
    message: dict[str, Any] = {
        'token': request.registration_token,
        'notification': {
            'title': request.content.title,
            'body': request.content.body,
        },
        'android': {
            'ttl': android_ttl,
            'priority': 'HIGH',
        },
    }
    if request.content.data:
        message['data'] = {str(key): value for key, value in request.content.data.items()}
    return json.dumps({'message': message}, separators=(',', ':')).encode('utf-8')


def _fcm_error_code(body: bytes) -> str | None:
    try:
        payload = json.loads(body.decode('utf-8'))
    except (UnicodeError, json.JSONDecodeError):
        return None
    if not isinstance(payload, dict):
        return None
    error = payload.get('error')
    if not isinstance(error, dict):
        return None
    details = error.get('details')
    if not isinstance(details, list):
        return None
    for item in details:
        if not isinstance(item, dict):
            continue
        code = item.get('errorCode')
        if isinstance(code, str) and code.strip():
            return code.strip()
    return None


def _validated_message_name(body: bytes, *, project_id: str, token: str) -> str | None:
    try:
        payload = json.loads(body.decode('utf-8'))
    except (UnicodeError, json.JSONDecodeError):
        return None
    if not isinstance(payload, dict):
        return None
    name = payload.get('name')
    if not isinstance(name, str):
        return None
    prefix = f'projects/{project_id}/messages/'
    if not name.startswith(prefix):
        return None
    message_id = name[len(prefix) :]
    if not message_id or len(message_id) > 256:
        return None
    if any(char not in _MESSAGE_ID_CHARS for char in message_id):
        return None
    if token and token in name:
        return None
    return name


def _parse_retry_after(
    raw: str | None,
    *,
    now: datetime,
) -> timedelta | None:
    if raw is None:
        return None
    text = str(raw).strip()
    if not text:
        return None
    try:
        if text.isdigit():
            seconds = int(text)
        else:
            when = parsedate_to_datetime(text)
            if when.tzinfo is None:
                when = when.replace(tzinfo=timezone.utc)
            seconds = int((when - now).total_seconds())
    except (TypeError, ValueError, OverflowError, OSError):
        return None
    if seconds <= 0:
        return None
    if seconds > FCM_MAX_TTL_SECONDS:
        seconds = FCM_MAX_TTL_SECONDS
    return timedelta(seconds=seconds)


def _contains_secret(value: str, secrets: tuple[str, ...]) -> bool:
    return any(secret and secret in value for secret in secrets)


def interpret_fcm_response(
    response: FcmHttpResponse,
    *,
    project_id: str,
    token: str,
    now: datetime,
) -> FakeTransportResult:
    """Map one FCM HTTP result. Never copies the response body into details."""
    secrets = (token,)
    retry_after = _parse_retry_after(response.retry_after, now=now)
    status = int(response.status)
    if 300 <= status < 400:
        return FakeTransportResult(
            kind=TRANSPORT_UNCERTAIN,
            detail='redirect_refused',
        )
    if status == 200:
        if response.truncated:
            return FakeTransportResult(
                kind=TRANSPORT_UNCERTAIN,
                detail='response_truncated',
            )
        name = _validated_message_name(
            response.body, project_id=project_id, token=token
        )
        if name is None or _contains_secret(name, secrets):
            return FakeTransportResult(
                kind=TRANSPORT_UNCERTAIN,
                detail='response_name_rejected',
            )
        return FakeTransportResult(kind=TRANSPORT_ACCEPTED, message_name=name)

    error_code = None if response.truncated else _fcm_error_code(response.body)
    if error_code == 'UNREGISTERED':
        kind, detail, retry = TRANSPORT_UNREGISTERED, 'fcm_unregistered', None
    elif error_code == 'SENDER_ID_MISMATCH':
        kind, detail, retry = TRANSPORT_MALFORMED, 'fcm_sender_mismatch', None
    elif error_code == 'INVALID_ARGUMENT' or status == 400:
        kind, detail, retry = TRANSPORT_MALFORMED, 'fcm_invalid_argument', None
    elif error_code in ('THIRD_PARTY_AUTH_ERROR', 'APNS_AUTH_ERROR') or status in (
        401,
        403,
    ):
        kind, detail, retry = TRANSPORT_MALFORMED, 'fcm_auth_rejected', None
    elif status == 404:
        kind, detail, retry = TRANSPORT_MALFORMED, 'fcm_not_found', None
    elif error_code == 'QUOTA_EXCEEDED' or status == 429:
        kind, detail, retry = TRANSPORT_RATE_LIMITED, 'fcm_rate_limited', retry_after
    elif error_code == 'UNAVAILABLE' or status == 503:
        kind, detail, retry = TRANSPORT_TRANSIENT, 'fcm_unavailable', retry_after
    elif error_code == 'INTERNAL' or status in (500, 502, 504):
        kind, detail, retry = TRANSPORT_UNCERTAIN, 'fcm_internal', None
    elif response.truncated:
        kind, detail, retry = TRANSPORT_UNCERTAIN, 'response_truncated', None
    else:
        kind, detail, retry = TRANSPORT_UNCERTAIN, 'fcm_unclassified', None
    if _contains_secret(detail, secrets):
        detail = 'redacted'
    return FakeTransportResult(kind=kind, detail=detail, retry_after=retry)


class FcmHttpV1Transport:
    """One bounded HTTP v1 attempt. Not safe to retry after ``uncertain``."""

    def __init__(
        self,
        *,
        project_id: str,
        endpoint: str,
        android_ttl: str,
        token_provider: AccessTokenProvider,
        http_post: FcmHttpPoster,
        credential_timeout_seconds: float = FCM_CREDENTIAL_TIMEOUT_SECONDS,
        http_timeout_seconds: float = FCM_HTTP_TIMEOUT_SECONDS,
        clock: Callable[[], datetime] | None = None,
        monotonic: Callable[[], float] | None = None,
    ) -> None:
        assert_fcm_target(project_id, endpoint)
        self._project_id = project_id
        self._endpoint = endpoint
        self._android_ttl = require_android_ttl(android_ttl)
        self._token_provider = token_provider
        self._http_post = http_post
        self._credential_timeout_seconds = credential_timeout_seconds
        self._http_timeout_seconds = http_timeout_seconds
        self._clock = clock or (lambda: datetime.now(timezone.utc))
        self._monotonic = monotonic or time.monotonic

    def send(self, request: PushSendRequest) -> FakeTransportResult:
        assert_fcm_target(self._project_id, self._endpoint)
        local_error = _local_request_error(request, self._android_ttl)
        if local_error is not None:
            return FakeTransportResult(kind=TRANSPORT_MALFORMED, detail=local_error)
        body = build_fcm_message_body(request, android_ttl=self._android_ttl)
        return self.send_prepared(
            body=body,
            registration_token=request.registration_token,
        )

    def send_prepared(
        self,
        *,
        body: bytes,
        registration_token: str,
        before_post: Callable[[], bytes] | None = None,
    ) -> FakeTransportResult:
        """One OAuth POST and one FCM POST for a caller-built body.

        The notification CLI still builds its own body in ``send`` and does
        not pass ``before_post``. When ``before_post`` is set, it runs after
        the access token is acquired and immediately before the FCM POST.
        ``FcmPostDeclined`` means that POST is not started. This method does
        not retry.
        """
        assert_fcm_target(self._project_id, self._endpoint)
        operation = OperationBudget(
            self._credential_timeout_seconds + self._http_timeout_seconds,
            clock=self._monotonic,
        )
        credential_budget = min(
            self._credential_timeout_seconds,
            operation.remaining(),
        )
        if credential_budget <= 0:
            return FakeTransportResult(
                kind=TRANSPORT_TRANSIENT,
                detail='credential_unavailable',
            )
        try:
            access_token = self._token_provider.fetch_access_token(
                timeout_seconds=credential_budget
            )
        except FcmCredentialRejected as exc:
            return FakeTransportResult(
                kind=TRANSPORT_MALFORMED,
                detail=f'{exc.stage}:{exc.code}',
            )
        except Exception:
            return FakeTransportResult(
                kind=TRANSPORT_TRANSIENT,
                detail='credential_unavailable',
            )
        if operation.expired() or not _usable_access_token(access_token):
            return FakeTransportResult(
                kind=TRANSPORT_TRANSIENT,
                detail='credential_late',
            )
        http_budget = min(self._http_timeout_seconds, operation.remaining())
        if http_budget <= 0:
            return FakeTransportResult(
                kind=TRANSPORT_TRANSIENT,
                detail='credential_late',
            )
        if before_post is not None:
            try:
                refreshed = before_post()
            except FcmPostDeclined:
                return FakeTransportResult(
                    kind=TRANSPORT_MALFORMED,
                    detail='post_declined',
                )
            except Exception:
                return FakeTransportResult(
                    kind=TRANSPORT_MALFORMED,
                    detail='post_declined',
                )
            if not isinstance(refreshed, (bytes, bytearray)) or not refreshed:
                return FakeTransportResult(
                    kind=TRANSPORT_MALFORMED,
                    detail='post_declined',
                )
            body = bytes(refreshed)
        # Final authorization/storage checks can consume the original budget.
        # Never begin HTTP after it expires or pass a stale timeout onward.
        http_budget = min(self._http_timeout_seconds, operation.remaining())
        if http_budget <= 0:
            return FakeTransportResult(
                kind=TRANSPORT_TRANSIENT,
                detail='pre_post_deadline',
            )
        headers = {
            'Authorization': f'Bearer {access_token}',
            'Content-Type': 'application/json; charset=UTF-8',
        }
        try:
            response = self._http_post(
                self._endpoint,
                body,
                headers,
                http_budget,
            )
        except FcmHttpCallError as exc:
            kind = (
                TRANSPORT_UNCERTAIN
                if exc.kind == 'uncertain'
                else TRANSPORT_TRANSIENT
            )
            return FakeTransportResult(kind=kind, detail='exchange_failed')
        except Exception:
            return FakeTransportResult(
                kind=TRANSPORT_UNCERTAIN,
                detail='exchange_failed',
            )
        result = interpret_fcm_response(
            response,
            project_id=self._project_id,
            token=registration_token,
            now=self._clock(),
        )
        secrets = (registration_token, access_token)
        if result.detail and _contains_secret(result.detail, secrets):
            return FakeTransportResult(
                kind=TRANSPORT_UNCERTAIN,
                detail='redacted',
                retry_after=result.retry_after,
            )
        if result.message_name and _contains_secret(result.message_name, secrets):
            return FakeTransportResult(
                kind=TRANSPORT_UNCERTAIN,
                detail='response_name_rejected',
            )
        return result


def single_device_test_request(token: str) -> PushSendRequest:
    return PushSendRequest(
        registration_token=token,
        content=PushNotificationContent(
            title=FCM_TEST_NOTIFICATION_TITLE,
            body=FCM_TEST_NOTIFICATION_BODY,
            data={},
        ),
        target_id='manual-single-device',
        push_dispatch_id='manual-single-device',
        binding_generation=0,
    )


def _credentials_path_from_args(
    explicit: str | None,
    env: Mapping[str, str],
) -> Path | None:
    if explicit:
        return Path(explicit)
    configured = env.get('GOOGLE_APPLICATION_CREDENTIALS')
    if configured:
        return Path(configured)
    return None


def _print_dry_run(credential_state: str) -> None:
    print(f'project={FCM_PROJECT_ID}')
    print(f'endpoint={FCM_SEND_ENDPOINT}')
    print(f'title={FCM_TEST_NOTIFICATION_TITLE}')
    print(f'body={FCM_TEST_NOTIFICATION_BODY}')
    print(f'android_ttl={FCM_TEST_ANDROID_TTL}')
    print('credential_refresh=not_called')
    print('network=not_called')
    print('send=not_attempted')
    print(f'credentials={credential_state}')
    print('fcm_accepted_means_not_phone_delivered')


def _print_result(result: FakeTransportResult) -> None:
    print(f'kind={result.kind}')
    if result.kind == TRANSPORT_ACCEPTED:
        print(f'message_name={result.message_name}')
        print('fcm_accepted_not_phone_delivered')
    elif result.detail:
        print(f'detail={result.detail}')
    if result.retry_after is not None:
        print(f'retry_after_seconds={int(result.retry_after.total_seconds())}')
    if result.kind == TRANSPORT_UNCERTAIN:
        print('uncertain_no_retry')


def main(
    argv: list[str] | None = None,
    *,
    env: Mapping[str, str] | None = None,
    prompt: Callable[[str], str] | None = None,
    stdin_is_tty: Callable[[], bool] | None = None,
    transport_factory: Callable[[dict[str, Any]], FcmHttpV1Transport] | None = None,
) -> int:
    """Dry-run unless ``--send-one`` is present. The device token is never an argument."""
    arguments = list(sys.argv[1:] if argv is None else argv)
    if any(item == '--token' or item.startswith('--token=') for item in arguments):
        print('token arguments are not accepted', file=sys.stderr)
        return 1
    parser = argparse.ArgumentParser(
        prog='python -m ai.runtime.records.fcm_http_v1',
        description=(
            'Dry-run an FCM HTTP v1 single-device test. '
            '--send-one performs one real send.'
        ),
    )
    parser.add_argument(
        '--send-one',
        action='store_true',
        help='Send one test notification. Dry-run is the default.',
    )
    parser.add_argument(
        '--credentials',
        default=None,
        help='Service-account JSON outside the repo. Not a Firebase Auth ID token.',
    )
    try:
        parsed = parser.parse_args(arguments)
    except SystemExit as exc:
        code = exc.code
        if code in (None, 0):
            return 0
        return code if isinstance(code, int) else 1

    environment = os.environ if env is None else env
    path = _credentials_path_from_args(parsed.credentials, environment)
    if not parsed.send_one:
        _print_dry_run(inspect_service_account_file(path))
        return 0

    if inspect_service_account_file(path) != 'ready':
        print(f'credentials={inspect_service_account_file(path)}', file=sys.stderr)
        print('send=not_attempted', file=sys.stderr)
        return 1
    interactive = sys.stdin.isatty if stdin_is_tty is None else stdin_is_tty
    if not interactive():
        print('interactive token prompt requires a console', file=sys.stderr)
        return 1
    reader = getpass.getpass if prompt is None else prompt
    try:
        token = reader('Device token (hidden): ')
    except Exception:
        print('token prompt failed', file=sys.stderr)
        return 1
    if not isinstance(token, str) or not token.strip():
        print('token prompt failed', file=sys.stderr)
        return 1
    assert path is not None
    try:
        info = load_service_account_info(path)
    except FcmCredentialRejected:
        print('credentials=invalid', file=sys.stderr)
        return 1
    try:
        if transport_factory is not None:
            transport = transport_factory(info)
        else:
            transport = FcmHttpV1Transport(
                project_id=FCM_PROJECT_ID,
                endpoint=FCM_SEND_ENDPOINT,
                android_ttl=FCM_TEST_ANDROID_TTL,
                token_provider=GoogleServiceAccountTokenProvider(info),
                http_post=UrllibFcmPoster(),
            )
        result = transport.send(single_device_test_request(token))
    except Exception:
        print('kind=uncertain', file=sys.stderr)
        print('detail=exchange_failed', file=sys.stderr)
        print('uncertain_no_retry', file=sys.stderr)
        return 2
    _print_result(result)
    if result.kind == TRANSPORT_ACCEPTED:
        return 0
    if result.kind == TRANSPORT_UNCERTAIN:
        return 2
    return 1


if __name__ == '__main__':
    raise SystemExit(main())
