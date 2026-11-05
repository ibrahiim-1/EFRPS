"""FCM HTTP v1 transport checks. No network, credential refresh, or live send.

Run from ``EFRPS/``:

  python -m ai.verification.verify_fcm_http_v1
"""

from __future__ import annotations

import http.client
import http.server
import io
import json
import socket
import sys
import threading
import time
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.caretaker_emergency_alert_push import (
    TRANSPORT_ACCEPTED,
    TRANSPORT_MALFORMED,
    TRANSPORT_RATE_LIMITED,
    TRANSPORT_TRANSIENT,
    TRANSPORT_UNCERTAIN,
    TRANSPORT_UNREGISTERED,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fcm_http_v1 import (
    FCM_MAX_RESPONSE_BYTES,
    FCM_MESSAGING_SCOPE,
    FCM_PROJECT_ID,
    FCM_SEND_ENDPOINT,
    GOOGLE_OAUTH_TOKEN_ENDPOINT,
    FCM_TEST_ANDROID_TTL,
    FCM_TEST_NOTIFICATION_BODY,
    FCM_TEST_NOTIFICATION_TITLE,
    BoundedOAuthRequest,
    FcmCredentialRejected,
    FcmHttpCallError,
    FcmHttpResponse,
    FcmHttpV1Transport,
    GoogleServiceAccountTokenProvider,
    OperationBudget,
    UrllibFcmPoster,
    _read_bounded,
    inspect_service_account_file,
    interpret_fcm_response,
    main,
    single_device_test_request,
)

def _account_info(
    *,
    project_id: str = FCM_PROJECT_ID,
    token_uri: str = GOOGLE_OAUTH_TOKEN_ENDPOINT,
    private_key: str = 'SENTINEL-PRIVATE-KEY',
) -> dict[str, str]:
    return {
        'type': 'service_account',
        'project_id': project_id,
        'private_key': private_key,
        'client_email': 'sender@efrps-development-35b58.iam.gserviceaccount.com',
        'token_uri': token_uri,
    }


def _jwt_response_factory(seen: dict[str, object]):
    class _Response:
        status = 200
        headers: dict[str, str] = {}
        data = (
            b'{"access_token":"eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiJ4In0.'
            b'signature","expires_in":3600}'
        )

    def factory(_budget):
        def request(url, method='POST', body=None, headers=None, timeout=None, **kwargs):
            seen['calls'] = int(seen.get('calls', 0) or 0) + 1
            seen['url'] = url
            return _Response()

        return request

    return factory


_NOW = datetime(2026, 10, 18, 1, 0, tzinfo=timezone.utc)
_TOKEN = 'device-token-SECRET-value'
_BEARER = 'ya29.SECRET-bearer-token'


class _Provider:
    def __init__(self, token: str = _BEARER, error: Exception | None = None) -> None:
        self.token = token
        self.error = error
        self.calls = 0

    def fetch_access_token(self, *, timeout_seconds: float) -> str:
        self.calls += 1
        self.timeout = timeout_seconds
        if self.error is not None:
            raise self.error
        return self.token


class _Http:
    def __init__(
        self,
        response: FcmHttpResponse | None = None,
        error: Exception | None = None,
    ) -> None:
        self.response = response
        self.error = error
        self.calls: list[tuple[str, bytes, dict[str, str], float]] = []

    def __call__(self, url, body, headers, timeout):
        self.calls.append((url, body, dict(headers), timeout))
        if self.error is not None:
            raise self.error
        assert self.response is not None
        return self.response


def _transport(
    provider: _Provider | None = None,
    http: _Http | None = None,
    **kwargs,
) -> tuple[FcmHttpV1Transport, _Provider, _Http]:
    provider = provider or _Provider()
    http = http or _Http(
        FcmHttpResponse(
            status=200,
            body=json.dumps(
                {'name': f'projects/{FCM_PROJECT_ID}/messages/0:abc'}
            ).encode('utf-8'),
        )
    )
    transport = FcmHttpV1Transport(
        project_id=FCM_PROJECT_ID,
        endpoint=FCM_SEND_ENDPOINT,
        android_ttl=FCM_TEST_ANDROID_TTL,
        token_provider=provider,
        http_post=http,
        clock=lambda: _NOW,
        **kwargs,
    )
    return transport, provider, http


def _request(token: str = _TOKEN):
    from ai.runtime.records.fcm_http_v1 import single_device_test_request

    return single_device_test_request(token)


class FcmHttpV1Tests(unittest.TestCase):
    def test_before_post_consuming_operation_budget_does_not_start_http(self):
        elapsed = [0.0]
        transport, provider, http = _transport(monotonic=lambda: elapsed[0])

        def slow_final_check():
            elapsed[0] = 25.0
            return b'{"message":{}}'

        result = transport.send_prepared(
            body=b'{"message":{}}', registration_token=_TOKEN,
            before_post=slow_final_check,
        )
        self.assertEqual(result.kind, TRANSPORT_TRANSIENT)
        self.assertEqual(provider.calls, 1)
        self.assertEqual(http.calls, [])

    def test_http_receives_only_budget_left_after_before_post(self):
        elapsed = [0.0]
        transport, _, http = _transport(monotonic=lambda: elapsed[0])

        def slow_final_check():
            elapsed[0] = 23.0
            return b'{"message":{}}'

        result = transport.send_prepared(
            body=b'{"message":{}}', registration_token=_TOKEN,
            before_post=slow_final_check,
        )
        self.assertEqual(result.kind, TRANSPORT_ACCEPTED)
        self.assertEqual(http.calls[0][3], 2.0)

    def test_wrong_project_and_endpoint_fail_before_credentials(self) -> None:
        provider = _Provider()
        http = _Http()
        with self.assertRaises(PublicationValidationError):
            FcmHttpV1Transport(
                project_id='other-project',
                endpoint=FCM_SEND_ENDPOINT,
                android_ttl=FCM_TEST_ANDROID_TTL,
                token_provider=provider,
                http_post=http,
            )
        with self.assertRaises(PublicationValidationError):
            FcmHttpV1Transport(
                project_id=FCM_PROJECT_ID,
                endpoint='https://example.invalid/messages:send',
                android_ttl=FCM_TEST_ANDROID_TTL,
                token_provider=provider,
                http_post=http,
            )
        self.assertEqual(provider.calls, 0)
        self.assertEqual(http.calls, [])

    def test_payload_is_one_device_with_explicit_short_ttl(self) -> None:
        transport, provider, http = _transport()
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_ACCEPTED)
        self.assertEqual(len(http.calls), 1)
        url, body, headers, timeout = http.calls[0]
        self.assertEqual(url, FCM_SEND_ENDPOINT)
        self.assertGreater(timeout, 14.0)
        self.assertLessEqual(timeout, 15.0)
        self.assertEqual(provider.timeout, 10.0)
        self.assertTrue(headers['Authorization'].startswith('Bearer '))
        payload = json.loads(body.decode('utf-8'))
        self.assertEqual(set(payload), {'message'})
        message = payload['message']
        self.assertEqual(
            set(message),
            {'token', 'notification', 'android'},
        )
        self.assertEqual(message['token'], _TOKEN)
        self.assertEqual(message['notification']['title'], FCM_TEST_NOTIFICATION_TITLE)
        self.assertEqual(message['notification']['body'], FCM_TEST_NOTIFICATION_BODY)
        self.assertEqual(message['android']['ttl'], '60s')
        self.assertNotIn('topic', message)
        self.assertNotIn('condition', message)
        self.assertNotIn('registration_ids', message)
        rendered = f'{result.kind} {result.detail} {result.message_name}'
        self.assertNotIn(_TOKEN, rendered)
        self.assertNotIn(_BEARER, rendered)

    def test_accepted_name_must_match_the_development_project(self) -> None:
        http = _Http(
            FcmHttpResponse(
                status=200,
                body=json.dumps(
                    {'name': 'projects/other-project/messages/0:abc'}
                ).encode('utf-8'),
            )
        )
        transport, _, _ = _transport(http=http)
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_UNCERTAIN)
        self.assertIsNone(result.message_name)
        self.assertEqual(result.detail, 'response_name_rejected')

    def test_explicit_unregistered_is_the_only_deactivation_signal(self) -> None:
        def coded(status: int, error_code: str | None, http_status: str | None = None):
            error: dict[str, object] = {'code': status, 'message': f'echo {_TOKEN}'}
            if http_status is not None:
                error['status'] = http_status
            if error_code is not None:
                error['details'] = [{'errorCode': error_code}]
            return FcmHttpResponse(
                status=status,
                body=json.dumps({'error': error}).encode('utf-8'),
            )

        cases = (
            (coded(404, 'UNREGISTERED', 'NOT_FOUND'), TRANSPORT_UNREGISTERED),
            (coded(404, None, 'NOT_FOUND'), TRANSPORT_MALFORMED),
            (coded(400, 'INVALID_ARGUMENT'), TRANSPORT_MALFORMED),
            (coded(403, 'SENDER_ID_MISMATCH'), TRANSPORT_MALFORMED),
            (coded(401, None), TRANSPORT_MALFORMED),
            (coded(403, None), TRANSPORT_MALFORMED),
        )
        for response, kind in cases:
            transport, _, http = _transport(http=_Http(response))
            result = transport.send(_request())
            self.assertEqual(result.kind, kind)
            self.assertNotEqual(result.kind, TRANSPORT_UNREGISTERED) if kind != TRANSPORT_UNREGISTERED else None
            self.assertNotIn(_TOKEN, result.detail or '')
            self.assertEqual(len(http.calls), 1)

    def test_retry_after_is_parsed_for_429_and_503_only(self) -> None:
        later = 'Sun, 18 Oct 2026 01:00:30 GMT'
        rate = _Http(
            FcmHttpResponse(status=429, body=b'{}', retry_after='12')
        )
        transport, _, _ = _transport(http=rate)
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_RATE_LIMITED)
        self.assertEqual(result.retry_after, timedelta(seconds=12))

        unavailable = _Http(
            FcmHttpResponse(status=503, body=b'{}', retry_after=later)
        )
        transport, _, http = _transport(http=unavailable)
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_TRANSIENT)
        self.assertEqual(result.retry_after, timedelta(seconds=30))
        self.assertEqual(len(http.calls), 1)

        huge = _Http(
            FcmHttpResponse(status=429, body=b'{}', retry_after='999999')
        )
        transport, _, _ = _transport(http=huge)
        result = transport.send(_request())
        self.assertEqual(result.retry_after, timedelta(seconds=3600))

    def test_redirect_timeout_and_secret_exceptions_are_bounded(self) -> None:
        transport, provider, http = _transport(
            http=_Http(FcmHttpResponse(status=302, body=f'go {_TOKEN}'.encode()))
        )
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_UNCERTAIN)
        self.assertEqual(result.detail, 'redirect_refused')
        self.assertNotIn(_TOKEN, result.detail or '')
        self.assertEqual(len(http.calls), 1)
        self.assertEqual(provider.calls, 1)

        transport, provider, http = _transport(
            http=_Http(error=FcmHttpCallError('uncertain'))
        )
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_UNCERTAIN)
        self.assertEqual(provider.calls, 1)
        self.assertEqual(len(http.calls), 1)

        leaked = RuntimeError(
            f'Bearer {_BEARER} token {_TOKEN} body {{"token":"{_TOKEN}"}}'
        )
        transport, _, http = _transport(http=_Http(error=leaked))
        result = transport.send(_request())
        rendered = f'{result!s} {result.detail} {result.message_name}'
        self.assertNotIn(_TOKEN, rendered)
        self.assertNotIn(_BEARER, rendered)
        self.assertEqual(result.kind, TRANSPORT_UNCERTAIN)

        transport, provider, http = _transport(
            provider=_Provider(error=FcmCredentialRejected())
        )
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_MALFORMED)
        self.assertEqual(result.detail, 'metadata:credential_unavailable')
        self.assertEqual(provider.calls, 1)
        self.assertEqual(http.calls, [])

    def test_internal_error_stays_uncertain_and_is_not_retried_here(self) -> None:
        http = _Http(
            FcmHttpResponse(
                status=500,
                body=json.dumps(
                    {'error': {'details': [{'errorCode': 'INTERNAL'}]}}
                ).encode('utf-8'),
            )
        )
        transport, _, _ = _transport(http=http)
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_UNCERTAIN)
        self.assertEqual(len(http.calls), 1)

    def test_truncated_success_is_uncertain_and_truncated_404_is_not_unregistered(
        self,
    ) -> None:
        success = _Http(FcmHttpResponse(status=200, body=b'{"name":', truncated=True))
        transport, _, _ = _transport(http=success)
        self.assertEqual(transport.send(_request()).kind, TRANSPORT_UNCERTAIN)

        missing = _Http(
            FcmHttpResponse(
                status=404,
                body=b'{"error":{"details":[{"errorCode":"UNREG',
                truncated=True,
            )
        )
        transport, _, _ = _transport(http=missing)
        result = transport.send(_request())
        self.assertEqual(result.kind, TRANSPORT_MALFORMED)
        self.assertNotEqual(result.kind, TRANSPORT_UNREGISTERED)

    def test_id_token_and_library_errors_are_not_sender_credentials(self) -> None:
        seen: dict[str, object] = {}

        def loader(info, scopes):
            seen['scopes'] = list(scopes)
            seen['project'] = info.get('project_id')

            class _Creds:
                _token_uri = GOOGLE_OAUTH_TOKEN_ENDPOINT

                def _make_authorization_grant_assertion(self) -> str:
                    return 'header.payload.signature'

            return _Creds()

        provider = GoogleServiceAccountTokenProvider(
            _account_info(private_key='SENTINEL-PRIVATE-KEY'),
            loader=loader,
            request_factory=_jwt_response_factory(seen),
        )
        with self.assertRaises(FcmCredentialRejected) as caught:
            provider.fetch_access_token(timeout_seconds=10)
        self.assertEqual(caught.exception.stage, 'token_validation')
        self.assertEqual(caught.exception.code, 'token_jwt')
        self.assertNotIn('SENTINEL', str(caught.exception))
        self.assertNotIn('signature', str(caught.exception))
        self.assertEqual(seen['calls'], 1)
        self.assertEqual(seen['url'], GOOGLE_OAUTH_TOKEN_ENDPOINT)
        self.assertEqual(seen['scopes'], [FCM_MESSAGING_SCOPE])
        self.assertEqual(seen['project'], FCM_PROJECT_ID)

        def exploding_loader(info, scopes):
            raise RuntimeError(f"leaked {info['private_key']}")

        provider = GoogleServiceAccountTokenProvider(
            _account_info(private_key='SENTINEL-PRIVATE-KEY'),
            loader=exploding_loader,
        )
        with self.assertRaises(FcmCredentialRejected) as caught:
            provider.fetch_access_token(timeout_seconds=10)
        self.assertEqual(caught.exception.stage, 'key_loading')
        self.assertEqual(caught.exception.code, 'credential_unavailable')
        self.assertNotIn('SENTINEL', str(caught.exception))

        with self.assertRaises(FcmCredentialRejected) as caught:
            GoogleServiceAccountTokenProvider({})
        self.assertEqual(caught.exception.stage, 'metadata')
        self.assertEqual(caught.exception.code, 'invalid')
        self.assertNotIn('private_key', str(caught.exception))

    def test_oauth_failure_keeps_only_allowlisted_codes(self) -> None:
        description = (
            'SENTINEL Invalid JWT Signature for '
            'header.payload.signature and the private key'
        )

        class _Response:
            status = 400
            headers: dict[str, str] = {}
            data = json.dumps(
                {'error': 'invalid_grant', 'error_description': description}
            ).encode('utf-8')

        def factory(_budget):
            def request(url, method='POST', body=None, headers=None, timeout=None, **kwargs):
                return _Response()

            return request

        def loader(_info, _scopes):
            class _Creds:
                _token_uri = GOOGLE_OAUTH_TOKEN_ENDPOINT

                def _make_authorization_grant_assertion(self) -> bytes:
                    return b'header.payload.signature'

            return _Creds()

        provider = GoogleServiceAccountTokenProvider(
            _account_info(),
            loader=loader,
            request_factory=factory,
        )
        with self.assertRaises(FcmCredentialRejected) as caught:
            provider.fetch_access_token(timeout_seconds=2)
        self.assertEqual(caught.exception.stage, 'oauth_response')
        self.assertEqual(caught.exception.code, 'http_400_invalid_grant')
        rendered = str(caught.exception)
        self.assertNotIn('SENTINEL', rendered)
        self.assertNotIn('signature', rendered)
        self.assertNotIn('private', rendered)

        class _Opaque:
            status = 200
            headers: dict[str, str] = {}
            data = b'{"access_token":"ya29.c.ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789","expires_in":3600}'

        def opaque_factory(_budget):
            def request(url, method='POST', body=None, headers=None, timeout=None, **kwargs):
                return _Opaque()

            return request

        provider = GoogleServiceAccountTokenProvider(
            _account_info(),
            loader=loader,
            request_factory=opaque_factory,
        )
        token = provider.fetch_access_token(timeout_seconds=2)
        self.assertTrue(token.startswith('ya29.c.'))
        self.assertEqual(token.count('.'), 2)

        def signing_loader(_info, _scopes):
            class _Creds:
                _token_uri = GOOGLE_OAUTH_TOKEN_ENDPOINT

                def _make_authorization_grant_assertion(self) -> bytes:
                    raise TypeError('SENTINEL key material')

            return _Creds()

        provider = GoogleServiceAccountTokenProvider(
            _account_info(),
            loader=signing_loader,
            request_factory=factory,
        )
        with self.assertRaises(FcmCredentialRejected) as caught:
            provider.fetch_access_token(timeout_seconds=2)
        self.assertEqual(caught.exception.stage, 'signing')
        self.assertEqual(caught.exception.code, 'sign_failed')
        self.assertNotIn('SENTINEL', str(caught.exception))

        def dns_loader(_info, _scopes):
            class _Creds:
                _token_uri = GOOGLE_OAUTH_TOKEN_ENDPOINT

                def _make_authorization_grant_assertion(self) -> bytes:
                    return b'header.payload.signature'

            return _Creds()

        def dns_factory(_budget):
            def request(url, method='POST', body=None, headers=None, timeout=None, **kwargs):
                raise socket.gaierror(8, 'SENTINEL.example')

            return request

        provider = GoogleServiceAccountTokenProvider(
            _account_info(),
            loader=dns_loader,
            request_factory=dns_factory,
        )
        with self.assertRaises(FcmCredentialRejected) as caught:
            provider.fetch_access_token(timeout_seconds=2)
        self.assertEqual(caught.exception.stage, 'connectivity')
        self.assertEqual(caught.exception.code, 'dns_failed')
        self.assertNotIn('SENTINEL', str(caught.exception))

    def test_redirect_handler_and_bounded_read_hide_targets(self) -> None:
        payload, truncated = _read_bounded(io.BytesIO(b'abcdefghij'), 4)
        self.assertEqual(payload, b'abcd')
        self.assertTrue(truncated)
        called = {'count': 0}

        def fail_connect(*_args):
            called['count'] += 1
            raise AssertionError('network')

        with self.assertRaises(PublicationValidationError):
            UrllibFcmPoster(connection_factory=fail_connect)(
                'https://example.invalid/messages:send',
                b'{}',
                {},
                1,
            )
        self.assertEqual(called['count'], 0)

    def test_dry_run_does_not_prompt_refresh_or_send(self) -> None:
        prompted = {'count': 0}

        def prompt(_label: str) -> str:
            prompted['count'] += 1
            return _TOKEN

        with TemporaryDirectory() as directory:
            path = Path(directory) / 'sa.json'
            path.write_text(
                json.dumps(_account_info()),
                encoding='utf-8',
            )
            self.assertEqual(inspect_service_account_file(path), 'ready')
            self.assertEqual(inspect_service_account_file(None), 'absent')
            mismatch = Path(directory) / 'other.json'
            mismatch.write_text(
                json.dumps(_account_info(project_id='other-project')),
                encoding='utf-8',
            )
            self.assertEqual(
                inspect_service_account_file(mismatch),
                'project_mismatch',
            )
            wrong_endpoint = Path(directory) / 'endpoint.json'
            wrong_endpoint.write_text(
                json.dumps(
                    _account_info(token_uri='https://evil.example/token'),
                ),
                encoding='utf-8',
            )
            self.assertEqual(
                inspect_service_account_file(wrong_endpoint),
                'token_endpoint_rejected',
            )
            stdout = io.StringIO()
            stderr = io.StringIO()
            with redirect_stdout(stdout), redirect_stderr(stderr):
                code = main(
                    ['--credentials', str(path)],
                    env={},
                    prompt=prompt,
                    stdin_is_tty=lambda: True,
                )
            self.assertEqual(code, 0)
            self.assertEqual(prompted['count'], 0)
            text = stdout.getvalue()
            self.assertIn('send=not_attempted', text)
            self.assertIn('credential_refresh=not_called', text)
            self.assertIn('network=not_called', text)
            self.assertIn('credentials=ready', text)
            self.assertIn(FCM_TEST_ANDROID_TTL, text)
            self.assertNotIn('SENTINEL', text)
            self.assertNotIn(_TOKEN, text)

    def test_send_one_prompts_once_and_does_not_retry_uncertainty(self) -> None:
        http = _Http(error=FcmHttpCallError('uncertain'))
        prompted: list[str] = []

        def factory(info):
            self.assertNotIn('private_key', ''.join(prompted))
            self.assertEqual(info.get('project_id'), FCM_PROJECT_ID)
            transport, _, _ = _transport(
                http=http,
                provider=_Provider(),
            )
            return transport

        with TemporaryDirectory() as directory:
            path = Path(directory) / 'sa.json'
            path.write_text(
                json.dumps(
                    {
                        'type': 'service_account',
                        'project_id': 'other-project',
                        'private_key': 'SENTINEL-PRIVATE-KEY',
                    }
                ),
                encoding='utf-8',
            )
            stdout = io.StringIO()
            stderr = io.StringIO()
            with redirect_stdout(stdout), redirect_stderr(stderr):
                refused = main(
                    ['--send-one', '--credentials', str(path), '--token', _TOKEN],
                    env={},
                    prompt=lambda _label: _TOKEN,
                    stdin_is_tty=lambda: True,
                    transport_factory=factory,
                )
            self.assertEqual(refused, 1)
            self.assertIn('token arguments are not accepted', stderr.getvalue())
            self.assertNotIn(_TOKEN, stderr.getvalue())

            path.write_text(
                json.dumps(_account_info()),
                encoding='utf-8',
            )
            stdout = io.StringIO()
            stderr = io.StringIO()
            with redirect_stdout(stdout), redirect_stderr(stderr):
                code = main(
                    ['--send-one', '--credentials', str(path)],
                    env={},
                    prompt=lambda label: prompted.append(label) or _TOKEN,
                    stdin_is_tty=lambda: False,
                    transport_factory=factory,
                )
            self.assertEqual(code, 1)
            self.assertEqual(prompted, [])
            self.assertEqual(http.calls, [])

            stdout = io.StringIO()
            stderr = io.StringIO()
            with redirect_stdout(stdout), redirect_stderr(stderr):
                code = main(
                    ['--send-one', '--credentials', str(path)],
                    env={},
                    prompt=lambda label: prompted.append(label) or _TOKEN,
                    stdin_is_tty=lambda: True,
                    transport_factory=factory,
                )
            self.assertEqual(code, 2)
            self.assertEqual(prompted, ['Device token (hidden): '])
            self.assertEqual(len(http.calls), 1)
            text = stdout.getvalue() + stderr.getvalue()
            self.assertIn('uncertain_no_retry', text)
            self.assertNotIn(_TOKEN, text)
            self.assertNotIn(_BEARER, text)
            self.assertNotIn('SENTINEL', text)


