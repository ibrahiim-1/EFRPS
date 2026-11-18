"""ONE offline fake-wire/real-model/Patient-worker-to-Hospital rehearsal."""
from datetime import timedelta
import json
import socket
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from ai.runtime import EFRPSPatientDecisionEngine
from ai.runtime.mounted_imu_stream import PREFIX, load_mount
from ai.runtime.mpu6500_calibration import HEADER
from ai.runtime.sensor_recordings import CATALOG_FALL_TRAIN, load_catalogued_sisfall_sample
from ai.runtime.usb_serial_reader import USBSerialReader
from ai.runtime.records.authenticated_hospital_access import AuthenticatedHospitalAccess
from ai.runtime.records.caretaker_emergency_alert_push import upsert_android_device_registration
from ai.runtime.records.caretaker_hospital_response import read_caretaker_hospital_response
from ai.runtime.records.hospital_demo_directory import HospitalDemoDirectory
from ai.runtime.records.usb_monitoring_session import usb_path, reserved_incident
from ai.verification import verify_patient_session_preparation as fixture
from ai.verification.verify_usb_model_shared_rehearsal import _RecordedFixtureMount, BIAS, PROFILE
from ai.verification.usb_patient_session_worker import USBPatientSessionWorker, model_pipeline

P, C = fixture.P, fixture.C


class FakeWire:
    """Byte-fragmented fake board. Real reader code owns START/PING/STOP."""
    def __init__(self, source, mount, clock):
        self.source, self.mount, self.clock = source, mount, clock
        self.buffer, self.commands = bytearray(), []
        self.streaming = self.closed = self.unplugged = False
        self.seconds, self.seq, self.reads = 0.0, 0, 0

    def advance(self, seconds):
        self.seconds += seconds
        self.clock.advance(timedelta(seconds=seconds))

    def write(self, payload):
        if self.unplugged:
            raise OSError('Synthetic unplug')
        text = payload.decode().strip()
        self.commands.append(text)
        command, session = text.split(' ')
        if command == 'START':
            self.session, self.seq, self.streaming = session, 0, True
            self.buffer.extend((PREFIX + session + '\n' + ','.join(HEADER) + '\n').encode())
        elif command == 'STOP':
            self.streaming = False
            self.buffer.extend(f'#STOPPED session={session} samples={self.seq}\n'.encode())
        elif command != 'PING' or session != self.session:
            raise AssertionError('Wrong host command')
        return len(payload)

    @property
    def in_waiting(self):
        if not self.buffer and self.streaming:
            for _ in range(8):
                if self.seq > len(self.source.samples):
                    break
                # One stationary priming packet; recording starts only after ready.
                body = (0, -1, 0, 0, 0, 0) if self.seq == 0 else self.source.samples[self.seq - 1]
                chip = [0.0] * 6
                for i, (axis, sign) in enumerate(self.mount.axes):
                    chip[axis] = sign * body[i]
                    chip[axis + 3] = sign * body[i + 3] + BIAS[axis]
                self.buffer.extend((f'{self.seq},{1000000 + self.seq * 5000},' +
                    ','.join(f'{v:.6f}' for v in chip) + '\n').encode())
                self.seq += 1
                self.advance(0.005)
        return len(self.buffer)

    def read(self, size):
        if self.unplugged:
            raise OSError('Synthetic unplug')
        self.reads += 1
        # Force real partial-line buffering through metadata and initial samples.
        size = min(size, 13 if self.reads < 50 else 4096)
        result = bytes(self.buffer[:size]); del self.buffer[:size]
        if not result:
            self.advance(0.02)
        return result

    def reset_input_buffer(self):
        self.buffer.clear()

    def close(self):
        self.closed = True


