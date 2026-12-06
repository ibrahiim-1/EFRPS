"""One operator-bound USB Patient session; local emulator and FAKE sends only."""
import argparse
from datetime import timedelta
from pathlib import Path
from threading import Event
import uuid

from ai.runtime import EFRPSPatientDecisionEngine
from ai.runtime.model_output_bridge import ModelOutputBridge
from ai.runtime.stream_preprocessing import StreamingPatientPipeline
from ai.runtime.tflite_runner import PreparedWindowPipeline
from ai.runtime.usb_serial_reader import USBSerialReader
from ai.runtime.records.authenticated_hospital_access import _GuardedStorage
from ai.runtime.records.authenticated_patient_monitoring import patient_link
from ai.runtime.records.caretaker_emergency_alert_push import parse_operational_utc
from ai.runtime.records.caretaker_emergency_alerts import format_alert_created_at
from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.records.hospital_demo_directory import HospitalDemoRefused
from ai.runtime.records.hospital_demo_workflow import stored_run_workflow, MONITORING_WINDOW
from ai.runtime.records.patient_session_preparation import preparation_path, valid_job
from ai.runtime.records.storage import PreconditionFailed, WriteOp
from ai.runtime.records.usb_monitoring_session import (
    FALL_CONFIRMATION_WINDOW, USB_SOURCE, pending_monitoring_expired, reserved_incident, usb_path,
)
from ai.runtime.records.validation import require_safe_patient_id
from ai.verification.check_mounted_imu_stream import preflight
from ai.verification.shared_emergency_demo import AutomaticSharedDispatch, STATE_ROOT, _FakeFcm, prepare_shared_run


# Preparation has its own limit. The acquisition cap applies to bounded demos.
PREPARATION_WINDOW = timedelta(minutes=10)
MAX_ACQUISITION_WINDOW = PREPARATION_WINDOW + MONITORING_WINDOW


def model_pipeline(uid, *, stream_type=StreamingPatientPipeline):
    engine = EFRPSPatientDecisionEngine(uid)
    prepared = PreparedWindowPipeline(ModelOutputBridge(engine, mode='live'))
    prepared._runner('sisfall')  # Load/Flex warm-up BEFORE opening a heartbeat-bound device.
    return engine, stream_type(prepared)


