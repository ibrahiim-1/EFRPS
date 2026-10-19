"""Loopback HTTP harness for the enrollment confirmation handler.

Evidence labels: mocked identity, fake challenge delivery, real local HTTP,
and Firestore emulator storage at 127.0.0.1:8270. This is not production
authentication, not FCM, and not a public listener.

The four ``/v1/proof-of-receipt-enrollments:*`` paths call
``RegistrationConfirmationService.handle`` unchanged. ``/harness/*`` paths
exist only in this process. They are how a test reads a delivered challenge
and injects a dropped response. Begin and status responses never include
the secret.
"""

from __future__ import annotations

import json
import socket
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.production_auth_verifier import VerifiedFirebaseIdentity
from ai.runtime.records.production_registration_confirmation import (
    TEST_ENROLLMENT_CHALLENGE_POLICY,
    FakeChallengeDelivery,
    RegistrationConfirmationRejected,
    RegistrationConfirmationService,
)
from ai.runtime.records.validation import require_safe_patient_id

HOST = '127.0.0.1'
PORT = 18270
FIRESTORE_HOST = '127.0.0.1:8270'
EMULATOR_PROJECT = 'demo-efrps-accounts'
MAX_BODY_BYTES = 8192
_RESERVED_FIRESTORE = frozenset({
    '127.0.0.1:8080',
    '127.0.0.1:8088',
    '127.0.0.1:8200',
    '127.0.0.1:8210',
    '127.0.0.1:8220',
    '127.0.0.1:8230',
    '127.0.0.1:8240',
    '127.0.0.1:8250',
    '127.0.0.1:8260',
    '127.0.0.1:9099',
    '127.0.0.1:9200',
    '127.0.0.1:9210',
    '127.0.0.1:9230',
    '127.0.0.1:9250',
    '127.0.0.1:9260',
    '127.0.0.1:18260',
})

BEGIN_PATH = '/v1/proof-of-receipt-enrollments:begin'
STATUS_PATH = '/v1/proof-of-receipt-enrollments:status'
CONFIRM_PATH = '/v1/proof-of-receipt-enrollments:confirm'
DEACTIVATE_PATH = '/v1/proof-of-receipt-enrollments:deactivate'
HARNESS_DELIVERIES_PATH = '/harness/delivered-challenges'
HARNESS_FAULTS_PATH = '/harness/faults'
HARNESS_CALLS_PATH = '/harness/calls'

_ACTIONS = {
    BEGIN_PATH: 'begin',
    STATUS_PATH: 'status',
    CONFIRM_PATH: 'confirm',
    DEACTIVATE_PATH: 'deactivate',
}


class HarnessIdentityVerifier:
    """Maps a ``mock:<uid>`` token to that uid.

    This is not ``ProductionFirebaseIdTokenVerifier`` and does not call Google.
    """

    def verify(self, id_token: str) -> VerifiedFirebaseIdentity:
        prefix = 'mock:'
        if not isinstance(id_token, str) or not id_token.startswith(prefix):
            raise RegistrationConfirmationRejected(401, 'unauthenticated')
        uid = require_safe_patient_id(id_token[len(prefix):])
        return VerifiedFirebaseIdentity(uid=uid)


class EnrollmentHarnessServer(ThreadingHTTPServer):
    # A live occupant must fail the bind. SO_REUSEADDR on Windows can hide it.
    allow_reuse_address = False

    def __init__(self, service: RegistrationConfirmationService, delivery: FakeChallengeDelivery) -> None:
        super().__init__((HOST, PORT), EnrollmentHarnessHandler)
        self.service = service
        self.delivery = delivery
        self.drop_next_confirm = False
        self.response_override: tuple[int, dict[str, Any]] | None = None
        self.calls = {'begin': 0, 'status': 0, 'confirm': 0, 'deactivate': 0}


