"""Opt-in loopback enrollment server for one physical Android FCM demo.

Identity is the labeled ``mock:careDemoA`` verifier in this file. Delivery is
``FcmEnrollmentChallengeDelivery`` only after ``--real-delivery`` and an
absolute credential path outside this repository. Storage is the Firestore
emulator at ``127.0.0.1:8270``. This process does not serve challenge-fetch
or fault-injection paths.

Parsing these arguments does not open the credential file and does not
contact Google. The fake harness on port 18270 is a different process.
"""

from __future__ import annotations

import json
import sys
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fcm_enrollment_challenge_delivery import (
    FcmEnrollmentChallengeDelivery,
)
from ai.runtime.records.fcm_http_v1 import (
    FCM_PROJECT_ID,
    FCM_SEND_ENDPOINT,
    GoogleServiceAccountTokenProvider,
    UrllibFcmPoster,
    load_service_account_info,
)
from ai.runtime.records.production_auth_verifier import VerifiedFirebaseIdentity
from ai.runtime.records.production_registration_confirmation import (
    PROPOSED_ENROLLMENT_CHALLENGE_POLICY,
    RegistrationConfirmationRejected,
    RegistrationConfirmationService,
)
from ai.runtime.records.storage import WriteOp
from ai.runtime.records.validation import require_safe_patient_id

HOST = '127.0.0.1'
PORT = 18271
HARNESS_PORT = 18270
FIRESTORE_HOST = '127.0.0.1:8270'
EMULATOR_PROJECT = 'demo-efrps-accounts'
DEMO_UID = 'careDemoA'
MAX_BODY_BYTES = 8192
# This checkout contains EFRPS/ under the Git root. Exclude the whole checkout,
# including sibling files outside the application directory.
_REPO_ROOT = Path(__file__).resolve().parents[3]

RESERVED_PORTS = frozenset({
    8080,
    8088,
    8200,
    8210,
    8220,
    8230,
    8240,
    8250,
    8260,
    8270,
    9099,
    9200,
    9210,
    9230,
    9250,
    9260,
    18260,
    18270,
    4472,
    4572,
})

BEGIN_PATH = '/v1/proof-of-receipt-enrollments:begin'
STATUS_PATH = '/v1/proof-of-receipt-enrollments:status'
CONFIRM_PATH = '/v1/proof-of-receipt-enrollments:confirm'
DEACTIVATE_PATH = '/v1/proof-of-receipt-enrollments:deactivate'
ENROLLMENT_PATHS = frozenset({
    BEGIN_PATH,
    STATUS_PATH,
    CONFIRM_PATH,
    DEACTIVATE_PATH,
})
_ACTIONS = {
    BEGIN_PATH: 'begin',
    STATUS_PATH: 'status',
    CONFIRM_PATH: 'confirm',
    DEACTIVATE_PATH: 'deactivate',
}

_DEMO_PROFILE = {
    'role': 'caretaker',
    'status': 'active',
    'displayName': 'Local enrollment test caretaker',
    'email': 'care-demo-a@example.com',
}


class RealDeliveryRefused(Exception):
    def __init__(self, message: str) -> None:
        super().__init__(message)
        self.message = message


@dataclass(frozen=True)
class RealDeliveryPlan:
    """Selected options. The credential file is not opened here."""

    credential_path: Path


class DemoIdentityVerifier:
    """Maps ``mock:<uid>`` to that uid for this demo process only.

    This is not production Auth verification and does not call Google.
    """

    def verify(self, id_token: str) -> VerifiedFirebaseIdentity:
        prefix = 'mock:'
        if not isinstance(id_token, str) or not id_token.startswith(prefix):
            raise RegistrationConfirmationRejected(401, 'unauthenticated')
        uid = require_safe_patient_id(id_token[len(prefix):])
        return VerifiedFirebaseIdentity(uid=uid)


class EnrollmentRealDeliveryServer(ThreadingHTTPServer):
    # A live occupant must fail the bind. SO_REUSEADDR on Windows can hide it.
    allow_reuse_address = False

    def __init__(self, service: RegistrationConfirmationService, port: int = PORT) -> None:
        if port in RESERVED_PORTS or port == HARNESS_PORT:
            raise OSError(f'refusing reserved port {port}')
        if HOST != '127.0.0.1':
            raise OSError('enrollment demo refuses a non-loopback bind')
        super().__init__((HOST, port), EnrollmentRealDeliveryHandler)
        self.service = service


class EnrollmentRealDeliveryHandler(BaseHTTPRequestHandler):
    server: EnrollmentRealDeliveryServer
    protocol_version = 'HTTP/1.1'

    def log_message(self, fmt: str, *args: Any) -> None:
        return

    def do_GET(self) -> None:
        self._send(404, {'error': 'not_found'})

    def do_POST(self) -> None:
        action = _ACTIONS.get(self.path)
        if action is None:
            self._send(404, {'error': 'not_found'})
            return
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
        token = _bearer(self.headers.get('Authorization'))
        status, payload = self.server.service.handle(action, id_token=token, body=body)
        self._send(status, payload)

    def _send(self, status: int, payload: dict[str, Any]) -> None:
        encoded = json.dumps(payload).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(encoded)))
        self.send_header('Connection', 'close')
        self.end_headers()
        self.wfile.write(encoded)


