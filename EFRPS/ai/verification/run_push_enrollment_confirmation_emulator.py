"""Isolated Firestore emulator durability for enrollment confirmation.

Evidence label: emulator_durability.
Identity and challenge delivery in this process are mocked. The atomic
commit is the local Firestore emulator at 127.0.0.1:8270, project
demo-efrps-accounts. This does not use a production storage client and does
not touch the manual registration stack.
"""

from __future__ import annotations

import os
import sys
from datetime import datetime, timezone

from ai.runtime.records.caretaker_emergency_alert_push import (
    device_registration_path,
    registration_document_id,
)
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.production_auth_verifier import VerifiedFirebaseIdentity
from ai.runtime.records.production_registration_confirmation import (
    PRODUCTION_REGISTRATION_PROJECT_ID,
    TEST_ENROLLMENT_CHALLENGE_POLICY,
    FakeChallengeDelivery,
    RegistrationConfirmationService,
    enrollment_admission_path,
    enrollment_challenge_path,
)
from ai.runtime.records.storage import PreconditionFailed, WriteOp

EVIDENCE = 'emulator_durability'
REQUIRED_HOST = '127.0.0.1:8270'
EMULATOR_PROJECT = 'demo-efrps-accounts'
APP = 'com.example.efrps_mobile'
UID = 'caretakerA'
NOW = datetime(2026, 10, 18, 0, 0, tzinfo=timezone.utc)


class FakeVerifier:
    def verify(self, id_token: str) -> VerifiedFirebaseIdentity:
        if id_token != 'good-token':
            raise RuntimeError('unexpected token')
        return VerifiedFirebaseIdentity(uid=UID)


def fail(message: str) -> None:
    print(f'FAIL {message}')
    raise SystemExit(1)