class _LocalHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, format, *args) -> None:
        return

    def do_POST(self) -> None:
        length = int(self.headers.get('Content-Length') or 0)
        if length:
            self.rfile.read(length)
        self.server.hits += 1
        self.server.behavior(self)


class _QuietServer(http.server.ThreadingHTTPServer):
    def handle_error(self, request, client_address) -> None:
        return


def _listen(behavior):
    server = _QuietServer(('127.0.0.1', 0), _LocalHandler)
    server.hits = 0
    server.behavior = behavior
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server


def _silence(server) -> None:
    server.shutdown()
    server.server_close()


def _local_connection(port: int, closed: list):
    def connect(_host: str, _port: int, timeout: float):
        connection = http.client.HTTPConnection('127.0.0.1', port, timeout=timeout)
        original = connection.close

        def close() -> None:
            closed.append(True)
            original()

        connection.close = close
        return connection

    return connect


def _write_response(handler, status: int, body: bytes, **headers: str) -> None:
    handler.send_response(status)
    handler.send_header('Content-Length', str(len(body)))
    handler.send_header('Connection', 'close')
    for name, value in headers.items():
        handler.send_header(name, value)
    handler.end_headers()
    handler.wfile.write(body)


class ProductionBoundaryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        import rsa

        _public, private = rsa.newkeys(2048)
        cls.private_key = private.save_pkcs1().decode('ascii')

    def _info(self, **overrides: str) -> dict[str, str]:
        info = _account_info(private_key=self.private_key)
        info.update(overrides)
        return info

    def test_retryable_oauth_response_is_one_attempt(self) -> None:
        def behavior(handler) -> None:
            _write_response(
                handler,
                500,
                b'{"error":"internal_failure"}',
                **{'Content-Type': 'application/json'},
            )

        closed: list[bool] = []
        server = _listen(behavior)
        try:
            started = time.monotonic()
            provider = GoogleServiceAccountTokenProvider(
                self._info(),
                connection_factory=_local_connection(
                    server.server_address[1],
                    closed,
                ),
            )
            with self.assertRaises(FcmCredentialRejected) as caught:
                provider.fetch_access_token(timeout_seconds=2)
            elapsed = time.monotonic() - started
        finally:
            _silence(server)
        self.assertEqual(server.hits, 1)
        self.assertLess(elapsed, 0.8)
        self.assertTrue(closed)
        self.assertEqual(caught.exception.stage, 'oauth_response')
        self.assertEqual(caught.exception.code, 'http_500_internal_failure')
        self.assertNotIn('PRIVATE', str(caught.exception))

    def test_wrong_token_endpoint_does_not_connect(self) -> None:
        def boom(*_args):
            raise AssertionError('network')

        with self.assertRaises(FcmCredentialRejected) as caught:
            GoogleServiceAccountTokenProvider(
                self._info(token_uri='https://evil.example/token'),
                connection_factory=boom,
            )
        self.assertEqual(caught.exception.stage, 'metadata')
        self.assertEqual(caught.exception.code, 'token_endpoint_rejected')
        self.assertNotIn('evil.example', str(caught.exception))

        def loader(_info, _scopes):
            class _Creds:
                _token_uri = 'https://evil.example/token'

                def _make_authorization_grant_assertion(self) -> str:
                    raise AssertionError('signed')

            return _Creds()

        provider = GoogleServiceAccountTokenProvider(
            self._info(),
            loader=loader,
            connection_factory=boom,
        )
        with self.assertRaises(FcmCredentialRejected):
            provider.fetch_access_token(timeout_seconds=1)
        request = BoundedOAuthRequest(
            OperationBudget(1),
            connection_factory=boom,
        )
        with self.assertRaises(FcmCredentialRejected) as caught:
            request(
                'https://evil.example/token',
                method='POST',
                body=b'grant',
                headers={},
            )
        self.assertEqual(caught.exception.stage, 'metadata')
        self.assertEqual(caught.exception.code, 'token_endpoint_rejected')
        self.assertNotIn('evil.example', str(caught.exception))

    def test_late_token_does_not_start_fcm_post(self) -> None:
        class _Clock:
            def __init__(self) -> None:
                self.now = 100.0

            def __call__(self) -> float:
                return self.now

        clock = _Clock()

        class _Late:
            def fetch_access_token(self, *, timeout_seconds: float) -> str:
                clock.now += timeout_seconds + 30
                return _BEARER

        class _Http:
            def __init__(self) -> None:
                self.calls: list[str] = []

            def __call__(self, url, body, headers, timeout):
                self.calls.append(url)
                raise AssertionError('fcm')

        http = _Http()
        transport = FcmHttpV1Transport(
            project_id=FCM_PROJECT_ID,
            endpoint=FCM_SEND_ENDPOINT,
            android_ttl='60s',
            token_provider=_Late(),
            http_post=http,
            monotonic=clock,
        )
        result = transport.send(single_device_test_request(_TOKEN))
        self.assertEqual(http.calls, [])
        self.assertEqual(result.kind, TRANSPORT_TRANSIENT)
        self.assertEqual(result.detail, 'credential_late')
        self.assertNotIn(_TOKEN, result.detail)
        self.assertNotIn(_BEARER, result.detail)

    def test_slow_oauth_cannot_start_fcm_post(self) -> None:
        def behavior(handler) -> None:
            time.sleep(2)
            _write_response(
                handler,
                200,
                b'{"access_token":"ya29.late-token-value!!","expires_in":3600}',
            )

        def refuse_fcm(*_args):
            raise AssertionError('fcm')

        closed: list[bool] = []
        server = _listen(behavior)
        try:
            started = time.monotonic()
            transport = FcmHttpV1Transport(
                project_id=FCM_PROJECT_ID,
                endpoint=FCM_SEND_ENDPOINT,
                android_ttl='60s',
                credential_timeout_seconds=0.35,
                http_timeout_seconds=0.35,
                token_provider=GoogleServiceAccountTokenProvider(
                    self._info(),
                    connection_factory=_local_connection(
                        server.server_address[1],
                        closed,
                    ),
                ),
                http_post=UrllibFcmPoster(connection_factory=refuse_fcm),
            )
            result = transport.send(single_device_test_request(_TOKEN))
            elapsed = time.monotonic() - started
        finally:
            _silence(server)
        self.assertEqual(server.hits, 1)
        self.assertLess(elapsed, 1.5)
        self.assertTrue(closed)
        self.assertEqual(result.kind, TRANSPORT_MALFORMED)
        self.assertEqual(result.detail, 'deadline:deadline')
        self.assertNotIn(_TOKEN, result.detail)
        self.assertNotIn('PRIVATE', result.detail)

    def test_trickle_stops_inside_the_budget(self) -> None:
        def behavior(handler) -> None:
            handler.send_response(200)
            handler.send_header('Content-Length', '80')
            handler.send_header('Connection', 'close')
            handler.end_headers()
            for _ in range(80):
                time.sleep(0.15)
                try:
                    handler.wfile.write(b'Z')
                    handler.wfile.flush()
                except Exception:
                    return

        closed: list[bool] = []
        server = _listen(behavior)
        try:
            started = time.monotonic()
            poster = UrllibFcmPoster(
                connection_factory=_local_connection(
                    server.server_address[1],
                    closed,
                ),
            )
            with self.assertRaises(FcmHttpCallError) as caught:
                poster(
                    FCM_SEND_ENDPOINT,
                    b'{}',
                    {'Authorization': f'Bearer {_BEARER}'},
                    0.4,
                )
            elapsed = time.monotonic() - started
        finally:
            _silence(server)
        self.assertEqual(caught.exception.kind, 'uncertain')
        self.assertGreater(elapsed, 0.3)
        self.assertLess(elapsed, 1.5)
        self.assertTrue(closed)
        self.assertNotIn(_BEARER, str(caught.exception))
        self.assertNotIn(_TOKEN, str(caught.exception))

    def test_oversized_response_stops_at_the_cap(self) -> None:
        body = b'Q' * (FCM_MAX_RESPONSE_BYTES + 8000)

        def behavior(handler) -> None:
            handler.send_response(200)
            handler.send_header('Content-Length', str(len(body)))
            handler.send_header('Connection', 'close')
            handler.end_headers()
            try:
                handler.wfile.write(body)
                handler.server.wrote_all = True
            except Exception:
                handler.server.wrote_all = False

        closed: list[bool] = []
        server = _listen(behavior)
        server.wrote_all = None
        try:
            started = time.monotonic()
            response = UrllibFcmPoster(
                connection_factory=_local_connection(
                    server.server_address[1],
                    closed,
                ),
            )(
                FCM_SEND_ENDPOINT,
                b'{}',
                {'Authorization': f'Bearer {_BEARER}'},
                2,
            )
            elapsed = time.monotonic() - started
        finally:
            _silence(server)
        self.assertTrue(response.truncated)
        self.assertEqual(len(response.body), FCM_MAX_RESPONSE_BYTES)
        self.assertLess(elapsed, 2.0)
        self.assertTrue(closed)
        result = interpret_fcm_response(
            response,
            project_id=FCM_PROJECT_ID,
            token=_TOKEN,
            now=_NOW,
        )
        self.assertEqual(result.kind, TRANSPORT_UNCERTAIN)
        self.assertEqual(result.detail, 'response_truncated')
        self.assertNotIn(_TOKEN, result.detail)
        self.assertNotIn(_BEARER, result.detail)

    def test_redirect_is_refused_without_draining_or_leaking(self) -> None:
        def behavior(handler) -> None:
            handler.send_response(302)
            handler.send_header(
                'Location',
                f'https://evil.example/{_TOKEN}',
            )
            handler.send_header('Content-Length', '2000000')
            handler.send_header('Connection', 'close')
            handler.end_headers()
            handler.connection.settimeout(0.3)
            written = 0
            try:
                while written < 2_000_000:
                    handler.wfile.write(b'Y' * 4096)
                    handler.wfile.flush()
                    written += 4096
            except Exception:
                pass
            handler.server.written = written

        closed: list[bool] = []
        server = _listen(behavior)
        server.written = 0
        try:
            with self.assertRaises(FcmHttpCallError) as caught:
                UrllibFcmPoster(
                    connection_factory=_local_connection(
                        server.server_address[1],
                        closed,
                    ),
                )(
                    FCM_SEND_ENDPOINT,
                    b'{}',
                    {'Authorization': f'Bearer {_BEARER}'},
                    2,
                )
        finally:
            _silence(server)
        self.assertEqual(caught.exception.kind, 'uncertain')
        self.assertNotIn(_TOKEN, str(caught.exception))
        self.assertNotIn(_BEARER, str(caught.exception))
        self.assertNotIn('evil.example', str(caught.exception))
        self.assertLess(server.written, 2_000_000)
        self.assertTrue(closed)

    def test_oauth_redirect_and_oversize_fail_closed(self) -> None:
        def redirect(handler) -> None:
            handler.send_response(302)
            handler.send_header('Location', f'https://evil.example/{_TOKEN}')
            handler.send_header('Content-Length', '2000000')
            handler.end_headers()
            handler.connection.settimeout(0.3)
            written = 0
            try:
                while written < 2_000_000:
                    handler.wfile.write(b'SECRET-oauth-body' * 64)
                    handler.wfile.flush()
                    written += 64 * len(b'SECRET-oauth-body')
            except Exception:
                pass
            handler.server.written = written

        closed: list[bool] = []
        server = _listen(redirect)
        server.written = 0
        try:
            provider = GoogleServiceAccountTokenProvider(
                self._info(),
                connection_factory=_local_connection(
                    server.server_address[1],
                    closed,
                ),
            )
            with self.assertRaises(FcmCredentialRejected) as caught:
                provider.fetch_access_token(timeout_seconds=2)
        finally:
            _silence(server)
        self.assertEqual(server.hits, 1)
        self.assertLess(server.written, 2_000_000)
        self.assertTrue(closed)
        self.assertEqual(caught.exception.stage, 'oauth_response')
        self.assertEqual(caught.exception.code, 'redirect_refused')
        self.assertNotIn(_TOKEN, str(caught.exception))
        self.assertNotIn('SECRET', str(caught.exception))

        def oversized(handler) -> None:
            _write_response(handler, 200, b'Q' * (FCM_MAX_RESPONSE_BYTES + 4000))

        closed = []
        server = _listen(oversized)
        try:
            started = time.monotonic()
            provider = GoogleServiceAccountTokenProvider(
                self._info(),
                connection_factory=_local_connection(
                    server.server_address[1],
                    closed,
                ),
            )
            with self.assertRaises(FcmCredentialRejected) as caught:
                provider.fetch_access_token(timeout_seconds=2)
            elapsed = time.monotonic() - started
        finally:
            _silence(server)
        self.assertEqual(server.hits, 1)
        self.assertLess(elapsed, 2.0)
        self.assertTrue(closed)
        self.assertEqual(caught.exception.stage, 'oauth_response')
        self.assertEqual(caught.exception.code, 'response_truncated')
        self.assertNotIn('PRIVATE', str(caught.exception))
        self.assertNotIn('QQQQ', str(caught.exception))


if __name__ == '__main__':
    unittest.main()
