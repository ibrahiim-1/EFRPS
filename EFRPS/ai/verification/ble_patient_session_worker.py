"""Mount-gated BLE Patient worker with fake push and opt-in test family mail."""
import argparse
import json
import os
from pathlib import Path
import re
import sys
from threading import Event

from ai.runtime.records.wearable_activity import WearableActivity, activity_writes
from ai.runtime.stream_preprocessing import StreamingPatientPipeline
from ai.runtime.ble_bench_impact import BLEBenchImpact
from ai.runtime.ble_model_reader import BLEModelQualityError, BLEModelReader
from ai.runtime.ble_pairing import PAIRING_ERRORS, add_pairing_arguments, select_pair_code
from ai.runtime.records.fall_response import SystemUtcClock
from ai.runtime.records.family_email_alerts import FamilyEmailRefused, require_email_address
from ai.runtime.records.usb_monitoring_session import BLE_SOURCE, sensor_path
from ai.verification.check_mounted_imu_stream import preflight
from ai.verification.shared_emergency_demo import STATE_ROOT, _FakeFcm, _gmail_transport
from ai.verification.usb_patient_session_worker import USBPatientSessionWorker, PREPARATION_WINDOW, model_pipeline


class BLEActivityPipeline(StreamingPatientPipeline):
    def __init__(self, prepared):
        super().__init__(prepared)
        self.activity = WearableActivity()
        self.har = prepared._runner('har70plus')

    def disconnect(self):
        super().disconnect()
        self.activity.reset()

    def process(self, timestamp, sample):
        result = super().process(timestamp, sample)
        if result['stream_reset']:
            self.activity.reset()
        for window in result['windows']:
            if window.model == 'har70plus':
                self.activity.observe(window.timestamp, self.har.predict(window.tensor))
        return result


def ble_pipeline(uid):
    return model_pipeline(uid, stream_type=BLEActivityPipeline)


