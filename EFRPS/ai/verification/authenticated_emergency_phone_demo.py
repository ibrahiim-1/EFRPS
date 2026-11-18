"""Explicit operator-fixture preparation and single-attempt phone demo.

Default: no I/O. --prepare writes local emulator fixtures through the real
fall-response processor (synthetic fall input, not sensor/model evidence).
--send-one alone may read the selected external FCM JSON and call Google.
Never writes production data, changes enrollment, or automatically retries.
"""

from __future__ import annotations

import json
import os
import re
import sys
import uuid
from datetime import datetime, timedelta
from pathlib import Path

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.fall_events import STATUS_POSSIBLE_FALL
from ai.runtime.records.allocation import AllocationState, NamespaceBinding
from ai.runtime.records.caretaker_emergency_alert_push import (
    PushDispatchPolicy, list_active_android_registrations_for_owner,
    list_created_alert_candidates_from_state_dir, locked_relationship_still_authorizes,
    parse_operational_utc, push_dispatch_document_id, push_dispatch_path,
    verify_matching_stored_alert,
)
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import OUTCOME_APPLIED, OUTCOME_TIMEOUT_APPLIED, SystemUtcClock
from ai.runtime.records.fall_response_processor import FallResponseProcessor, seed_patient_command
from ai.runtime.records.fcm_emergency_alert_transport import dispatch_fcm_emergency_alerts
from ai.runtime.records.fcm_http_v1 import (
    FCM_PROJECT_ID, GoogleServiceAccountTokenProvider, UrllibFcmPoster,
    load_service_account_info, service_account_readiness,
)
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.storage import WriteOp
from ai.verification.authenticated_enrollment_local import (
    EMULATOR_PROJECT, AuthenticatedEnrollmentRefused, parse_options,
    require_active_emulator_profile, require_caretaker_uid, require_firestore_host,
)
from ai.verification.serve_authenticated_enrollment import _external_path

STATE_ROOT = Path(__file__).resolve().parents[2] / 'ai/evaluation/FallResponse/authenticated_emergency_demo'
DEMO_POLICY = PushDispatchPolicy(
    ttl=timedelta(seconds=300), max_attempts_per_target=1, max_registrations=1,
    claim_lease=timedelta(seconds=30), base_retry_delay=timedelta(seconds=1),
    label='DEMO_SINGLE_ATTEMPT_300S',
)


class DemoRefused(Exception):
    def __init__(self, code):
        self.code = code if code in {
            'no_single_active_registration', 'demo_not_ready', 'expired_fixture',
            'attempt_already_planned', 'invalid_run', 'uid_mismatch', 'credential_unavailable',
        } else 'demo_not_ready'
        super().__init__(self.code)


def _single_registration(storage, uid):
    require_active_emulator_profile(storage, uid)
    registrations = list_active_android_registrations_for_owner(
        storage, project_id=FCM_PROJECT_ID, owner_uid=uid,
    )
    if len(registrations) != 1:
        raise DemoRefused('no_single_active_registration')


def _run_path(root, run_id):
    if not isinstance(run_id, str) or re.fullmatch(r'[a-f0-9]{32}', run_id) is None:
        raise DemoRefused('invalid_run')
    return Path(root) / run_id


def _synthetic_engine(patient, run_id):
    engine = EFRPSPatientDecisionEngine(patient)
    engine.create_possible_fall_event(
        event_id=f'PFE_{run_id}', started_at=datetime(2026, 3, 2, 10, 0, 0, 995000),
        peak_probability=0.9, positive_window_count=1,
    )
    return engine


