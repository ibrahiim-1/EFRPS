"""Isolated Firestore :8240 caretaker emergency alert publisher E2E.

Prefer:

  cd backend && npm run test:caretaker-emergency-alerts-emulator

Leaves 8230/9230/5230 manual stack and other reserved ports untouched.
"""

from __future__ import annotations

import json
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.patient_decision_engine import EFRPSPatientDecisionEngine
from ai.runtime.records.allocation import AllocationState, NamespaceBinding
from ai.runtime.records.caretaker_emergency_alerts import (
    ALERT_STATUS_CREATED,
    ALERT_STATUS_SKIPPED_NON_EMERGENCY,
    emergency_alert_path,
)
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.fall_response import (
    OUTCOME_APPLIED,
    OUTCOME_TIMEOUT_APPLIED,
    TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
    FixedClock,
    PublicationJournalStore,
)
from ai.runtime.records.fall_response_processor import (
    FallResponseProcessor,
    seed_patient_command,
)
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.projection import PatientRecordProjector
from ai.runtime.records.storage import WriteOp

PROJECT = 'demo-efrps-accounts'
PREFERRED = '127.0.0.1:8240'
# Do not collide with manual UI stack or other disposable stacks.
RESERVED = frozenset(
    {8080, 9099, 8200, 9200, 8210, 9210, 8220, 8230, 9230, 4430, 5230}
)


def _host() -> str:
    env = os.environ.get('FIRESTORE_EMULATOR_HOST', '').strip() or PREFERRED
    _project, host, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=env
    )
    if port in RESERVED:
        raise SystemExit(
            f'Port {port} is reserved for an existing stack. Use isolated :8240.'
        )
    return format_emulator_netloc(host, port)


def _seed_user(storage: EmulatorFirestoreStorage, uid: str, role: str) -> None:
    if storage.get(f'users/{uid}') is not None:
        return
    storage.commit(
        [
            WriteOp(
                path=f'users/{uid}',
                data={
                    'displayName': uid,
                    'email': f'{uid}@efrps.local',
                    'role': role,
                    'status': 'active',
                },
                require_absent=True,
            )
        ]
    )


def _seed_link(
    storage: EmulatorFirestoreStorage,
    *,
    patient_id: str,
    caretaker_id: str,
    link_id: str,
) -> None:
    storage.commit(
        [
            WriteOp(
                path=f'relationships/{link_id}',
                data={
                    'linkId': link_id,
                    'patientId': patient_id,
                    'caretakerId': caretaker_id,
                    'status': 'active',
                    'sourceLinkRequestId': f'lr_{link_id}',
                },
                require_absent=True,
            )
        ]
    )
    storage.commit(
        [
            WriteOp(
                path=f'patientLinkState/{patient_id}',
                data={
                    'patientId': patient_id,
                    'phase': 'linked',
                    'activeLinkId': link_id,
                    'activeCaretakerId': caretaker_id,
                    'pendingLinkRequestId': None,
                    'pendingUnlinkRequestId': None,
                },
                require_absent=True,
            )
        ]
    )


def _seed_fall(
    storage: EmulatorFirestoreStorage,
    *,
    patient_id: str,
    install: str,
    epoch: str,
    runtime_event: str,
    clinical_start: datetime,
) -> tuple[str, dict]:
    namespace = f'{install}:{epoch}'
    fall_doc_id = document_id_for(namespace, runtime_event)
    engine = EFRPSPatientDecisionEngine(patient_id)
    engine.create_possible_fall_event(
        event_id=runtime_event,
        started_at=clinical_start,
        peak_probability=0.88,
        positive_window_count=1,
    )
    binding = NamespaceBinding(
        patient_id=patient_id, install_id=install, allocation_epoch=epoch
    )
    allocation = AllocationState(
        patient_id=patient_id,
        install_id=install,
        allocation_epoch=epoch,
        risk_sequence=0,
    )
    projector = PatientRecordProjector(binding, allocation=allocation)
    fall = projector.project_fall_event(engine.events[0])
    assert fall.document_id == fall_doc_id
    _seed_user(storage, patient_id, 'patient')
    storage.commit(
        [
            WriteOp(
                path=f'patients/{patient_id}/fallEvents/{fall_doc_id}',
                data=dict(fall.data),
                require_absent=True,
            )
        ]
    )
    return fall_doc_id, engine.export_state()


