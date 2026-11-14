"""ONE offline integrated USB-format/real-model/fake-app-backend rehearsal.

Uses a documented SisFall recording in simulated chip packets, NOT a physical
fall. Optional real bench files are checked separately and remain mount-gated.
No serial, sockets, emulator mutation, Firebase login or provider delivery.
"""

import argparse
import csv
import hashlib
import io
import json
from dataclasses import replace
from pathlib import Path
import socket
import unittest
from unittest.mock import patch

import numpy as np

from ai.runtime.mounted_imu_stream import PREFIX, load_mount, preview_file
from ai.runtime.mpu6500_calibration import HEADER
from ai.runtime.sensor_recordings import CATALOG_FALL_TRAIN, load_catalogued_sisfall_sample
from ai.runtime.sensor_replay import run_recorded_inference
from ai.runtime.usb_model_input import USBModelInput
from ai.runtime.records.caretaker_hospital_response import read_caretaker_hospital_response
from ai.verification.check_mounted_imu_stream import preflight
from ai.verification.recorded_session_event import load_recorded_event
from ai.verification import verify_recorded_patient_session as recorded_fixture

PROFILE = Path(__file__).resolve().parents[2] / 'hardware/mounts/lower_back_belt_v1.json'
SESSION = 'a' * 32
BIAS = (0.009, 0.026, 0.017)  # Synthetic fixed bias, not a new physical calibration.
P = recorded_fixture.P


class _RecordedFixtureMount:
    """Test-only canonical recording inverse transform; never loaded from JSON."""
    mount_id = 'recorded_usb_fixture_only'
    status = 'recorded_simulation_not_physical_verification'

    def __init__(self, proposed):
        self.axes, self.preview = proposed.axes, proposed.preview

    def require_model_ready(self):
        # Only the internally generated canonical-recording packets use this
        # object. The real, unmodified Mount gate is tested separately below.
        pass


def app_scenario(recorded):
    # Local class: ordinary unittest discovery must also select only ONE test,
    # not accidentally collect this helper or the imported historical suite.
    class AppScenario(recorded_fixture.RecordedPatientSessionTests):
        def runTest(self):
            super().test_recorded_event_auto_releases_same_app_incident_to_fake_push_email_and_hospital()
            run = self.base.job()['runId']
            incident = self.storage.get(f'patientSessionReplayEvidence/{run}').data['fallDocumentId']
            patient = self.base.call('read_history', fallDocumentId=incident)[1]['result']
            caretaker, _ = read_caretaker_hospital_response(self.storage, patient_id=P, fall_document_id=incident)
            hospital = self.storage.get(f'hospitalDemoRuns/{run}').data
            self.assertEqual(caretaker['incidentId'], patient['fallDocumentId'])
            self.assertEqual(caretaker['routingStatus'], 'ambulance_dispatched')
            self.assertEqual(caretaker['dispatchedAt'], hospital['dispatchedAt'])
            self.assertEqual(self.recorded[1]['usbSimulation']['samples'], 3000)
    scenario = AppScenario('runTest')
    scenario.recorded = recorded
    return scenario