def prepare_fixture(storage, *, uid, clock, state_root=STATE_ROOT, run_id=None, engine_for_patient=None,
                    patient_uid=None, confirmation=None):
    uid = require_caretaker_uid(uid)
    if patient_uid is None:
        _single_registration(storage, uid)
    else:
        from ai.runtime.records.authenticated_patient_monitoring import patient_link
        caretaker, existing_link, _ = patient_link(storage, patient_uid)
        if caretaker != uid:
            raise DemoRefused('uid_mismatch')
    run_id = uuid.uuid4().hex if run_id is None else run_id
    run = _run_path(state_root, run_id)
    run.mkdir(parents=True, exist_ok=False)
    patient = f'emu_emergency_{run_id}' if patient_uid is None else patient_uid
    link = f'rel_emergency_{run_id}' if patient_uid is None else existing_link
    engine = (
        _synthetic_engine(patient, run_id)
        if engine_for_patient is None else engine_for_patient(patient)
    )
    if (
        engine.patient_id != patient
        or len(engine.events) != 1
        or engine.events[0].status != STATUS_POSSIBLE_FALL
    ):
        raise DemoRefused('demo_not_ready')
    # Create-only, unique per run. Existing caretaker/profile/bindings are borrowed.
    if patient_uid is None:
        storage.commit([
            WriteOp(f'users/{patient}', {'role': 'patient', 'status': 'active',
                    'displayName': 'Synthetic phone-demo patient',
                    'email': 'synthetic-patient@example.invalid'}, require_absent=True),
            WriteOp(f'relationships/{link}', {'linkId': link, 'patientId': patient,
                    'caretakerId': uid, 'status': 'active',
                    'sourceLinkRequestId': f'fixture_{run_id}'}, require_absent=True),
            WriteOp(f'patientLinkState/{patient}', {'patientId': patient, 'phase': 'linked',
                    'activeLinkId': link, 'activeCaretakerId': uid,
                    'pendingLinkRequestId': None, 'pendingUnlinkRequestId': None}, require_absent=True),
        ])
    install_id = 'synthetic_emergency' if engine_for_patient is None else 'replay_emergency'
    binding = NamespaceBinding(
        patient_id=patient, install_id=install_id, allocation_epoch=f'epoch_{run_id}',
    )
    allocation = AllocationState(patient_id=patient, install_id=binding.install_id,
                                 allocation_epoch=binding.allocation_epoch, risk_sequence=0)
    projected = PatientRecordProjector(binding, allocation=allocation).project_fall_event(engine.events[0])
    storage.commit([WriteOp(f'patients/{patient}/fallEvents/{projected.document_id}',
                            dict(projected.data), require_absent=True)])
    processor = FallResponseProcessor(
        storage, state_dir=run,
        profile_lookup=lambda owner: (None if (doc := storage.get(f'users/{owner}')) is None else doc.data),
        clock=clock,
    )
    from ai.runtime.records.usb_monitoring_session import FALL_CONFIRMATION_WINDOW
    processor.arm(patient_id=patient, fall_document_id=projected.document_id,
                  engine_state=engine.export_state(),
                  response_window=FALL_CONFIRMATION_WINDOW if confirmation else timedelta(seconds=30),
                  armed_at=confirmation['detectedAt'] if confirmation else None)
    if confirmation and confirmation['decision'] == 'NO_RESPONSE':
        result = processor.process_timeout(patient_id=patient, fall_document_id=projected.document_id)
        expected_outcome = OUTCOME_TIMEOUT_APPLIED
    else:
        command = f'cmd_{run_id}'
        seed_patient_command(storage, patient_id=patient, command_id=command,
                             fall_document_id=projected.document_id, action='CALL_FOR_HELP',
                             submitted_at=confirmation['respondedAt'] if confirmation else clock.now())
        result = processor.process_command(patient_id=patient, command_id=command)
        expected_outcome = OUTCOME_APPLIED
    if result.outcome != expected_outcome:
        raise DemoRefused('demo_not_ready')
    manifest = {'schemaVersion': 1, 'runId': run_id, 'caretakerUid': uid,
                'patientId': patient, 'linkId': link, 'fallDocumentId': projected.document_id,
                **({'patientAccountUid': patient} if patient_uid is not None else {})}
    with (run / 'manifest.json').open('x', encoding='utf-8') as out:
        json.dump(manifest, out)
    return manifest


def read_fixture_manifest(state_root, run_id):
    path = _run_path(state_root, run_id) / 'manifest.json'
    if path.stat().st_size > 8192:
        raise DemoRefused('demo_not_ready')
    manifest = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(manifest, dict) or manifest.get('runId') != run_id:
        raise DemoRefused('uid_mismatch')
    return manifest


