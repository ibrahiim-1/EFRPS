"""Manual BLE bench preview. No model, session worker, emulator or provider calls."""
import argparse
import asyncio
import csv
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import time

from ai.runtime.ble_imu_reader import BLEFirmwareError, BLEPreviewReader, SERVICE
from ai.runtime.ble_pairing import PAIRING_ERRORS, add_pairing_arguments, select_pair_code
from ai.runtime.mounted_imu_stream import PREFIX, PREVIEW_HEADER
from ai.runtime.mpu6500_calibration import HEADER
from ai.verification.check_mounted_imu_stream import preflight
from ai.verification.combined_mount_capture import CombinedMountGuide, SECONDS, CUES

ROOT = Path(__file__).resolve().parents[2]


async def discover(address=None):
    try:
        from bleak import BleakScanner
    except ImportError:
        raise ValueError('bleak_missing_install_requirements_ble') from None
    found = await BleakScanner.discover(timeout=8, return_adv=True, service_uuids=[SERVICE])
    return [device for device, advertisement in found.values()
            if SERVICE in [s.lower() for s in advertisement.service_uuids]
            and (address is None or device.address.lower() == address.lower())]


def safe_failure(exc, stage):
    # Never include third-party exception text, access tokens, or payload data.
    reasons = {
        'ble_wrong_packet_size', 'ble_host_queue_full', 'ble_disconnected_no_automatic_reconnect',
        'ble_bad_status_length', 'ble_firmware_refused_or_stale_session', 'ble_wrong_firmware_metadata',
        'ble_start_not_ready', 'ble_clock_reset_duplicate_or_large_gap', 'ble_reader_not_active',
        'ble_unverified_stop_or_trailing_data', 'ble_stop_count_or_timeout', 'ble_idle_timeout_no_automatic_reconnect',
        'ble_unexpected_firmware_state', 'ble_firmware_refused',
        'stream_reset_gap_or_invalid_value', 'stream_clock_reset_or_duplicate', 'stream_values_exceed_declared_range',
        'stream_stop_session_or_count_mismatch', 'invalid_stream_sample', 'wrong_stream_columns',
    }
    reason = str(exc) if isinstance(exc, ValueError) and str(exc) in reasons else 'ble_transport_or_file_failed'
    if isinstance(exc, asyncio.CancelledError): reason = 'operator_cancelled'
    kind = type(exc).__name__
    result = {'status': 'refused', 'reason': reason, 'error_stage': stage,
            'error_type': kind if kind in ('ValueError', 'TimeoutError', 'OSError', 'PermissionError',
                                          'BleakError', 'BleakDeviceNotFoundError', 'BLEFirmwareError', 'CancelledError') else 'TransportError'}
    if isinstance(exc, BLEFirmwareError): result.update(exc.details)
    return result