def parse_real_delivery_args(argv: list[str]) -> RealDeliveryPlan:
    """Require the explicit flag and an external path. Does not open it."""
    if argv.count('--real-delivery') != 1 or argv.count('--credentials') != 1:
        raise RealDeliveryRefused(
            'real delivery stays off until --real-delivery and '
            '--credentials <absolute path> are both present'
        )
    index = argv.index('--credentials')
    if index + 1 >= len(argv):
        raise RealDeliveryRefused('credential path is missing')
    raw = argv[index + 1]
    if raw.startswith('-'):
        raise RealDeliveryRefused('credential path is missing')
    extras = [
        item
        for item in argv
        if item not in ('--real-delivery', '--credentials', raw)
    ]
    if extras:
        raise RealDeliveryRefused('unrecognized arguments')
    path = Path(raw)
    if not path.is_absolute():
        raise RealDeliveryRefused(
            'credential path must be absolute and outside this repository'
        )
    try:
        path.resolve().relative_to(_REPO_ROOT.resolve())
    except ValueError:
        return RealDeliveryPlan(credential_path=path)
    raise RealDeliveryRefused('credential path must be outside this repository')


def require_isolated_emulator_host(host: str) -> str:
    if host != FIRESTORE_HOST:
        raise RealDeliveryRefused(
            f'refusing Firestore host {host!r}; expected {FIRESTORE_HOST}'
        )
    return host


def seed_demo_caretaker_if_absent(storage: Any) -> str:
    """Create the labeled emulator profile only when that document is absent.

    Existing user and registration documents are left in place.
    """
    path = f'users/{DEMO_UID}'
    if storage.get(path) is not None:
        return 'left_existing'
    storage.commit([
        WriteOp(path=path, data=dict(_DEMO_PROFILE), require_absent=True),
    ])
    return 'seeded'


def compose_real_delivery_service(
    *,
    storage: Any,
    delivery: Any,
    verifier: Any | None = None,
) -> RegistrationConfirmationService:
    return RegistrationConfirmationService(
        verifier=verifier if verifier is not None else DemoIdentityVerifier(),
        storage=storage,
        delivery=delivery,
        policy=PROPOSED_ENROLLMENT_CHALLENGE_POLICY,
    )


def build_fcm_delivery(info: dict[str, Any]) -> FcmEnrollmentChallengeDelivery:
    return FcmEnrollmentChallengeDelivery(
        project_id=FCM_PROJECT_ID,
        endpoint=FCM_SEND_ENDPOINT,
        token_provider=GoogleServiceAccountTokenProvider(info),
        http_post=UrllibFcmPoster(),
    )


def run_real_delivery(plan: RealDeliveryPlan, host: str) -> None:
    """Open the credential and serve. Callers and tests must not do this."""
    checked = require_isolated_emulator_host(host)
    info = load_service_account_info(plan.credential_path)
    storage = EmulatorFirestoreStorage(
        project_id=EMULATOR_PROJECT,
        emulator_host=checked,
    )
    seeded = seed_demo_caretaker_if_absent(storage)
    service = compose_real_delivery_service(
        storage=storage,
        delivery=build_fcm_delivery(info),
    )
    try:
        server = EnrollmentRealDeliveryServer(service, PORT)
    except OSError as exc:
        raise RealDeliveryRefused(
            f'enrollment demo port {HOST}:{PORT} is occupied ({exc})'
        ) from exc
    print(
        'evidence_kind=enrollment_fcm_demo identity=mocked delivery=fcm '
        f'storage=firestore_emulator http=real host={HOST}:{PORT} '
        f'firestore={checked} credentials=external profile_seed={seeded}',
        flush=True,
    )
    print(
        'policy=proposed_default lifetime_seconds=300 '
        'not_an_approved_production_policy',
        flush=True,
    )
    print('phone_base=http://127.0.0.1:18271', flush=True)
    print('adb_reverse=tcp:18271 tcp:18271', flush=True)
    print(
        'paths=' + ','.join(sorted(ENROLLMENT_PATHS)),
        flush=True,
    )
    print(f'enrollment_real_delivery_ready port={PORT}', flush=True)
    try:
        server.serve_forever()
    finally:
        server.server_close()


def _bearer(header: str | None) -> str:
    if not isinstance(header, str) or not header.startswith('Bearer '):
        return ''
    return header[len('Bearer '):].strip()


def main(argv: list[str] | None = None) -> None:
    import os

    try:
        plan = parse_real_delivery_args(
            list(sys.argv[1:] if argv is None else argv)
        )
        run_real_delivery(plan, os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
    except RealDeliveryRefused as exc:
        print(f'FAIL {exc.message}', file=sys.stderr)
        raise SystemExit(2) from exc


if __name__ == '__main__':
    main()
