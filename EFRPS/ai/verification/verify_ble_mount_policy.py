"""ONE synthetic policy -> fake BLE -> real-model/shared-flow integrated check."""
import csv
import hashlib
import io
import json
from pathlib import Path
from unittest.mock import Mock, patch
import unittest

from ai.runtime.ble_model_reader import BLEModelReader
from ai.runtime.mounted_imu_stream import PREFIX, PREVIEW_HEADER, StreamPreview, load_mount
from ai.runtime.mpu6500_calibration import META, HEADER
from ai.verification.calibrate_mpu6500_capture import analyze as calibrate_file
from ai.verification.check_mounted_imu_stream import preflight
from ai.verification.combined_mount_capture import CombinedMountGuide
from ai.verification import family_email_demo
from ai.verification.shared_emergency_demo import auto_attempts
from ai.verification.verified_ble_mount import POLICY, verified_preflight
from ai.verification.verify_combined_ble_mount import physical_values
from ai.verification import verified_ble_mount as policy_module
from ai.verification import verify_ble_patient_worker as parent


def fixture_policy(root):
    """All files synthetic/temp; never substitute actual hardware captures in tests."""
    stationary = root/'stationary.csv'
    with stationary.open('w', newline='') as handle:
        handle.write(META+'\n'+','.join(HEADER)+'\n')
        for i in range(2400):
            handle.write(f'{i},{i*5000},0,1,0,'+','.join(map(str,parent.shared.BIAS))+'\n')
    _, calibration, _ = calibrate_file(stationary)
    profile = root/'mount.json'
    profile.write_bytes(parent.shared.PROFILE.read_bytes())
    bias, mount, identity = preflight(calibration, profile)
    raw, preview, report_path = (root/'combined.chip.csv', root/'combined.body-preview.csv', root/'combined.ble.json')
    session = 'a'*32
    parser = StreamPreview(session, mount, bias.values)
    guide = CombinedMountGuide(mount, emit=lambda *_args, **_kwargs: None)
    with raw.open('w', newline='') as chip, preview.open('w', newline='') as body:
        chip.write(PREFIX.replace('_STREAM_V1 ', '_BLE_V1 ')+session+'\n'+','.join(HEADER)+'\n')
        writer = csv.writer(body); writer.writerow(PREVIEW_HEADER)
        for i in range(10001):
            acc, gyro = physical_values(i/200)
            values = acc+[v+b for v,b in zip(gyro,bias.values)]
            line = ','.join(map(str,(i,1000000+i*5000,*values)))
            chip.write(line+'\n')
            sample = parser.accept(line)
            writer.writerow((sample.seq,sample.t_us,*sample.values))
            guide.observe(sample,i/200)
        marker=f'#STOPPED session={session} samples=10001'
        chip.write(marker+'\n')
    quality = parser.finish(marker)
    report = {**identity,**quality,'transport':'ble_gatt_preview','session':session,
              'no_automatic_reconnect':True, 'raw_capture':str(raw.resolve()),
              'preview_capture':str(preview.resolve()),'combined_mount_check':guide.finish(quality)}
    report_path.write_text(json.dumps(report))
    policy = json.loads(POLICY.read_text())
    policy.update({k:identity[k] for k in ('calibration_report_sha256','calibration_raw_sha256','mount_sha256')})
    for name,path in (('report',report_path),('raw',raw),('preview',preview)):
        policy['evidence_'+name+'_sha256']=hashlib.sha256(path.read_bytes()).hexdigest()
    policy_path=root/'fixture-policy.json'
    policy_path.write_text(json.dumps(policy))
    return calibration,profile,report_path,policy_path