async def capture(args, device, bias, mount, identity, code, *, clock=None):
    clock = clock or time.monotonic
    guide = CombinedMountGuide(mount) if getattr(args, 'combined_mount_check', False) else None
    reader = BLEPreviewReader(device=device, pair_code=code, mount=mount, bias=bias.values)
    args.output_directory.mkdir(parents=True, exist_ok=True)
    name = 'mpu6500-ble-' + datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S') + '-' + reader.session[:8]
    raw = args.output_directory / (name + '.chip.partial.csv')
    body = args.output_directory / (name + '.body-preview.partial.csv')
    report_path = args.output_directory / (name + '.ble.json')
    report = {**identity, 'status': 'refused', 'transport': 'ble_gatt_preview', 'session': reader.session,
              'timing_source': 'device_u32_acquisition_unwrapped_not_notification_arrival',
              'bias_refit_on_movement': False, 'no_automatic_reconnect': True, 'model_ready': False}
    with report_path.open('x', encoding='utf-8') as result:
        try:
            with raw.open('x', encoding='utf-8', newline='') as chip, body.open('x', encoding='utf-8', newline='') as preview:
                await reader.open()
                chip.write(PREFIX.replace('_STREAM_V1 ', '_BLE_V1 ') + reader.session + '\n' + ','.join(HEADER) + '\n')
                writer = csv.writer(preview); writer.writerow(PREVIEW_HEADER)
                print(f'ble_stream_started session={reader.session} duration_seconds={args.seconds}', flush=True)
                print('PREVIEW only; support the assembly safely. Keep board power connected (USB or charger).', flush=True)
                started = clock()
                while reader.state != 'completed':
                    if clock() - started >= args.seconds: await reader.request_stop()
                    sample = await reader.poll()
                    if sample is not None:
                        chip.write(reader.last_line + '\n')
                        writer.writerow((sample.seq, sample.t_us, *sample.values))
                        if guide is not None: guide.observe(sample, clock())
                chip.write(reader.last_line + '\n')
                report.update(reader.quality)
                if guide is not None:
                    report['combined_mount_check'] = guide.finish(reader.quality)
        except (Exception, asyncio.CancelledError) as exc:
            report.update(safe_failure(exc, reader.stage), samples=reader.preview.count)
        finally:
            await reader.close()
            if guide is not None and 'combined_mount_check' not in report:
                report['combined_mount_check'] = {'status': 'refused', 'reason': 'capture_incomplete',
                                                  'model_ready': False, 'bias_refit_on_movement': False,
                                                  'prompts': guide.prompts}
            if report['status'] == 'preview_completed':
                final_raw = raw.with_name(raw.name.replace('.partial.csv', '.csv'))
                final_body = body.with_name(body.name.replace('.partial.csv', '.csv'))
                if final_raw.exists() or final_body.exists(): raise ValueError('ble_output_already_exists')
                raw.rename(final_raw); body.rename(final_body)
                raw, body = final_raw, final_body
            report.update(raw_capture=str(raw.resolve()), preview_capture=str(body.resolve()))
            json.dump(report, result, indent=2, allow_nan=False)
    for key in ('status', 'samples', 'sample_rate_hz', 'timing_ok', 'abnormal_intervals', 'near_range_samples',
                'model_ready', 'reason', 'error_stage', 'error_type', 'firmware_state', 'firmware_code',
                'firmware_samples', 'raw_capture'):
        if key in report: print(key + '=' + str(report[key]))
    print('report=' + str(report_path))
    if guide is not None:
        check = report['combined_mount_check']
        print('combined_mount_check=' + check['status'] + ' model_ready=False bias_refit_on_movement=False')
        for turn in check.get('turns', []):
            print(turn['turn'] + ' passed=' + str(turn['passed']) +
                  ' integrated_gyro_rad=' + str(turn.get('integrated_gyro_rad')))
    return 0 if report['status'] == 'preview_completed' and (
        guide is None or report['combined_mount_check']['status'] == 'passed') else 1


async def run(args):
    if args.scan:
        devices = await discover()
        print('ble_matching_devices=' + str(len(devices)))
        for device in devices: print('EFRPS-IMU address=' + device.address)
        return 0 if devices else 1
    if args.calibration is None: raise ValueError('calibration_required')
    bias, mount, identity = preflight(args.calibration, args.mount)
    if args.combined_mount_check:
        CombinedMountGuide(mount)  # Check supported physical guide BEFORE radio/prompt.
        args.seconds = SECONDS
    if args.check_setup:
        print('ble_setup=passed no_radio_access no_output_created model_ready=False')
        return 0
    if not args.address or not re.fullmatch(r'(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}', args.address):
        raise ValueError('explicit_windows_ble_address_required_use_scan')
    devices = await discover(args.address)
    if len(devices) != 1: raise ValueError('ble_selected_board_not_found_turn_bluetooth_on')
    if args.combined_mount_check:
        print('One 50-second capture. Begin UPRIGHT: USB UP, component face TOWARD YOU.')
        print('Read these instructions BEFORE entering the private pairing code:')
        for at, message in CUES: print(f'[{at:02d}s] {message}')
    code = select_pair_code(args)
    return await capture(args, devices[0], bias, mount, identity, code)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    add_pairing_arguments(parser)
    parser.add_argument('--scan', action='store_true', help='Explicit 8-second EFRPS service-filtered scan')
    parser.add_argument('--address', help='Exact Windows BLE address printed by --scan')
    parser.add_argument('--calibration', type=Path)
    parser.add_argument('--mount', type=Path, default=ROOT / 'hardware/mounts/lower_back_belt_v1.json')
    parser.add_argument('--seconds', type=int, default=20, choices=range(5, 3601), metavar='5..3600')
    parser.add_argument('--output-directory', type=Path, default=Path(os.environ.get('LOCALAPPDATA', Path.home())) / 'EFRPS/imu-captures')
    parser.add_argument('--check-setup', action='store_true')
    parser.add_argument('--combined-mount-check', action='store_true',
                        help='One guided 50-second body-axis/turn preview; mount gate stays closed')
    args = parser.parse_args(argv)
    try:
        return asyncio.run(run(args))
    except KeyboardInterrupt:
        print('FAIL operator_cancelled no_automatic_reconnect'); return 1
    except Exception as exc:
        setup_reasons = {'bleak_missing_install_requirements_ble', 'calibration_required',
                         'explicit_windows_ble_address_required_use_scan', 'ble_selected_board_not_found_turn_bluetooth_on',
                         *PAIRING_ERRORS}
        print('FAIL ' + (str(exc) if isinstance(exc, ValueError) and str(exc) in setup_reasons else 'ble_setup_failed_check_bluetooth_calibration_and_permissions'))
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