class USBPatientSessionWorker:
    continuous_monitoring = False
    source = USB_SOURCE
    run_path = staticmethod(usb_path)
    evidence_collection = 'patientUSBInputEvidence'
    pump_frames = 64
    default_pipeline = staticmethod(model_pipeline)

    def _record_failure(self, exc):
        self.last_error = type(exc).__name__  # Never log raw packets/credentials.

    def __init__(self, storage, *, uid, mount, reader_factory, clock, state_root,
                 push_factory, email_factory, pipeline_factory=None, delivery='fake'):
        if delivery != 'fake':
            raise ValueError('usb_worker_requires_fake_delivery')
        mount.require_model_ready()  # No lease, provider factory, model or port before this gate.
        self.storage, self.uid, self.mount = storage, require_safe_patient_id(uid), mount
        self.clock, self.root, self.reader_factory = clock, state_root, reader_factory
        self.push_factory, self.email_factory = push_factory, email_factory
        self.pipeline_factory = pipeline_factory or self.default_pipeline
        self.worker_id, self.active, self.dispatchers = uuid.uuid4().hex, None, {}
        self.last_error = None

    def _authority(self, job):
        caretaker, link, guards = patient_link(self.storage, self.uid)
        if (job['caretakerUid'], job['linkId']) != (caretaker, link):
            raise ValueError('usb_session_link_changed')
        return caretaker, link, guards

    def _binding(self, run, link):
        path = f'patientMonitoringBindings/{self.uid}'
        observed = self.storage.get(path)
        if observed is None or observed.data != {'schemaVersion': 1, 'ownerUid': self.uid,
                'runId': run, 'linkId': link, 'active': True}:
            raise ValueError('usb_session_binding_changed')
        return path, observed

    def _claim_delivery_fields(self):
        return {}

    def _email_dispatch_options(self, job):
        return {'email_factory': self.email_factory}

    def _claim(self, observed):
        data = valid_job(self.uid, observed)
        _, link, guards = self._authority(data)
        self.mount.require_model_ready()
        path, run = preparation_path(self.uid), data['runId']
        binding_path = f'patientMonitoringBindings/{self.uid}'
        binding = self.storage.get(binding_path)
        if (None if binding is None else binding.data) != data['bindingSnapshot']:
            raise ValueError('usb_session_binding_changed')
        claimed = {**data, 'status': 'preparing', 'eventSource': self.source, 'delivery': 'fake',
                   'workerId': self.worker_id, 'workerCheckedAt': format_alert_created_at(self.clock.now()),
                   **self._claim_delivery_fields()}
        _GuardedStorage(self.storage, guards).commit([
            WriteOp(path, claimed, expected_version=observed.version),
            WriteOp(self.run_path(run), {'schemaVersion': 1, 'ownerUid': self.uid, 'runId': run,
                'linkId': link, 'state': 'streaming', 'monitoring': {'status': 'waiting'}}, require_absent=True),
            WriteOp(binding_path, {'schemaVersion': 1, 'ownerUid': self.uid,
                'runId': run, 'linkId': link, 'active': True}, require_absent=binding is None,
                expected_version=None if binding is None else binding.version),
        ])
        engine, pipeline = self.pipeline_factory(self.uid)
        current = self.storage.get(path)
        if (current is None or current.data.get('runId') != run
                or current.data.get('workerId') != self.worker_id or current.data.get('status') != 'preparing'):
            pipeline.disconnect()
            return
        reader = self.reader_factory(run)
        self.active = {'run': run, 'reader': reader, 'engine': engine, 'pipeline': pipeline,
                       'candidate': None, 'confirmation': None}
        reader.open()

    def _activity_writes(self, link, *, dismissal=None):
        return []

    def _activity_saved(self):
        pass

    def _heartbeat(self, observed, *, ready=False):
        data = valid_job(self.uid, observed)
        _, link, guards = self._authority(data)
        binding_path, binding = self._binding(data['runId'], link)
        if data['workerId'] != self.worker_id:
            raise ValueError('usb_worker_ownership_changed')
        stamp = format_alert_created_at(self.clock.now())
        _GuardedStorage(self.storage, {**guards, binding_path: binding}).commit([WriteOp(
            preparation_path(self.uid), {**data, 'status': 'ready' if ready else data['status'],
                                        'workerCheckedAt': stamp}, expected_version=observed.version), *self._activity_writes(link)])
        self._activity_saved()

    def _fail(self, observed):
        self.close()
        if observed is None:
            return
        current = self.storage.get(preparation_path(self.uid))
        data = observed.data
        if (current is None or current.version != observed.version or current.data.get('runId') != data.get('runId')
                or current.data.get('workerId') != data.get('workerId')
                or current.data.get('eventSource') != self.source
                or current.data.get('status') == 'stopped'):
            return
        pending = self.storage.get(self.run_path(data['runId']))
        ops = [WriteOp(preparation_path(self.uid), {**current.data, 'status': 'failed', 'workerCheckedAt': None},
                       expected_version=current.version)]
        if pending is not None and pending.data.get('state') == 'streaming':
            ops.append(WriteOp(self.run_path(data['runId']), {**pending.data, 'state': 'failed'}, expected_version=pending.version))
        try:
            self.storage.commit(ops)
        except PreconditionFailed:
            # A newer version owns the outcome (for example, a concurrent Stop).
            return

    def _publish(self, job, pending):
        data, run = job.data, job.data['runId']
        caretaker, link, guards = self._authority(data)
        binding_path, binding = self._binding(run, link)
        engine = self.active['candidate']
        confirmation = self.active['confirmation']
        if not confirmation or confirmation['decision'] not in ('CALL_FOR_HELP', 'NO_RESPONSE'):
            raise ValueError('usb_fall_confirmation_required')
        if (engine.patient_id != self.uid or len(engine.events) != 1
                or engine.events[0].event_id != 'PFE_0001' or engine.events[0].status != 'POSSIBLE_FALL'):
            raise ValueError('usb_model_event_required')
        if pending.data.get('state') != 'streaming' or pending.data['monitoring']['status'] != 'ready':
            raise ValueError('usb_monitoring_not_ready')
        # Durable no-retry boundary before processor/journal work.
        _GuardedStorage(self.storage, {**guards, preparation_path(self.uid): job, binding_path: binding}).commit([
            WriteOp(self.run_path(run), {**pending.data, 'state': 'publishing'}, expected_version=pending.version)])
        guarded = _GuardedStorage(self.storage, {
            preparation_path(self.uid): self.storage.get(preparation_path(self.uid)),
            self.run_path(run): self.storage.get(self.run_path(run)),
        })
        manifest = prepare_shared_run(guarded, uid=caretaker, patient_uid=self.uid, clock=self.clock,
            state_root=self.root, run_id=run, locked_monitoring=True, expected_link=link,
            expected_binding=binding.data, app_prepared=True, engine_for_patient=lambda owner: engine,
            confirmation=confirmation)
        if manifest['fallDocumentId'] != reserved_incident(run):
            raise ValueError('usb_reserved_incident_mismatch')
        reader = self.active['reader']
        workflow = stored_run_workflow(guarded, run, clock=self.clock.now)
        saved = guarded.get(workflow.path)
        event = engine.events[0]
        detection = ({'model': 'real_sisfall'} if event.peak_fall_probability is not None
                     else {'model': None, 'detectionMethod': 'bench_impact_rule'})
        guarded.commit([
            WriteOp(f'{self.evidence_collection}/{run}', {'schemaVersion': 1, 'eventSource': self.source,
                'ownerUid': self.uid, 'runId': run, 'linkId': link, 'fallDocumentId': manifest['fallDocumentId'],
                'runtimeEventId': event.event_id, **detection,
                'transport': getattr(reader, 'transport_kind', 'usb_serial'), 'session': reader.session,
                'samples': reader.input.parser.count, 'packetsSha256': reader.hash.hexdigest(),
                'quality': reader.quality, 'configuration': reader.configuration,
                'response': confirmation['decision'], 'delivery': 'fake'}, require_absent=True),
            WriteOp(workflow.path, {**saved.data, 'monitoring': pending.data['monitoring']}, expected_version=saved.version),
        ])
        workflow.trigger_monitoring_fall(confirmed_detection_at=confirmation['detectedAt'])
        guarded.check()
        latest = self.storage.get(self.run_path(run))
        fresh_job = self.storage.get(preparation_path(self.uid))
        _, _, fresh_guards = self._authority(fresh_job.data)
        binding_path, fresh_binding = self._binding(run, link)
        if fresh_job.data['runId'] != run or fresh_job.data['workerId'] != self.worker_id:
            raise ValueError('usb_session_changed')
        _GuardedStorage(self.storage, {**fresh_guards, preparation_path(self.uid): fresh_job,
                                     binding_path: fresh_binding}).commit([
            WriteOp(self.run_path(run), {**latest.data, 'state': 'released'}, expected_version=latest.version)])
        self.close()  # Completed event/history remains; never resume this acquisition.

    def _offer_confirmation(self, job):
        run = job.data['runId']
        path = self.run_path(run)
        detected = self.clock.now()
        prompt = {'id': uuid.uuid4().hex, 'detectedAt': format_alert_created_at(detected),
                  'deadlineAt': format_alert_created_at(detected + FALL_CONFIRMATION_WINDOW)}
        for _ in range(3):
            current_job = self.storage.get(preparation_path(self.uid))
            if current_job is None or current_job.data != job.data:
                raise ValueError('usb_session_changed')
            _, link, guards = self._authority(current_job.data)
            binding_path, binding = self._binding(run, link)
            pending = self.storage.get(path)
            monitoring = pending.data['monitoring']
            if (pending.data['state'] != 'streaming' or monitoring['status'] != 'ready'
                    or pending_monitoring_expired(monitoring, detected, self.source)
                    or pending.data.get('fallConfirmation') is not None):
                raise ValueError('usb_monitoring_not_ready')
            try:
                _GuardedStorage(self.storage, {**guards, binding_path: binding,
                                              preparation_path(self.uid): current_job}).commit([
                    WriteOp(path, {**pending.data, 'fallConfirmation': prompt}, expected_version=pending.version),
                    *self._activity_writes(link)])
                self._activity_saved()
                return
            except (PreconditionFailed, HospitalDemoRefused):
                continue
        raise ValueError('usb_fall_confirmation_conflict')

    def _update_confirmation(self, pending, job):
        if self.active['candidate'] is None or self.active['confirmation'] is not None:
            return
        prompt = pending.data['fallConfirmation']
        decision = prompt.get('decision')
        if decision == 'IM_OK':
            path = self.run_path(self.active['run'])
            _, link, guards = self._authority(job.data)
            binding_path, binding = self._binding(self.active['run'], link)
            guarded = _GuardedStorage(self.storage, {**guards, binding_path: binding,
                                                    preparation_path(self.uid): job})
            try:
                guarded.commit([WriteOp(path, {**pending.data, 'fallConfirmation': None},
                                             expected_version=pending.version),
                    *self._activity_writes(pending.data['linkId'], dismissal=parse_operational_utc(
                        prompt['respondedAt'], field='respondedAt'))])
                self._activity_saved()
            except PreconditionFailed:
                return
            # Keep the stream and warmed TFLite runners. Clear the dismissed
            # window/aggregation so the next fall is a separate candidate.
            pipeline = self.active['pipeline']
            previous = pipeline.prepared.bridge
            engine = EFRPSPatientDecisionEngine(self.uid)
            pipeline.disconnect()
            pipeline.prepared.bridge = ModelOutputBridge(engine, contract=previous.contract, mode=previous.mode)
            self.active.update(engine=engine, candidate=None)
        else:
            deadline = parse_operational_utc(prompt['deadlineAt'], field='deadlineAt')
            if decision is None and self.clock.now() >= deadline:
                try:
                    self.storage.commit([WriteOp(self.run_path(self.active['run']),
                        {**pending.data, 'fallConfirmation': {**prompt, 'decision': 'NO_RESPONSE'}},
                        expected_version=pending.version)])
                except PreconditionFailed:
                    return  # An in-flight patient response or health update won this version.
                decision = 'NO_RESPONSE'
            if decision in ('CALL_FOR_HELP', 'NO_RESPONSE'):
                self.active['confirmation'] = {
                    'decision': decision,
                    'detectedAt': parse_operational_utc(prompt['detectedAt'], field='detectedAt'),
                    'respondedAt': parse_operational_utc(prompt['respondedAt'], field='respondedAt')
                    if decision == 'CALL_FOR_HELP' else None,
                }

    def _process_frame(self, frame, *, armed):
        if armed:
            self.active['pipeline'].process(*frame)

    def _pump(self, observed, pending):
        reader = self.active['reader']
        monitoring = pending.data['monitoring']
        self._update_confirmation(pending, observed)
        if self.active['candidate'] is None and pending_monitoring_expired(monitoring, self.clock.now(), self.source):
            raise ValueError('usb_monitoring_expired')
        if self.active['confirmation'] is not None and reader.input.parser.last_us - reader.input.parser.first_us >= 2000000:
            reader.request_stop()
        for _ in range(self.pump_frames):
            frame = reader.poll()
            if reader.completed:
                if self.active['candidate'] is None:
                    raise ValueError('usb_stream_ended_without_event')
                break
            if frame is None:
                break
            if observed.data['status'] == 'preparing' and frame[1] is not None:
                self._heartbeat(observed, ready=True)  # First valid fresh packet, no invented event.
                return
            parser = reader.input.parser
            elapsed_us = parser.last_us - parser.first_us
            if monitoring['status'] != 'ready' and elapsed_us >= PREPARATION_WINDOW.total_seconds() * 1000000:
                raise ValueError('usb_preparation_expired')
            max_window = MAX_ACQUISITION_WINDOW
            if self.active['candidate'] is not None:
                max_window += FALL_CONFIRMATION_WINDOW
            if (not (self.continuous_monitoring and monitoring.get('continuous') is True)
                    and elapsed_us >= max_window.total_seconds() * 1000000):
                raise ValueError('usb_session_duration_exceeded')
            armed = monitoring['status'] == 'ready' and self.active['candidate'] is None
            self._process_frame(frame, armed=armed)
            if armed and self.active['engine'].events:
                self.active['candidate'] = EFRPSPatientDecisionEngine.from_state(self.active['engine'].export_state())
                self._offer_confirmation(observed)
                break
            if self.active['confirmation'] is not None and elapsed_us >= 2000000:
                reader.request_stop()
        current = self.storage.get(preparation_path(self.uid))
        self._authority(current.data)
        if current.data.get('runId') != self.active['run'] or current.data.get('workerId') != self.worker_id:
            raise ValueError('usb_session_changed')
        if current.data['status'] == 'stopped':
            self.close()
            return
        if reader.completed:
            self._publish(current, self.storage.get(self.run_path(current.data['runId'])))
        elif (self.clock.now() - parse_operational_utc(current.data['workerCheckedAt'], field='workerCheckedAt')).total_seconds() >= 1:
            self._heartbeat(current)

    def tick(self):
        observed = self.storage.get(preparation_path(self.uid))
        if observed is None:
            self.close()
            return
        try:
            data = valid_job(self.uid, observed)
            self._authority(data)
            if self.active is not None and self.active['run'] != data['runId']:
                self.close()
            if data['status'] == 'queued':
                self._claim(observed)
                observed = self.storage.get(preparation_path(self.uid))
                data = observed.data
            if data.get('eventSource') != self.source or data.get('delivery') != 'fake':
                self.close()
                return  # Never relabel a manual/recorded/live-delivery run.
            if data['status'] in ('failed', 'stopped'):
                self.close()
                return
            pending = self.storage.get(self.run_path(data['runId']))
            if pending is None:
                raise ValueError('usb_session_missing')
            if data.get('workerId') != self.worker_id:
                stamp = data.get('workerCheckedAt')
                lease_seconds = 30 if data['status'] == 'preparing' else 15
                if stamp and parse_operational_utc(stamp, field='workerCheckedAt') > self.clock.now() - timedelta(seconds=lease_seconds):
                    return
                if pending.data['state'] != 'released':
                    self._fail(observed)  # Uncertain acquisition is never automatically reopened.
                    return
                _, _, guards = self._authority(data)
                _GuardedStorage(self.storage, guards).commit([WriteOp(preparation_path(self.uid),
                    {**data, 'workerId': self.worker_id}, expected_version=observed.version)])
                observed = self.storage.get(preparation_path(self.uid))
            if pending.data['state'] == 'released':
                if data['runId'] in self.dispatchers and parse_operational_utc(
                        observed.data['workerCheckedAt'], field='workerCheckedAt') > self.clock.now() - timedelta(seconds=1):
                    return
                _, link, guards = self._authority(observed.data)
                binding_path, binding = self._binding(data['runId'], link)
                guarded = _GuardedStorage(self.storage, {**guards, binding_path: binding,
                    preparation_path(self.uid): observed})
                if data['runId'] not in self.dispatchers:
                    self.dispatchers[data['runId']] = AutomaticSharedDispatch(guarded, run_id=data['runId'],
                        clock=self.clock, state_root=self.root, delivery='fake',
                        push_factory=self.push_factory, **self._email_dispatch_options(observed.data))
                # Dispatchers must use fresh authority observations each tick.
                self.dispatchers[data['runId']].storage = guarded
                self.dispatchers[data['runId']].tick()
                self._heartbeat(self.storage.get(preparation_path(self.uid)))
            elif self.active is not None and observed.data['workerId'] == self.worker_id:
                self._pump(observed, pending)
        except Exception as exc:
            latest = self.storage.get(preparation_path(self.uid))
            if latest is not None and latest.data.get('status') == 'stopped':
                self.close()
                return
            self._record_failure(exc)
            if latest is not None and latest.data.get('workerId') == self.worker_id:
                self._fail(latest)
            else:
                self.close()

    def close(self):
        active, self.active = self.active, None
        if active is not None:
            try:
                active['reader'].close()
            except Exception:
                self.last_error = 'USB_close_failed'
            finally:
                try:
                    active['pipeline'].disconnect()
                except Exception:
                    self.last_error = 'USB_pipeline_close_failed'

    def shutdown(self):
        if self.active is not None:
            observed = self.storage.get(preparation_path(self.uid))
            if observed is not None and observed.data.get('workerId') == self.worker_id:
                self._fail(observed)
                return
        self.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fake-delivery', action='store_true', required=True)
    parser.add_argument('--patient-uid', required=True)
    parser.add_argument('--port', required=True)
    parser.add_argument('--calibration', type=Path, required=True)
    parser.add_argument('--mount', type=Path, default=Path(__file__).resolve().parents[2] / 'hardware/mounts/lower_back_belt_v1.json')
    args = parser.parse_args(argv)
    import os
    from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
    from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT, require_firestore_host
    bias, mount, configuration = preflight(args.calibration, args.mount)
    mount.require_model_ready()  # Current proposal exits here, before any service/device access.
    host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
    clock, fake = SystemUtcClock(), _FakeFcm()
    worker = USBPatientSessionWorker(EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host),
        uid=args.patient_uid, mount=mount, clock=clock, state_root=STATE_ROOT,
        reader_factory=lambda run: USBSerialReader(port=args.port, mount=mount, bias=bias.values,
            origin=lambda: clock.now().replace(tzinfo=None), configuration=configuration),
        push_factory=lambda: (fake, fake.post),
        email_factory=lambda: lambda address, incident: None)
    print('usb_patient_session_worker_ready delivery=fake storage=local_emulator source=usb_sensor', flush=True)
    stopping = Event()
    try:
        while True:
            worker.tick()
            stopping.wait(0.01)
    except KeyboardInterrupt:
        worker.shutdown()


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError) as exc:
        raise SystemExit('FAIL ' + str(exc)) from None
