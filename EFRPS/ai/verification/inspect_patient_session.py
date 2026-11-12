"""Read-only operator lookup of the current app-prepared Patient demo run.

Only demo-efrps-accounts on 127.0.0.1:8280 is supported. No cloud credentials,
workflow execution, readiness authorization, preparation or sends.
"""

import argparse
import os
import re
import sys
from datetime import datetime, timezone

from ai.runtime.records.authenticated_patient_monitoring import patient_link
from ai.runtime.records.caretaker_emergency_alert_push import parse_operational_utc
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.patient_session_preparation import WORKER_WINDOW, preparation_path, valid_job
from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT, require_firestore_host


class InspectionRefused(ValueError):
    pass


def _uid(value):
    if not isinstance(value, str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,128}', value):
        raise InspectionRefused('invalid_patient_uid')
    return value


def inspect_current(storage, patient, *, now):
    patient = _uid(patient)
    caretaker, link, observations = patient_link(storage, patient)
    job_path = preparation_path(patient)
    job = storage.get(job_path)
    if job is None:
        raise InspectionRefused('preparation_missing')
    data = valid_job(patient, job)
    if data['status'] != 'ready':
        raise InspectionRefused('preparation_' + data['status'])
    if type(data.get('schemaVersion')) is not int or data.get('caretakerUid') != caretaker or data.get('linkId') != link:
        raise InspectionRefused('preparation_link_mismatch')
    run = data['runId']  # valid_job accepts exactly 32 lowercase hex characters.
    delivery = data.get('delivery')
    source = data.get('eventSource', 'manual_synthetic')
    if delivery not in ('fake', 'live') or source not in ('manual_synthetic', 'recorded_sisfall') or (
            source == 'recorded_sisfall' and delivery != 'fake'):
        raise InspectionRefused('invalid_delivery_or_source')
    binding_path = f'patientMonitoringBindings/{patient}'
    binding = storage.get(binding_path)
    if (binding is None or type(binding.data.get('schemaVersion')) is not int
            or binding.data.get('active') is not True or binding.data != {
            'schemaVersion': 1, 'ownerUid': patient, 'runId': run, 'linkId': link, 'active': True}):
        raise InspectionRefused('current_binding_mismatch')
    run_path = f'hospitalDemoRuns/{run}'
    case = storage.get(run_path)
    state = {} if case is None else case.data
    incident = state.get('fallDocumentId')
    if (state.get('runId') != run or state.get('patientId') != patient or state.get('patientAccountUid') != patient
            or state.get('sourceLinkId') != link or state.get('appPrepared') is not True
            or not isinstance(incident, str) or not re.fullmatch(r'[a-f0-9]{64}', incident)):
        raise InspectionRefused('current_case_mismatch')
    observations = {**observations, job_path: job, binding_path: binding, run_path: case}
    # Version reads only. Never use the workflow's view/_GuardedStorage.check,
    # whose normal operational behavior may commit routing or authority guards.
    for path, observed in observations.items():
        current = storage.get(path)
        if current is None or current.version != observed.version:
            raise InspectionRefused('session_changed_read_again')
    try:
        checked = parse_operational_utc(data.get('workerCheckedAt'), field='workerCheckedAt')
        fresh = now - WORKER_WINDOW < checked <= now
    except (TypeError, ValueError):
        fresh = False
    return {'runId': run, 'incidentId': incident, 'eventSource': source,
            'delivery': delivery, 'workerFresh': fresh}


def main(argv=None, *, environ=None, storage_factory=EmulatorFirestoreStorage):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--patient-uid', required=True)
    parser.add_argument('--run-id-only', action='store_true',
                        help='Print only the validated current run for the CMD helper; errors use stderr.')
    args = parser.parse_args(argv)
    env = os.environ if environ is None else environ
    try:
        patient = _uid(args.patient_uid)
        host = require_firestore_host(env.get('FIRESTORE_EMULATOR_HOST', ''))
        if env.get('FIREBASE_AUTH_EMULATOR_HOST', '').strip():
            raise InspectionRefused('auth_emulator_not_supported')
        result = inspect_current(storage_factory(project_id=EMULATOR_PROJECT, emulator_host=host),
                                 patient, now=datetime.now(timezone.utc))
    except InspectionRefused as error:
        print(f'FAIL {error}', file=sys.stderr)
        return 2
    except Exception:
        # Do not echo backend bodies, credential-like fields or untrusted strings.
        print('FAIL session_inspection_failed', file=sys.stderr)
        return 2
    if args.run_id_only:
        print(result['runId'])
    else:
        print('storage=firestore_emulator lookup=read_only not_monitoring_authorization')
        for key, value in result.items():
            print(f'{key}={value}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