class BenchPolicyRehearsal(parent.BLEWorkerRehearsal):
    def configure_fixture(self, base):
        super().configure_fixture(base)
        from ai.verification.ble_saved_pairing_probe import verify_saved_pairing
        verify_saved_pairing(self, base.f.root)
        self.paths=fixture_policy(Path(base.f.root))
        def load(address='14:63:93:93:D2:5E'):
            return verified_preflight(*self.paths[:3],address,policy_path=self.paths[3])
        self.bias,self.verified,self.configuration=load()
        self.assertEqual(self.bias.values,parent.shared.BIAS)
        self.verified.require_test_family_email()
        denied=Mock(side_effect=AssertionError('No SDK/model/provider before valid evidence'))
        for path,_digest in self.verified.artifacts:
            original=path.read_bytes()
            try:
                path.write_bytes(original+b' ')
                with self.assertRaisesRegex(ValueError,'artifact_changed'):
                    BLEModelReader(device='fake',pair_code=parent.CODE,mount=self.verified,
                                   bias=self.bias.values,origin=None,client_factory=denied)
            finally: path.write_bytes(original)
        with self.assertRaisesRegex(ValueError,'policy_or_device_refused'):
            load('00:11:22:33:44:55')
        policy_path=self.paths[3]
        policy_bytes=policy_path.read_bytes()
        try:
            for key,value in (('scope','production'),('source','usb_sensor'),('delivery','live'),
                              ('allow_test_family_email','true'),
                              ('protocol','unchecked'),('evidence_raw_sha256','bad')):
                policy_path.write_text(json.dumps({**json.loads(policy_bytes),key:value}))
                with self.assertRaisesRegex(ValueError,'policy_or_device_refused'):load()
            policy_path.write_text(json.dumps({**json.loads(policy_bytes),'allow_test_family_email':False}))
            _, fake_only, _ = load()
            with self.assertRaisesRegex(ValueError,'bench_test_family_email_not_authorized'):
                fake_only.require_test_family_email()
        finally:policy_path.write_bytes(policy_bytes)
        with self.assertRaisesRegex(ValueError,'fixed_bias_changed'):
            BLEModelReader(device='fake',pair_code=parent.CODE,mount=self.verified,
                           bias=(0,0,0),origin=None,client_factory=denied)
        proposed=load_mount(self.paths[1])
        with self.assertRaisesRegex(ValueError,'physical_mount_not_verified'):
            proposed.require_model_ready()
        saved=self.paths[1].read_bytes()
        try:
            self.paths[1].write_text(json.dumps({**json.loads(saved),'status':'bench_verified'}))
            with self.assertRaises(ValueError): load()
        finally:self.paths[1].write_bytes(saved)
        report=self.paths[2]
        copy=report.with_name('unreviewed.ble.json')
        copy.write_bytes(report.read_bytes())
        with self.assertRaisesRegex(ValueError,'identity_refused'):
            verified_preflight(self.paths[0],self.paths[1],copy,'14:63:93:93:D2:5E',policy_path=self.paths[3])
        # CLI setup returns before any code prompt/storage/discovery/model factory.
        def authorized_preflight(calibration,mount,evidence,address):
            return verified_preflight(calibration,mount,evidence,address,policy_path=self.paths[3])
        output=io.StringIO()
        with patch.object(policy_module,'verified_preflight',side_effect=authorized_preflight), patch(
                'ai.verification.ble_patient_session_worker.select_pair_code',denied), patch(
                'sys.stdout',output):
            parent.main(['--fake-delivery','--patient-uid',parent.shared.P,'--address','14:63:93:93:D2:5E',
                         '--calibration',str(self.paths[0]),'--mount',str(self.paths[1]),
                         '--mount-evidence',str(self.paths[2]),'--check-setup','--use-saved-pair-code'])
        self.assertIn('scope=bench_ble_fake_only',output.getvalue())
        output = io.StringIO()
        with patch.object(policy_module,'verified_preflight',side_effect=authorized_preflight), patch(
                'ai.verification.ble_patient_session_worker.select_pair_code',denied), patch(
                'ai.verification.ble_patient_session_worker._gmail_transport',denied), patch('sys.stdout',output):
            parent.main(['--live-family-email','--patient-uid',parent.shared.P,'--address','14:63:93:93:D2:5E',
                         '--calibration',str(self.paths[0]),'--mount',str(self.paths[1]),
                         '--mount-evidence',str(self.paths[2]),'--check-setup','--use-saved-pair-code'])
        self.assertIn('scope=bench_ble_test_family_email',output.getvalue())
        # Changed evidence cannot pass the durable publication boundary either.
        worker=parent.BLEPatientSessionWorker.__new__(parent.BLEPatientSessionWorker)
        worker.mount=self.verified
        original=report.read_bytes()
        try:
            report.write_bytes(original+b' ')
            with patch.object(parent.shared.USBPatientSessionWorker,'_publish',denied):
                with self.assertRaisesRegex(ValueError,'artifact_changed'):worker._publish(None,None)
        finally:report.write_bytes(original)
        denied.assert_not_called()

    def make_mount(self, original):
        return self.verified

    def reader_pair_code(self):
        # Every fresh reader in the shared-flow/disconnect rehearsal uses saved DPAPI code.
        return self.saved_pairing_store.load('14:63:93:93:D2:5E')

    def make_reader(self, source, mount, clock):
        reader,wire=super().make_reader(source,mount,clock)
        reader.configuration.update(self.configuration)
        return reader,wire

    def incident_email_options(self, send):
        # Exercise the real SMTP message path against a mocked TLS client.
        def send_test_email(recipient, incident):
            family_email_demo._gmail_send('fixture@gmail.com', 'fixture-only', recipient, incident_id=incident)
            send(recipient, incident)
        return {'test_family_recipient': 'family@example.invalid', 'test_email_factory': lambda: send_test_email}

    def test_one_integrated_worker_rehearsal(self):
        from ai.verification.ble_background_probe import verify_background_watchdog
        from ai.verification.sensor_preparation_window_probe import verify_continuous_monitoring
        verify_continuous_monitoring(self)
        verify_background_watchdog(self)
        with patch.object(family_email_demo.smtplib, 'SMTP_SSL') as smtp:
            smtp.return_value.send_message.return_value = {}
            super().test_one_integrated_worker_rehearsal()
        smtp.assert_called_once()
        smtp.return_value.send_message.assert_called_once()
        message = smtp.return_value.send_message.call_args.args[0]
        self.assertEqual(message['To'], 'family@example.invalid')
        self.assertIn(self.captured_proof['fallDocumentId'], message.get_content())
        attempts = auto_attempts(self.completed_storage, self.captured_proof['runId'])
        self.assertEqual({channel: data['delivery'] for channel, data in attempts.items()},
                         {'push': 'fake', 'email': 'live'})
        config=self.captured_proof['configuration']
        self.assertTrue(config['bench_model_input_allowed'])
        self.assertEqual(config['allowed_delivery'],'fake')
        self.assertEqual(config['mount_status'],'bench_verified_ble_fake_only')
        self.assertEqual(config['mount_policy_sha256'],hashlib.sha256(self.paths[3].read_bytes()).hexdigest())
        print('bench_ble_policy_integrated=passed synthetic_evidence_and_gatt real_tflite '
              'test_family_email_mocked_smtp fake_push same_incident tamper_device_bias_scope_refused no_radio')


if __name__=='__main__':unittest.main()