def _profile_lookup(storage: EmulatorFirestoreStorage):
    def lookup(uid: str):
        doc = storage.get(f'users/{uid}')
        return doc.data if doc is not None else None

    return lookup


def main() -> int:
    host = _host()
    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=host)
    clinical = datetime(2026, 3, 2, 10, 0, 0, 995000)
    t0 = datetime(2026, 10, 15, 14, 0, 0, tzinfo=timezone.utc)
    summary: dict = {'emulator': host, 'cases': []}

    with TemporaryDirectory(prefix='efrps-cea-e2e-') as tmp:
        # CALL_FOR_HELP → alert created
        patient = 'emu_cea_help'
        care = 'emu_cea_care_help'
        link = 'rel_emu_cea_help'
        _seed_user(storage, care, 'caretaker')
        fall_id, state = _seed_fall(
            storage,
            patient_id=patient,
            install='install_cea_help',
            epoch='epoch_cea_help_1',
            runtime_event='PFE_CEA_HELP',
            clinical_start=clinical,
        )
        _seed_link(storage, patient_id=patient, caretaker_id=care, link_id=link)
        clock = FixedClock(t0)
        proc = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'help',
            profile_lookup=_profile_lookup(storage),
            clock=clock,
        )
        proc.arm(
            patient_id=patient,
            fall_document_id=fall_id,
            engine_state=state,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        seed_patient_command(
            storage,
            patient_id=patient,
            command_id='cmd_cea_help',
            fall_document_id=fall_id,
            action='CALL_FOR_HELP',
            submitted_at=t0 + timedelta(seconds=2),
        )
        result = proc.process_command(patient_id=patient, command_id='cmd_cea_help')
        assert result.outcome == OUTCOME_APPLIED, result
        alert = storage.get(emergency_alert_path(link, fall_id))
        assert alert is not None
        assert alert.data['resolutionStatus'] == 'EMERGENCY_USER_REQUESTED'
        journal = PublicationJournalStore(
            Path(tmp) / 'help' / patient / 'journals' / f'{fall_id}.json'
        ).load()
        assert journal is not None and journal.alerts_published
        assert journal.alert_publication_status == ALERT_STATUS_CREATED
        summary['cases'].append(
            {
                'case': 'CALL_FOR_HELP',
                'fallDocumentId': fall_id,
                'alertPath': emergency_alert_path(link, fall_id),
                'status': alert.data['resolutionStatus'],
            }
        )

        # Timeout → EMERGENCY_NO_RESPONSE alert
        patient_t = 'emu_cea_timeout'
        care_t = 'emu_cea_care_timeout'
        link_t = 'rel_emu_cea_timeout'
        _seed_user(storage, care_t, 'caretaker')
        fall_t, state_t = _seed_fall(
            storage,
            patient_id=patient_t,
            install='install_cea_to',
            epoch='epoch_cea_to_1',
            runtime_event='PFE_CEA_TO',
            clinical_start=clinical,
        )
        _seed_link(
            storage, patient_id=patient_t, caretaker_id=care_t, link_id=link_t
        )
        clock_t = FixedClock(t0)
        proc_t = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'timeout',
            profile_lookup=_profile_lookup(storage),
            clock=clock_t,
        )
        proc_t.arm(
            patient_id=patient_t,
            fall_document_id=fall_t,
            engine_state=state_t,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        clock_t.advance(TEST_ONLY_DEFAULT_RESPONSE_WINDOW + timedelta(seconds=1))
        result_t = proc_t.process_timeout(
            patient_id=patient_t, fall_document_id=fall_t
        )
        assert result_t.outcome == OUTCOME_TIMEOUT_APPLIED, result_t
        alert_t = storage.get(emergency_alert_path(link_t, fall_t))
        assert alert_t is not None
        assert alert_t.data['resolutionStatus'] == 'EMERGENCY_NO_RESPONSE'
        summary['cases'].append(
            {
                'case': 'TIMEOUT_NO_RESPONSE',
                'fallDocumentId': fall_t,
                'alertPath': emergency_alert_path(link_t, fall_t),
                'status': alert_t.data['resolutionStatus'],
            }
        )

        # IM_OK → skipped (no alert doc)
        patient_ok = 'emu_cea_ok'
        care_ok = 'emu_cea_care_ok'
        link_ok = 'rel_emu_cea_ok'
        _seed_user(storage, care_ok, 'caretaker')
        fall_ok, state_ok = _seed_fall(
            storage,
            patient_id=patient_ok,
            install='install_cea_ok',
            epoch='epoch_cea_ok_1',
            runtime_event='PFE_CEA_OK',
            clinical_start=clinical,
        )
        _seed_link(
            storage, patient_id=patient_ok, caretaker_id=care_ok, link_id=link_ok
        )
        clock_ok = FixedClock(t0)
        proc_ok = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'ok',
            profile_lookup=_profile_lookup(storage),
            clock=clock_ok,
        )
        proc_ok.arm(
            patient_id=patient_ok,
            fall_document_id=fall_ok,
            engine_state=state_ok,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        seed_patient_command(
            storage,
            patient_id=patient_ok,
            command_id='cmd_cea_ok',
            fall_document_id=fall_ok,
            action='IM_OK',
            submitted_at=t0 + timedelta(seconds=2),
        )
        result_ok = proc_ok.process_command(
            patient_id=patient_ok, command_id='cmd_cea_ok'
        )
        assert result_ok.outcome == OUTCOME_APPLIED, result_ok
        assert storage.get(emergency_alert_path(link_ok, fall_ok)) is None
        journal_ok = PublicationJournalStore(
            Path(tmp) / 'ok' / patient_ok / 'journals' / f'{fall_ok}.json'
        ).load()
        assert journal_ok is not None and journal_ok.alerts_published
        assert (
            journal_ok.alert_publication_status == ALERT_STATUS_SKIPPED_NON_EMERGENCY
        )
        summary['cases'].append(
            {
                'case': 'IM_OK_SKIP',
                'fallDocumentId': fall_ok,
                'alertPath': None,
                'journalStatus': journal_ok.alert_publication_status,
            }
        )

        # Crash after clinical completion, recover alert
        patient_r = 'emu_cea_recover'
        care_r = 'emu_cea_care_recover'
        link_r = 'rel_emu_cea_recover'
        _seed_user(storage, care_r, 'caretaker')
        fall_r, state_r = _seed_fall(
            storage,
            patient_id=patient_r,
            install='install_cea_rec',
            epoch='epoch_cea_rec_1',
            runtime_event='PFE_CEA_REC',
            clinical_start=clinical,
        )
        _seed_link(
            storage, patient_id=patient_r, caretaker_id=care_r, link_id=link_r
        )
        clock_r = FixedClock(t0)
        proc_r = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'recover',
            profile_lookup=_profile_lookup(storage),
            clock=clock_r,
        )
        proc_r.arm(
            patient_id=patient_r,
            fall_document_id=fall_r,
            engine_state=state_r,
            response_window=TEST_ONLY_DEFAULT_RESPONSE_WINDOW,
        )
        seed_patient_command(
            storage,
            patient_id=patient_r,
            command_id='cmd_cea_rec',
            fall_document_id=fall_r,
            action='CALL_FOR_HELP',
            submitted_at=t0 + timedelta(seconds=2),
        )
        proc_r.test_fail_after_projection_publish = True
        try:
            proc_r.process_command(patient_id=patient_r, command_id='cmd_cea_rec')
            raise AssertionError('expected labeled fault')
        except RuntimeError:
            pass
        assert storage.get(emergency_alert_path(link_r, fall_r)) is None
        fall_doc = storage.get(f'patients/{patient_r}/fallEvents/{fall_r}')
        assert fall_doc is not None
        assert fall_doc.data['status'] == 'EMERGENCY_USER_REQUESTED'
        proc_r2 = FallResponseProcessor(
            storage,
            state_dir=Path(tmp) / 'recover',
            profile_lookup=_profile_lookup(storage),
            clock=clock_r,
        )
        proc_r2.process_command(patient_id=patient_r, command_id='cmd_cea_rec')
        alert_r = storage.get(emergency_alert_path(link_r, fall_r))
        assert alert_r is not None
        summary['cases'].append(
            {
                'case': 'CRASH_RECOVERY',
                'fallDocumentId': fall_r,
                'alertPath': emergency_alert_path(link_r, fall_r),
                'status': alert_r.data['resolutionStatus'],
            }
        )

    print(json.dumps(summary, indent=2, sort_keys=True))
    print(
        'PASS: isolated caretaker emergency alert emulator processed '
        'CALL_FOR_HELP, timeout, IM_OK skip, and crash recovery.'
    )
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