class EnrollmentHarnessHandler(BaseHTTPRequestHandler):
    server: EnrollmentHarnessServer
    protocol_version = 'HTTP/1.1'

    def log_message(self, fmt: str, *args: Any) -> None:
        return

    def do_GET(self) -> None:
        if self.path == HARNESS_DELIVERIES_PATH:
            self._send(200, {'deliveries': _public_deliveries(self.server.delivery)})
            return
        if self.path == HARNESS_CALLS_PATH:
            self._send(200, dict(self.server.calls))
            return
        self._send(404, {'error': 'not_found'})

    def do_POST(self) -> None:
        try:
            length = int(self.headers.get('Content-Length') or '0')
        except ValueError:
            self._send(400, {'error': 'invalid_argument'})
            return
        if length < 0 or length > MAX_BODY_BYTES:
            self._send(400, {'error': 'invalid_argument'})
            return
        raw = self.rfile.read(length)
        try:
            body = json.loads(raw.decode('utf-8'))
        except (UnicodeError, json.JSONDecodeError):
            self._send(400, {'error': 'invalid_argument'})
            return
        if not isinstance(body, dict):
            self._send(400, {'error': 'invalid_argument'})
            return
        if self.path == HARNESS_FAULTS_PATH:
            self._arm_fault(body)
            return
        action = _ACTIONS.get(self.path)
        if action is None:
            self._send(404, {'error': 'not_found'})
            return
        override = self.server.response_override
        if override is not None:
            self.server.response_override = None
            self._send(override[0], override[1])
            return
        drop = action == 'confirm' and self.server.drop_next_confirm
        if drop:
            self.server.drop_next_confirm = False
        token = _bearer(self.headers.get('Authorization'))
        status, payload = self.server.service.handle(action, id_token=token, body=body)
        self.server.calls[action] = self.server.calls.get(action, 0) + 1
        if drop:
            self._drop_response()
            return
        self._send(status, payload)

    def _arm_fault(self, body: dict[str, Any]) -> None:
        if body.get('dropNextConfirmResponse') is True and len(body) == 1:
            self.server.drop_next_confirm = True
            self._send(200, {'armed': 'drop_next_confirm_response'})
            return
        override = body.get('responseOverride')
        if (
            isinstance(override, dict)
            and isinstance(override.get('status'), int)
            and isinstance(override.get('body'), dict)
            and set(body) == {'responseOverride'}
        ):
            self.server.response_override = (override['status'], override['body'])
            self._send(200, {'armed': 'response_override'})
            return
        self._send(400, {'error': 'invalid_argument'})

    def _drop_response(self) -> None:
        try:
            self.connection.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.close_connection = True

    def _send(self, status: int, payload: dict[str, Any]) -> None:
        encoded = json.dumps(payload).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(encoded)))
        self.send_header('Connection', 'close')
        self.end_headers()
        self.wfile.write(encoded)


def _bearer(header: str | None) -> str:
    if not isinstance(header, str) or not header.startswith('Bearer '):
        return ''
    return header[len('Bearer '):].strip()


def _public_deliveries(delivery: FakeChallengeDelivery) -> list[dict[str, str]]:
    return [
        {
            'enrollmentRequestId': item.enrollment_request_id,
            'installationId': item.installation_id,
            'ownerUid': item.owner_uid,
            'proof': item.challenge,
        }
        for item in delivery.delivered
    ]


def fail(message: str) -> None:
    print(f'FAIL {message}', file=sys.stderr)
    raise SystemExit(2)


def main() -> None:
    import os

    host = os.environ.get('FIRESTORE_EMULATOR_HOST', '')
    if host != FIRESTORE_HOST or host in _RESERVED_FIRESTORE:
        fail(f'refusing Firestore host {host!r}; expected {FIRESTORE_HOST}')
    if HOST != '127.0.0.1':
        fail('enrollment harness refuses a non-loopback bind')
    delivery = FakeChallengeDelivery()
    service = RegistrationConfirmationService(
        verifier=HarnessIdentityVerifier(),
        storage=EmulatorFirestoreStorage(
            project_id=EMULATOR_PROJECT,
            emulator_host=host,
        ),
        delivery=delivery,
        policy=TEST_ENROLLMENT_CHALLENGE_POLICY,
    )
    try:
        server = EnrollmentHarnessServer(service, delivery)
    except OSError as exc:
        fail(f'enrollment harness port {HOST}:{PORT} is occupied ({exc})')
    print(
        'evidence_kind=enrollment_http_contract identity=mocked delivery=fake '
        f'storage=firestore_emulator http=real host={HOST}:{PORT} firestore={host}',
        flush=True,
    )
    print(
        'harness_only_paths='
        f'{HARNESS_DELIVERIES_PATH},{HARNESS_FAULTS_PATH},{HARNESS_CALLS_PATH}',
        flush=True,
    )
    print(f'enrollment_http_harness_ready port={PORT}', flush=True)
    try:
        server.serve_forever()
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