def send_fixture(storage, *, uid, run_id, clock, transport_factory, state_root=STATE_ROOT):
    uid = require_caretaker_uid(uid)
    run = _run_path(state_root, run_id)
    manifest = read_fixture_manifest(state_root, run_id)
    if manifest.get('caretakerUid') != uid:
        raise DemoRefused('uid_mismatch')
    candidates = list_created_alert_candidates_from_state_dir(run)
    if len(candidates) != 1:
        raise DemoRefused('demo_not_ready')
    candidate = candidates[0]
    if (candidate.patient_id != manifest.get('patientId')
            or candidate.fall_document_id != manifest.get('fallDocumentId')
            or candidate.alert_link_id != manifest.get('linkId')
            or candidate.alert_caretaker_id != uid):
        raise DemoRefused('demo_not_ready')
    _single_registration(storage, uid)
    if not locked_relationship_still_authorizes(
        storage, patient_id=candidate.patient_id, caretaker_id=uid, link_id=candidate.alert_link_id,
    ):
        raise DemoRefused('demo_not_ready')
    verify_matching_stored_alert(
        storage, patient_id=candidate.patient_id, caretaker_id=uid,
        link_id=candidate.alert_link_id, fall_document_id=candidate.fall_document_id,
        alert_created_at=candidate.alert_created_at,
    )
    expires = parse_operational_utc(candidate.alert_created_at, field='createdAt') + DEMO_POLICY.ttl
    if (expires - clock.now()).total_seconds() < 1:
        raise DemoRefused('expired_fixture')
    dispatch = push_dispatch_document_id(
        project_id=FCM_PROJECT_ID, link_id=candidate.alert_link_id,
        fall_document_id=candidate.fall_document_id,
    )
    if storage.get(push_dispatch_path(dispatch)) is not None:
        raise DemoRefused('attempt_already_planned')
    provider, poster = transport_factory()
    return dispatch_fcm_emergency_alerts(
        storage=storage, state_dir=run, policy=DEMO_POLICY, claim_owner_id=f'demo_{run_id}',
        token_provider=provider, http_post=poster, clock=clock,
    )


def _real_transport(path):
    info = load_service_account_info(_external_path(path))
    if service_account_readiness(info) != 'ready':
        raise DemoRefused('credential_unavailable')
    return GoogleServiceAccountTokenProvider(info), UrllibFcmPoster()


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    if not args:
        print('dry_run no_credentials_no_network use_explicit_prepare_or_send_one')
        return
    try:
        mode = args[0]
        if mode not in ('--prepare', '--send-one'):
            raise AuthenticatedEnrollmentRefused('invalid_arguments')
        values = {'--caretaker-uid'} if mode == '--prepare' else {'--caretaker-uid', '--run', '--fcm-credentials'}
        options = parse_options(args, switches=frozenset({mode}), values=frozenset(values))
        uid = require_caretaker_uid(options['--caretaker-uid'])
        host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
        storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
        clock = SystemUtcClock()
        if mode == '--prepare':
            result = prepare_fixture(storage, uid=uid, clock=clock)
            print('fixture=synthetic_fall real_processor local_emulator_only no_send')
            print(f"run_id={result['runId']}")
            print(f"fall_document_id={result['fallDocumentId']}")
        else:
            summary = send_fixture(
                storage, uid=uid, run_id=options['--run'], clock=clock,
                transport_factory=lambda: _real_transport(options['--fcm-credentials']),
            )
            print(f'worker_attempts={summary.targets_attempted} fcm_accepted={summary.targets_accepted} errors={len(summary.errors)}')
            print('acceptance_is_not_phone_receipt no_automatic_retry')
            if summary.targets_accepted != 1:
                raise SystemExit(2)
    except (DemoRefused, AuthenticatedEnrollmentRefused) as exc:
        print(f'FAIL {exc.code}', file=sys.stderr)
        raise SystemExit(2) from None
    except Exception:
        print('FAIL demo_not_ready', file=sys.stderr)
        raise SystemExit(2) from None


if __name__ == '__main__':
    main()
