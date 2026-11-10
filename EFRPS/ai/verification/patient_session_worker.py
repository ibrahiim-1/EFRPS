"""Explicit long-running local session worker. Fake/live delivery never inferred."""

import os
import sys
import uuid
from threading import Event

from ai.runtime.records.authenticated_hospital_access import _GuardedStorage
from ai.runtime.records.authenticated_patient_monitoring import patient_link
from ai.runtime.records.caretaker_emergency_alerts import format_alert_created_at
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.records.hospital_demo_directory import HospitalDemoRefused
from ai.runtime.records.hospital_demo_workflow import stored_run_workflow
from ai.runtime.records.patient_session_preparation import preparation_path, valid_job, worker_is_ready
from ai.runtime.records.storage import WriteOp
from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT, require_firestore_host
from ai.verification.shared_emergency_demo import (
    AutomaticSharedDispatch, STATE_ROOT, _FakeFcm, _gmail_transport, prepare_shared_run, phone,
)


class PatientSessionWorker:
    def __init__(self, storage, *, clock, state_root, delivery, push_factory, email_factory):
        if delivery not in ('fake', 'live'):
            raise ValueError('Explicit delivery mode required')
        self.storage, self.clock, self.state_root = storage, clock, state_root
        self.delivery, self.push_factory, self.email_factory = delivery, push_factory, email_factory
        self.worker_id = uuid.uuid4().hex
        self.workers = {}

    def tick(self):
        jobs = self.storage.patient_session_preparations()
        active_runs = {doc.data.get('runId') for _, doc in jobs}
        self.workers = {run: worker for run, worker in self.workers.items() if run in active_runs}
        for uid, observed in jobs:
            try:
                self._one(uid, observed)
            except Exception:
                # No preparation/provider retry after uncertain work. Readiness expires.
                # One bad owner must not stop other queued owners.
                continue

    def _one(self, uid, observed):
        data = valid_job(uid, observed)
        caretaker, link, guards = patient_link(self.storage, uid)
        if data.get('caretakerUid') != caretaker or data.get('linkId') != link:
            return
        path, run = preparation_path(uid), data['runId']
        if data['status'] == 'queued':
            binding = self.storage.get(f'patientMonitoringBindings/{uid}')
            if (None if binding is None else binding.data) != data['bindingSnapshot']:
                raise HospitalDemoRefused('monitoring_binding_changed', 409)
            claimed = {**data, 'status': 'preparing', 'workerId': self.worker_id}
            _GuardedStorage(self.storage, guards).commit([WriteOp(path, claimed, expected_version=observed.version)])
            # Claim is durable before any processor/journal work; another worker cannot repeat it.
            try:
                job = self.storage.get(path)
                # prepare_shared_run adds its own profile/link guards; do not nest the same guard paths.
                guarded = _GuardedStorage(self.storage, {path: job})
                prepare_shared_run(
                    guarded, uid=caretaker, patient_uid=uid, clock=self.clock, state_root=self.state_root,
                    run_id=run, locked_monitoring=True, expected_binding=data['bindingSnapshot'], app_prepared=True)
                self._dispatch(run)  # Load/validate the run before reporting worker readiness.
                if patient_link(self.storage, uid)[:2] != (caretaker, link):
                    raise HospitalDemoRefused('caretaker_link_required', 403)
                guarded.check()
                _GuardedStorage(self.storage, patient_link(self.storage, uid)[2]).commit([WriteOp(
                    path, {**claimed, 'status': 'ready', 'delivery': self.delivery,
                           'workerCheckedAt': format_alert_created_at(self.clock.now())},
                    expected_version=guarded.guards[path].version)])
            except Exception:
                current = self.storage.get(path)
                if current is not None and current.data.get('runId') == run and current.data.get('workerId') == self.worker_id:
                    self.storage.commit([WriteOp(path, {**current.data, 'status': 'failed', 'workerCheckedAt': None},
                                                 expected_version=current.version)])
                raise
            return
        if data['status'] != 'ready':
            return  # An interrupted preparing job is uncertain; never regenerate it automatically.
        if data.get('delivery') != self.delivery:
            return  # Never change a saved run's fake/live delivery mode.
        if data.get('workerId') != self.worker_id:
            if worker_is_ready(self.storage, uid, run, link, self.clock.now()):
                return  # Still owned by a live worker.
            data = {**data, 'workerId': self.worker_id, 'workerCheckedAt': None}
            _GuardedStorage(self.storage, guards).commit([WriteOp(path, data, expected_version=observed.version)])
            observed = self.storage.get(path)
            _, _, guards = patient_link(self.storage, uid)
        binding = self.storage.get(f'patientMonitoringBindings/{uid}')
        if (binding is None or binding.data.get('runId') != run or binding.data.get('linkId') != link
                or binding.data.get('ownerUid') != uid or binding.data.get('active') is not True):
            return
        guarded = _GuardedStorage(self.storage, {**guards, path: observed, f'patientMonitoringBindings/{uid}': binding})
        guarded.check()
        workflow = stored_run_workflow(guarded, run, clock=self.clock.now)
        workflow.execute(actor='admin', action='view')
        self._dispatch(run).tick()
        guarded.check()
        _GuardedStorage(self.storage, {**patient_link(self.storage, uid)[2],
                                      f'patientMonitoringBindings/{uid}': guarded.guards[f'patientMonitoringBindings/{uid}']}).commit([WriteOp(
            path, {**data, 'workerCheckedAt': format_alert_created_at(self.clock.now())}, expected_version=guarded.guards[path].version)])

    def _dispatch(self, run):
        if run not in self.workers:
            self.workers[run] = AutomaticSharedDispatch(
                self.storage, run_id=run, clock=self.clock, state_root=self.state_root, delivery=self.delivery,
                push_factory=self.push_factory, email_factory=self.email_factory)
        return self.workers[run]


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    fake = args == ['--fake-delivery']
    live = len(args) == 3 and args[:2] == ['--real-delivery', '--fcm-credentials']
    if not fake and not live:
        raise SystemExit('Use --fake-delivery OR --real-delivery --fcm-credentials EXTERNAL_PATH')
    host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
    storage = EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host)
    if live and not sys.stdin.isatty():
        raise SystemExit('Interactive Gmail input required')
    fcm = _FakeFcm() if fake else None
    email = (lambda _address, _incident: None) if fake else _gmail_transport()
    worker = PatientSessionWorker(
        storage, clock=SystemUtcClock(), state_root=STATE_ROOT, delivery='fake' if fake else 'live',
        push_factory=(lambda: (fcm, fcm.post)) if fake else lambda: phone._real_transport(args[2]),
        email_factory=lambda: email)
    print(f'patient_session_worker_ready delivery={worker.delivery} storage=local_emulator synthetic_falls_only', flush=True)
    stopping = Event()
    try:
        while True:
            worker.tick()
            stopping.wait(2)
    except KeyboardInterrupt:
        pass


if __name__ == '__main__':
    main()