class USBSharedRehearsal(unittest.TestCase):
    capture = calibration = None

    def test_one_integrated_rehearsal(self):
        mount = load_mount(PROFILE)
        def adapter(use_mount=mount, **overrides):
            fields = dict(session=SESSION, metadata=PREFIX + SESSION, header=','.join(HEADER),
                          mount=use_mount, bias=BIAS, origin=source.first_timestamp)
            return USBModelInput(**{**fields, **overrides})

        physical = None
        if self.capture is not None:
            raw = self.capture.read_bytes()
            fixed, actual_mount, identity = preflight(self.calibration, PROFILE)
            physical = preview_file(iter(io.StringIO(raw.decode('utf-8-sig'))),
                                    csv.writer(io.StringIO()), actual_mount, fixed.values)
            self.assertEqual(physical['status'], 'preview_completed')
            saved = json.loads(self.capture.with_suffix('.stream.json').read_text())
            self.assertTrue(all(saved[k] == v for k, v in physical.items()))
            self.assertTrue(all(saved[k] == v for k, v in identity.items()))
            self.assertEqual(self.capture.read_bytes(), raw)
            physical = {'evidence': 'user_bench_file_offline_recheck', 'sha256': hashlib.sha256(raw).hexdigest(),
                        'samples': physical['samples'], 'timing_ok': physical['timing_ok'],
                        'model_used_this_capture': False}

        source = load_catalogued_sisfall_sample(CATALOG_FALL_TRAIN)
        with self.assertRaisesRegex(ValueError, 'physical_mount_not_verified'):
            adapter()  # No physical profile can become ready through a CLI switch.
        fixture = _RecordedFixtureMount(mount)
        for changed in ({'metadata': PREFIX + 'b' * 32}, {'header': 'wrong'}, {'origin': None}):
            with self.assertRaises(ValueError): adapter(fixture, **changed)
        usb = adapter(fixture)
        converted, timestamps, packet_hash = [], [], hashlib.sha256()
        for seq, (timestamp, body) in enumerate(zip(source.timestamps, source.samples)):
            chip = [0.0] * 6
            for body_axis, (chip_axis, sign) in enumerate(mount.axes):
                chip[chip_axis] = sign * body[body_axis]
                chip[chip_axis + 3] = sign * body[body_axis + 3] + BIAS[chip_axis]
            # These timestamps are explicitly SIMULATED from recording times.
            t_us = 1000000 + round((timestamp - source.first_timestamp).total_seconds() * 1e6)
            line = f'{seq},{t_us},' + ','.join(f'{v:.6f}' for v in chip)
            packet_hash.update((line + '\n').encode())
            when, values = usb.feed(line)
            timestamps.append(when); converted.append(values)
        quality = usb.finish(f'#STOPPED session={SESSION} samples={len(converted)}')
        self.assertTrue(quality['timing_ok'])
        self.assertEqual(tuple(timestamps), source.timestamps)
        np.testing.assert_allclose(converted, source.samples, atol=0.00000051, rtol=0)
        self.assertFalse(quality['model_ready'])  # No physical readiness claimed by this fixture.
        with self.assertRaisesRegex(ValueError, 'cannot_resume'):
            usb.feed('0,0,0,0,0,0,0,0')

        # Guard checks share this single rehearsal; no suite of small manual tests.
        for first, second in (
            ('0,1000000,0,1,0,0,0,0', '0,1005000,0,1,0,0,0,0'),  # sequence reset
            ('0,1000000,0,1,0,0,0,0', '1,1000000,0,1,0,0,0,0'),  # clock reset
            ('0,1000000,0,1,0,0,0,0', '1,1010000,0,1,0,0,0,0'),  # timing gap
            ('0,1000000,0,1,0,0,0,0', '1,1005000,3.95,1,0,0,0,0'),  # clipping margin
        ):
            refused = adapter(fixture); refused.feed(first)
            with self.assertRaises(ValueError): refused.feed(second)
            with self.assertRaisesRegex(ValueError, 'cannot_resume'): refused.feed('1,1005000,0,1,0,0,0,0')
        stopped = adapter(fixture); stopped.disconnect()
        with self.assertRaisesRegex(ValueError, 'cannot_resume'): stopped.feed('0,1000000,0,1,0,0,0,0')
        for stop_marker in (f'#STOPPED session={SESSION} samples=2',
                            '#STOPPED session=' + 'b' * 32 + ' samples=1',
                            f'#STOPPED session={SESSION} samples=1'):
            incomplete = adapter(fixture); incomplete.feed('0,1000000,0,1,0,0,0,0')
            with self.assertRaises(ValueError): incomplete.finish(stop_marker)
            with self.assertRaisesRegex(ValueError, 'cannot_resume'): incomplete.feed('1,1005000,0,1,0,0,0,0')

        derived = replace(source, samples=np.asarray(converted), timestamps=tuple(timestamps),
                          provenance={**source.provenance, 'usb_transport': 'recorded_simulation_only'})
        # Actual frozen TFLite weights, once. No fake probabilities or manufactured fall.
        with (patch.object(socket.socket, 'connect', side_effect=AssertionError('Offline rehearsal')),
              patch.object(socket.socket, 'connect_ex', side_effect=AssertionError('Offline rehearsal'))):
            inference = run_recorded_inference(derived, patient_id=P)
            self.assertEqual(inference.inferred_windows['sisfall'], 29)
            self.assertEqual(inference.inferred_windows['uci_har'], 0)
            self.assertEqual(len(inference.engine.events), 1)
            with patch('ai.verification.recorded_session_event.infer_recorded_fall', return_value=inference):
                engine, proof = load_recorded_event(P)
            proof['usbSimulation'] = {'samples': len(converted), 'packetsSha256': packet_hash.hexdigest(),
                'fixedBias': 'synthetic_fixture_only', 'source': source.sample_id,
                'physicalMountVerified': False, 'serialDeviceOpened': False}
            scenario = app_scenario((engine, proof))
            outcome = unittest.TestResult()
            scenario.run(outcome)  # Reuse the existing complete backend scenario, not its whole suite.
            self.assertTrue(outcome.wasSuccessful(), str(outcome.errors + outcome.failures))
            self.assertEqual(outcome.testsRun, 1)

        print('usb_integrated_rehearsal=' + json.dumps({
            'model_source': 'real_model_recorded_sisfall_over_simulated_usb_packets',
            'samples': len(converted), 'sisfall_windows': inference.inferred_windows['sisfall'],
            'packet_sha256': packet_hash.hexdigest(), 'storage': 'in_memory', 'auth': 'fake_verifier',
            'push': 'fake', 'email': 'fake', 'location': 'injected', 'phone_ui': 'not_tested',
            'physical_capture': physical, 'physical_model_gate': 'refused_as_expected',
            'live_uci': 'withheld', 'live_hardware_model': 'not_validated'}))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--capture', type=Path)
    parser.add_argument('--calibration', type=Path)
    args = parser.parse_args(argv)
    if (args.capture is None) != (args.calibration is None):
        parser.error('Use --capture and --calibration together, or neither.')
    USBSharedRehearsal.capture, USBSharedRehearsal.calibration = args.capture, args.calibration
    result = unittest.TextTestRunner().run(unittest.defaultTestLoader.loadTestsFromTestCase(USBSharedRehearsal))
    return 0 if result.wasSuccessful() else 1


if __name__ == '__main__':
    raise SystemExit(main())