def main() -> None:
    host = os.environ.get('FIRESTORE_EMULATOR_HOST', '')
    if host != REQUIRED_HOST:
        fail(f'refusing Firestore host {host!r}; expected {REQUIRED_HOST}')
    print(
        f'evidence_kind={EVIDENCE} identity=mocked delivery=fake '
        f'storage=firestore_emulator host={host} project={EMULATOR_PROJECT}'
    )
    print(
        'policy=test '
        f'lifetime_seconds={TEST_ENROLLMENT_CHALLENGE_POLICY.lifetime_seconds} '
        '(not the production policy)'
    )
    storage = EmulatorFirestoreStorage(
        project_id=EMULATOR_PROJECT,
        emulator_host=host,
    )
    storage.commit([
        WriteOp(
            path=f'users/{UID}',
            data={'role': 'caretaker', 'status': 'active', 'displayName': UID},
            require_absent=True,
        ),
    ])
    delivery = FakeChallengeDelivery()
    service = RegistrationConfirmationService(
        verifier=FakeVerifier(),
        storage=storage,
        delivery=delivery,
        policy=TEST_ENROLLMENT_CHALLENGE_POLICY,
        now=lambda: NOW,
    )
    body = {
        'projectId': PRODUCTION_REGISTRATION_PROJECT_ID,
        'androidAppId': APP,
        'installationId': 'install-emu',
        'registrationToken': 'emulator-synthetic-token',
        'enrollmentRequestId': 'enroll-emu',
    }
    status, began = service.handle('begin', id_token='good-token', body=body)
    if status != 200:
        fail(f'begin {status} {began}')
    secret = delivery.delivered[0].challenge
    if secret in str(began):
        fail('begin response contained the secret')
    admission_path = enrollment_admission_path(
        project_id=PRODUCTION_REGISTRATION_PROJECT_ID,
        owner_uid=UID,
    )
    admission_before = storage.get(admission_path)
    if admission_before is None or admission_before.data.get('heldRequestIds') != ['enroll-emu']:
        fail('begin did not admit exactly one held request')
    stale_admission = admission_before.version
    challenge_before = storage.get(enrollment_challenge_path(
        project_id=PRODUCTION_REGISTRATION_PROJECT_ID,
        owner_uid=UID,
        enrollment_request_id='enroll-emu',
    ))
    if challenge_before is None:
        fail('challenge missing before confirm')
    stale = challenge_before.version
    attempts_before = storage.commit_attempts
    status, confirmed = service.handle(
        'confirm',
        id_token='good-token',
        body={**body, 'proof': secret},
    )
    if status != 200 or confirmed.get('duplicate') or confirmed.get('bindingGeneration') != 1:
        fail(f'confirm {status} {confirmed}')
    if storage.commit_attempts != attempts_before + 1:
        fail('confirm was not one emulator commit')
    challenge = storage.get(enrollment_challenge_path(
        project_id=PRODUCTION_REGISTRATION_PROJECT_ID,
        owner_uid=UID,
        enrollment_request_id='enroll-emu',
    ))
    reg_id = registration_document_id(
        project_id=PRODUCTION_REGISTRATION_PROJECT_ID,
        owner_uid=UID,
        installation_id='install-emu',
    )
    registration = storage.get(device_registration_path(UID, reg_id))
    if challenge is None or registration is None:
        fail('emulator documents missing after confirm')
    if secret in str(challenge.data):
        fail('emulator challenge stored the secret')
    if challenge.data.get('status') != 'confirmed':
        fail('challenge was not consumed')
    if registration.data.get('active') is not True:
        fail('registration was not activated')
    released = storage.get(admission_path)
    if released is None or released.data.get('heldRequestIds') != []:
        fail('confirm did not release the admission slot')
    try:
        storage.commit([
            WriteOp(
                path=admission_path,
                data=dict(admission_before.data),
                expected_version=stale_admission,
            ),
        ])
    except PreconditionFailed:
        pass
    else:
        fail('stale admission version was accepted')
    if storage.get(admission_path).data.get('heldRequestIds') != []:
        fail('stale admission write restored a held slot')
    try:
        storage.commit([
            WriteOp(
                path=enrollment_challenge_path(
                    project_id=PRODUCTION_REGISTRATION_PROJECT_ID,
                    owner_uid=UID,
                    enrollment_request_id='enroll-emu',
                ),
                data=dict(challenge_before.data),
                expected_version=stale,
            ),
        ])
    except PreconditionFailed:
        pass
    else:
        fail('stale challenge version was accepted')
    status, duplicate = service.handle(
        'confirm',
        id_token='good-token',
        body={**body, 'proof': secret},
    )
    if status != 200 or duplicate.get('duplicate') is not True:
        fail(f'duplicate {status} {duplicate}')
    if duplicate.get('bindingGeneration') != 1:
        fail('duplicate minted a new generation')
    live = storage.get(device_registration_path(UID, reg_id))
    if live is None or live.data.get('bindingGeneration') != 1 or live.data.get('active') is not True:
        fail('stale write changed the registration')
    status, deactivated = service.handle(
        'deactivate',
        id_token='good-token',
        body={
            'projectId': PRODUCTION_REGISTRATION_PROJECT_ID,
            'androidAppId': APP,
            'installationId': 'install-emu',
            'bindingGeneration': 1,
        },
    )
    if deactivated.get('outcome') != 'deactivated':
        fail(f'deactivate {status} {deactivated}')
    status, replay = service.handle(
        'confirm',
        id_token='good-token',
        body={**body, 'proof': secret},
    )
    if replay.get('error') != 'challenge_consumed':
        fail(f'replay {status} {replay}')
    inactive = storage.get(device_registration_path(UID, reg_id))
    if inactive is None or inactive.data.get('active') is not False:
        fail('replay reactivated the registration')
    print('emulator_durability_ok')


if __name__ == '__main__':
    try:
        main()
    except Exception as exc:
        print(f'FAIL {type(exc).__name__}: {exc}')
        sys.exit(1)