class BLEPatientSessionWorker(USBPatientSessionWorker):
    source = BLE_SOURCE
    continuous_monitoring = True
    default_pipeline = staticmethod(ble_pipeline)
    run_path = staticmethod(lambda run: sensor_path(BLE_SOURCE, run))
    evidence_collection = 'patientBLEInputEvidence'
    pump_frames = 1024  # Drain received bursts between synchronous authority/backend work.

    def __init__(self, *args, test_family_recipient=None, test_email_factory=None, **kwargs):
        super().__init__(*args, **kwargs)
        if (test_family_recipient is None) != (test_email_factory is None):
            raise ValueError('test_family_email_configuration_incomplete')
        if test_email_factory is not None:
            self.mount.require_test_family_email()
            test_family_recipient = require_email_address(test_family_recipient)
        self.test_family_recipient = test_family_recipient
        self.test_email_factory = test_email_factory

    def _claim_delivery_fields(self):
        if self.test_email_factory is None:
            return {}
        self.mount.require_test_family_email()
        return {'testFamilyEmailWorkerId': self.worker_id}

    def _email_dispatch_options(self, job):
        authorized_worker = job.get('testFamilyEmailWorkerId')
        if authorized_worker is None:
            return super()._email_dispatch_options(job)
        # A restarted worker may finish routing, but it cannot inherit this inbox authorization.
        authorized = authorized_worker == self.worker_id and self.test_email_factory is not None
        return {'test_email_live': True,
                'test_recipient': self.test_family_recipient if authorized else None,
                'email_factory': self._reviewed_test_email_factory if authorized else None}

    def _reviewed_test_email_factory(self):
        try:
            self.mount.require_test_family_email()
        except (OSError, ValueError):
            raise FamilyEmailRefused('bench_test_family_email_not_authorized') from None
        return self.test_email_factory()

    def _activity_writes(self, link, *, dismissal=None):
        activity = getattr((self.active or {}).get('pipeline'), 'activity', None)
        if activity is None or not (activity.pending or dismissal):
            return []
        self.mount.require_model_ready()
        return activity_writes(self.storage, self.uid, link, activity.pending, dismissal)

    def _activity_saved(self):
        activity = getattr((self.active or {}).get('pipeline'), 'activity', None)
        if activity:
            activity.pending.clear()

    def _process_frame(self, frame, *, armed):
        timestamp, values = frame
        active = self.active
        if values is None:
            parser = active['reader'].input.parser
            near_range = BLEModelQualityError('ble_model_sensor_near_range', parser)
            if self.test_email_factory is not None:
                raise near_range
            previous = active.get('near_range_axes')
            axes = parser.last_near_acceleration, parser.last_near_gyro
            if axes != previous:
                print('ble_worker_signal=' + json.dumps({
                    'reason': str(near_range), 'action': 'quarantined', **near_range.details,
                }, sort_keys=True), flush=True)
            if previous is None:
                active['pipeline'].disconnect()
            active['near_range_axes'] = axes
        else:
            active['near_range_axes'] = None
        if not armed:
            return
        impact = active.get('bench_impact')
        if impact is not None:
            impact_at = impact.observe(timestamp, values, near_acceleration=(
                values is None and parser.last_near_acceleration
            ))
            if impact_at is not None:
                self.mount.require_model_ready()
                active['engine'].create_possible_bench_impact_event(event_id='PFE_0001', started_at=impact_at)
                print('ble_worker_signal={"reason":"bench_impact_corroborated","action":"possible_fall_prompt"}',
                      flush=True)
                return
        elif self.test_email_factory is None and values is not None:
            active['bench_impact'] = BLEBenchImpact()
            active['bench_impact'].observe(timestamp, values)
        if values is not None:
            super()._process_frame(frame, armed=True)

    def _offer_confirmation(self, job):
        self.active.pop('bench_impact', None)
        super()._offer_confirmation(job)

    def _record_failure(self, exc):
        super()._record_failure(exc)
        from ai.verification.stream_mpu6500_ble import safe_failure
        reader = None if self.active is None else self.active['reader']
        transport = None if reader is None else reader.transport
        detail = safe_failure(exc, 'worker_backend' if transport is None else transport.stage)
        if str(exc) in {'ble_model_host_queue_full', 'ble_model_open_timeout',
                        'ble_model_receive_incomplete', 'ble_model_shutdown_timeout',
                        'ble_model_completion_quality_refused',
                        'usb_preparation_expired', 'usb_monitoring_expired', 'usb_session_duration_exceeded'}:
            detail['reason'] = str(exc)
        if isinstance(exc, BLEModelQualityError):
            detail.update(exc.details, reason=str(exc), error_stage='ble_model_sample_validation',
                          error_type='BLEModelQualityError')
        detail.update(samples=0 if transport is None else transport.preview.count,
                      host_queue_high_water=0 if reader is None else reader.queue_high_water)
        print('ble_worker_failed=' + json.dumps(detail, sort_keys=True), flush=True)

    def _publish(self, job, pending):
        self.mount.require_model_ready()  # Revoke if reviewed files changed during acquisition.
        if (self.active['candidate'].events[0].peak_fall_probability is None
                and (self.test_email_factory is not None or job.data.get('testFamilyEmailWorkerId') is not None
                     or not self.active['reader'].quality['near_range_samples'])):
            raise ValueError('ble_bench_impact_requires_fake_delivery_and_sensor_evidence')
        return super()._publish(job, pending)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    add_pairing_arguments(parser)
    delivery = parser.add_mutually_exclusive_group(required=True)
    delivery.add_argument('--fake-delivery', action='store_true')
    delivery.add_argument('--live-family-email', action='store_true',
                          help='Send one test email per fresh confirmed event to the authorized inbox; push stays fake')
    parser.add_argument('--patient-uid', required=True)
    parser.add_argument('--address', required=True, help='Explicit Windows BLE address from preview scan')
    parser.add_argument('--calibration', type=Path, required=True)
    parser.add_argument('--mount', type=Path, default=Path(__file__).resolve().parents[2] / 'hardware/mounts/lower_back_belt_v1.json')
    parser.add_argument('--check-setup', action='store_true')
    parser.add_argument('--mount-evidence', type=Path,
                        help='Reviewed combined BLE report; permits only bound local/fake bench input')
    args = parser.parse_args(argv)
    if args.mount_evidence is None:
        bias, mount, configuration = preflight(args.calibration, args.mount)
    else:
        from ai.verification.verified_ble_mount import verified_preflight
        bias, mount, configuration = verified_preflight(args.calibration, args.mount, args.mount_evidence, args.address)
    mount.require_model_ready()  # BEFORE prompt/scan/storage/model/providers.
    if args.live_family_email:
        mount.require_test_family_email()
    if not re.fullmatch(r'(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}', args.address):
        raise ValueError('explicit_windows_ble_address_required')
    if args.check_setup:
        scope = 'bench_ble_test_family_email' if args.live_family_email else 'bench_ble_fake_only'
        print(f'ble_worker_setup=passed scope={scope} no_device_or_backend_access'); return
    from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
    from ai.verification.authenticated_enrollment_local import EMULATOR_PROJECT, require_firestore_host
    from ai.verification.stream_mpu6500_ble import discover
    # Discovery runs INSIDE the reader's loop, not in an event loop that is then closed.
    async def selected_device():
        devices = await discover(args.address)
        if len(devices) != 1: raise ValueError('ble_selected_board_not_found')
        return devices[0]
    host = require_firestore_host(os.environ.get('FIRESTORE_EMULATOR_HOST', ''))
    clock, fake = SystemUtcClock(), _FakeFcm()
    # Prompt before claiming a job: human input must not consume a readiness lease.
    code = select_pair_code(args)
    recipient = None
    send_test_email = None
    if args.live_family_email:
        if not sys.stdin.isatty():
            raise FamilyEmailRefused('interactive_usage_required')
        recipient = require_email_address(input('Controlled test inbox matching the Patient family email: ').strip())
        send_test_email = _gmail_transport()
    def reader_factory(_run):
        return BLEModelReader(device=None, pair_code=code, mount=mount, bias=bias.values,
                              origin=lambda: clock.now().replace(tzinfo=None), configuration=configuration,
                              device_factory=selected_device, quarantine_near_range=args.fake_delivery)
    worker = BLEPatientSessionWorker(EmulatorFirestoreStorage(project_id=EMULATOR_PROJECT, emulator_host=host),
        uid=args.patient_uid, mount=mount, clock=clock, state_root=STATE_ROOT, reader_factory=reader_factory,
        push_factory=lambda: (fake, fake.post), email_factory=lambda: lambda _address, _incident: None,
        test_family_recipient=recipient, test_email_factory=(lambda: send_test_email) if send_test_email else None)
    print('ble_patient_session_worker_listening delivery=fake storage=local_emulator source=ble_sensor not_patient_ready', flush=True)
    print(f'preparation_window_seconds={int(PREPARATION_WINDOW.total_seconds())} '
          'armed_monitoring=continuous', flush=True)
    print('caretaker_push=fake family_email_delivery=' + ('live_test' if args.live_family_email else 'fake'), flush=True)
    stopping = Event()
    try:
        while True:
            worker.tick(); stopping.wait(0.01)
    except KeyboardInterrupt:
        worker.shutdown()


if __name__ == '__main__':
    try: main()
    except FamilyEmailRefused as exc:
        raise SystemExit('FAIL ' + str(exc)) from None
    except (ValueError, OSError) as exc:
        message = str(exc) if isinstance(exc, ValueError) and str(exc) in {
            'physical_mount_not_verified_preview_only', 'explicit_windows_ble_address_required',
            'bench_test_family_email_not_authorized',
            *PAIRING_ERRORS} else 'ble_worker_setup_refused'
        raise SystemExit('FAIL ' + message) from None