class USBWorkerRehearsal(unittest.TestCase):
    worker_class = USBPatientSessionWorker
    source_kind = 'usb_sensor'
    run_path = staticmethod(usb_path)
    evidence_collection = 'patientUSBInputEvidence'
    transport_kind = 'simulated_usb_recorded_sisfall'
    configuration_source = 'synthetic_fixed_bias_recorded_packet_fixture'
    wire_label = 'fake_chunked_recorded_sisfall'

    def configure_fixture(self, base):
        pass

    def make_mount(self, original):
        return _RecordedFixtureMount(original)

    def make_reader(self, source, mount, clock):
        wire = FakeWire(source, mount, clock)
        reader = USBSerialReader(port='COM13', mount=mount, bias=BIAS,
            origin=lambda: clock.now().replace(tzinfo=None), serial_factory=lambda **kwargs: wire,
            monotonic=lambda: wire.seconds, sleep=wire.advance,
            configuration={'source': self.configuration_source})
        reader.transport_kind = self.transport_kind
        return reader, wire

    def test_one_integrated_worker_rehearsal(self):
        # Import/warm the genuine frozen TFLite model once, with network denied.
        with (patch.object(socket.socket, 'connect', side_effect=AssertionError('Offline rehearsal')),
              patch.object(socket.socket, 'connect_ex', side_effect=AssertionError('Offline rehearsal'))):
            real_engine, real_pipeline = model_pipeline(P)
        base = fixture.SessionPreparationTests()
        base.setUp(); self.addCleanup(base.doCleanups)
        self.configure_fixture(base)
        storage, clock = base.storage, base.clock
        original = load_mount(PROFILE)
        mount = self.make_mount(original)
        source = load_catalogued_sisfall_sample(CATALOG_FALL_TRAIN)
        wires, messages = [], []
        def reader_factory(run):
            reader, wire = self.make_reader(source, mount, clock); wires.append(wire)
            return reader
        def worker(**overrides):
            options = dict(storage=storage, uid=P, mount=mount, clock=clock, state_root=base.f.root,
                reader_factory=reader_factory, push_factory=lambda: (base.fcm, base.fcm.post),
                email_factory=lambda: lambda address, incident: messages.append((address, incident)))
            return self.worker_class(**{**options, **overrides})

        denied_factory = Mock(side_effect=AssertionError('No hardware/model/provider before gate'))
        before = storage.snapshot()
        with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'):
            worker(mount=original, reader_factory=denied_factory, pipeline_factory=denied_factory)
        with self.assertRaisesRegex(ValueError, 'requires_fake'):
            worker(delivery='live', reader_factory=denied_factory)
        denied_factory.assert_not_called(); self.assertEqual(storage.snapshot(), before)

        # Disconnect scenario: no model event is made just to prepare a session.
        run0 = base.call()[1]['result']['runId']
        dummy = SimpleNamespace(process=Mock(side_effect=AssertionError('Not armed')), disconnect=Mock())
        first = worker(pipeline_factory=lambda uid: (EFRPSPatientDecisionEngine(uid), dummy))
        self.addCleanup(first.close)
        for _ in range(60):
            first.tick()
            if base.job()['status'] in ('ready', 'failed'): break
        self.assertEqual(base.job()['status'], 'ready', first.last_error)
        self.assertEqual(base.call()[1]['result']['runId'], run0)
        session0 = base.call('session')[1]['result']
        self.assertEqual(session0['eventSource'], self.source_kind)
        self.assertEqual(session0['incident']['emergencyReason'], 'AWAITING_SENSOR_EVENT')
        self.assertEqual(session0['incident']['incidentId'], reserved_incident(run0))
        self.assertEqual(storage.list_documents(f'patients/{P}/fallEvents'), [])
        self.assertEqual(storage.list_documents('hospitalDemoRuns'), [])
        competing_factory = Mock(side_effect=AssertionError('Do not steal live USB lease'))
        competitor = worker(reader_factory=competing_factory, pipeline_factory=competing_factory)
        competitor.tick(); competing_factory.assert_not_called()
        stale = storage.get(f'patientSessionPreparations/{P}')
        base.f.put(f'patientSessionPreparations/{P}', dict(stale.data))
        before = storage.snapshot()
        competitor._fail(stale)  # A fresh heartbeat/version must defeat stale lease cleanup.
        self.assertEqual(storage.snapshot(), before)
        wires[-1].unplugged = True
        for _ in range(5):
            first.tick()
            if base.job()['status'] == 'failed': break
        self.assertEqual(base.job()['status'], 'failed')
        self.assertTrue(wires[0].closed)
        self.assertEqual(base.call('session')[0], 409)
        self.assertEqual(storage.list_documents(f'patients/{P}/fallEvents'), [])
        self.assertEqual(messages, [])
        self.assertEqual(base.fcm.payloads, [])
        dummy.process.assert_not_called()

        # Explicit renewal creates a distinct run; no automatic acquisition resume.
        self.assertEqual(base.call('preparation_status')[1]['result']['runId'], run0)
        self.assertEqual(base.job()['status'], 'failed')
        renewed = base.call()  # The existing explicit Prepare button can recover USB failure.
        self.assertEqual(renewed[0], 200, renewed)
        stopped_run = renewed[1]['result']['runId']
        self.assertNotEqual(stopped_run, run0)
        self.assertEqual(storage.get(self.run_path(run0)).data['state'], 'cancelled')
        controlled = worker(pipeline_factory=lambda uid: (EFRPSPatientDecisionEngine(uid), dummy))
        for _ in range(60):
            controlled.tick()
            if base.job()['status'] in ('ready', 'failed'): break
        self.assertEqual(base.job()['status'], 'ready', controlled.last_error)
        controlled.shutdown()  # Graceful Ctrl+C revokes readiness immediately.
        self.assertEqual(base.job()['status'], 'failed')
        self.assertTrue(wires[-1].closed)
        self.assertEqual(storage.list_documents(f'patients/{P}/fallEvents'), [])
        renewed = base.call('prepare_next_session', runId=stopped_run)
        self.assertEqual(renewed[0], 200, renewed)
        run = renewed[1]['result']['runId']
        factory = Mock(return_value=(real_engine, real_pipeline))
        live = worker(pipeline_factory=factory)
        self.addCleanup(live.close)
        upsert_android_device_registration(storage, project_id='efrps-development-35b58', owner_uid=C,
            installation_id='usb-test-install', registration_token='synthetic-usb-test-token',
            android_app_id='com.example.efrps_mobile', now=clock.now())
        base.f.put(f'users/{P}/familyEmailContacts/primary',
                   {'patientId': P, 'email': 'family@example.invalid', 'enabled': True})
        directory = HospitalDemoDirectory(storage)
        for hospital, latitude in (('hreg-usb-near', 33.71), ('hreg-usb-far', 33.74)):
            directory.submit(hospital, {'name': hospital, 'email': 'hospital@example.invalid',
                'contact': '00000000000', 'address': 'Synthetic hospital', 'latitude': latitude, 'longitude': 73.05})
            directory.update(hospital, 'review', 'approved')
        for _ in range(60):
            live.tick()
            if base.job()['status'] in ('ready', 'failed'): break
        real_wire = wires[-1]
        self.assertEqual(base.job()['status'], 'ready', live.last_error)
        self.assertEqual(base.call('session')[1]['result']['runId'], run)
        self.assertEqual(storage.list_documents(f'patients/{P}/fallEvents'), [])
        def concurrent_heartbeat(_ops):
            storage.fail_before_commit = None
            live._heartbeat(storage.get(f'patientSessionPreparations/{P}'))
        storage.fail_before_commit = concurrent_heartbeat
        self.assertEqual(base.call('monitoring_ready', runId=run, location=fixture.fixture.FIX)[0], 200)
        from ai.verification import usb_patient_session_worker as worker_module
        original_prepare = worker_module.prepare_shared_run
        publication_checks = []
        def during_publication(*args, **kwargs):
            # Native service must keep polling across both halves of publication,
            # never interpret a transient 409/403 as permanently revoked access.
            for phase in ('before_case', 'after_case'):
                if phase == 'after_case': result = original_prepare(*args, **kwargs)
                reply = base.call('view', runId=run)
                self.assertEqual(reply, (503, {'error': 'sensor_publication_pending'}))
                self.assertEqual(base.call('view', runId='f'*32)[0], 409)
                self.assertEqual(base.call('view', uid=C, runId=run)[0], 403)
                publication_checks.append(phase)
            return result
        with patch.object(worker_module, 'prepare_shared_run', side_effect=during_publication):
            for _ in range(1000):
                live.tick()
                if storage.get(self.run_path(run)).data['state'] == 'released' or base.job()['status'] == 'failed': break
        self.assertEqual(publication_checks, ['before_case', 'after_case'])
        self.assertEqual(base.job()['status'], 'ready', live.last_error)
        self.assertEqual(storage.get(self.run_path(run)).data['state'], 'released', live.last_error)
        proof = storage.get(f'{self.evidence_collection}/{run}').data
        self.captured_proof, self.completed_wire = proof, real_wire
        incident = proof['fallDocumentId']
        self.assertEqual(incident, reserved_incident(run))
        self.assertEqual(proof['transport'], self.transport_kind)
        self.assertTrue(proof['quality']['timing_ok'])
        self.assertEqual(proof['runtimeEventId'], 'PFE_0001')
        self.assertEqual(proof['configuration']['source'], self.configuration_source)
        self.assertEqual(len(storage.list_documents(f'patients/{P}/fallEvents')), 1)
        self.assertTrue(real_wire.closed)
        self.assertTrue(any(command.startswith('PING ') for command in real_wire.commands))
        self.assertEqual(sum(command.startswith('STOP ') for command in real_wire.commands), 1)
        factory.assert_called_once_with(P)
        # Incident current location is fetched after the event; start fix is not reused.
        self.assertIsNone(storage.get(f'hospitalDemoRuns/{run}').data['assignedHospital'])
        self.assertEqual(base.call('monitoring_location', runId=run, location=fixture.fixture.FIX)[0], 200)
        live.tick(); live.tick()
        self.assertEqual([item['fallDocumentId'] for item in base.fcm.payloads], [incident])
        self.assertEqual(messages, [('family@example.invalid', incident)])

        for account, hospital in (('usb-near-user', 'hreg-usb-near'), ('usb-far-user', 'hreg-usb-far')):
            base.f.put(f'users/{account}', {'role': 'hospital', 'status': 'active'})
            base.f.put(f'hospitalAccountBindings/{account}', {'schemaVersion': 1, 'ownerUid': account,
                'hospitalId': hospital, 'active': True})
        access = AuthenticatedHospitalAccess(storage, base.f.verifier, None, clock=clock.now)
        self.assertEqual(access.handle('usb-far-user', {'action': 'view_case', 'runId': run})[0], 403)
        for action in ('acknowledge', 'prepare', 'ambulance_dispatched'):
            reply = access.handle('usb-near-user', {'action': action, 'runId': run})
            self.assertEqual(reply[0], 200, reply)
        saved = base.call('read_history', fallDocumentId=incident)[1]['result']
        self.assertEqual(base.call('session')[1]['result']['eventSource'], self.source_kind)
        caretaker, _ = read_caretaker_hospital_response(storage, patient_id=P, fall_document_id=incident)
        self.assertEqual(saved['fallDocumentId'], caretaker['incidentId'])
        self.assertEqual(caretaker['dispatchedAt'], storage.get(f'hospitalDemoRuns/{run}').data['dispatchedAt'])
        self.assertEqual(caretaker['routingStatus'], 'ambulance_dispatched')
        # After release a restarted worker may dispatch saved state, never reopen USB.
        clock.advance(timedelta(seconds=16))
        restarted = worker(reader_factory=competing_factory, pipeline_factory=competing_factory)
        restarted.tick(); restarted.tick()
        competing_factory.assert_not_called()
        self.assertEqual(len(base.fcm.payloads), 1); self.assertEqual(len(messages), 1)
        self.assertEqual(base.call('read_history', fallDocumentId=incident)[1]['result'], saved)
        approval = 'linkRequests/' + base.link.removeprefix('rel_')
        base.f.put(approval, {**storage.get(approval).data, 'status': 'rejected'})
        restarted.tick()
        self.assertEqual(base.call('session')[0], 403)
        self.assertEqual(base.call('read_history', fallDocumentId=incident)[1]['result'], saved)
        print(self.source_kind + '_worker_integrated=' + json.dumps({'incident_id': incident,
            'wire': self.wire_label, 'model': 'real_tflite', 'runtime_event': 'PFE_0001',
            'captured_samples': proof['samples'], 'storage': 'in_memory', 'auth': 'fake_verifier',
            'push': 'fake_once', 'email': 'fake_once', 'hospital': 'hreg-usb-near',
            'history_and_dispatch': 'matched', 'disconnect_and_renewal': 'passed',
            'mount_gate': 'preserved', 'physical_device': 'not_opened', 'phone_ui': 'not_tested'}))


if __name__ == '__main__':
    unittest.main()
