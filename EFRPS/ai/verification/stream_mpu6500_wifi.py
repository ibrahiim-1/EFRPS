"""Manual LAN preview capture. No model, emulator, Auth, FCM or email access."""
import argparse
import csv
from datetime import datetime, timezone
import getpass
import json
import os
from pathlib import Path
import time

from ai.runtime.mounted_imu_stream import PREVIEW_HEADER
from ai.runtime.mpu6500_calibration import HEADER
from ai.runtime.wifi_imu_reader import PORT, WiFiPreviewReader, WiFiTransportError, lan_address, safe_os_error
from ai.verification.check_mounted_imu_stream import preflight

ROOT = Path(__file__).resolve().parents[2]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--host', required=True, help='Board IPv4 printed by WIFI_READY; no hostname/discovery')
    parser.add_argument('--calibration', type=Path, required=True)
    parser.add_argument('--mount', type=Path, default=ROOT / 'hardware/mounts/lower_back_belt_v1.json')
    parser.add_argument('--seconds', type=int, default=20, choices=range(5, 3601), metavar='5..3600')
    parser.add_argument('--output-directory', type=Path,
                        default=Path(os.environ.get('LOCALAPPDATA', Path.home())) / 'EFRPS/imu-captures')
    parser.add_argument('--check-setup', action='store_true')
    args = parser.parse_args(argv)
    try:
        host = lan_address(args.host)
        bias, mount, identity = preflight(args.calibration, args.mount)
        if args.check_setup:
            print('wifi_setup=passed no_network_access no_output_created model_ready=False')
            return 0
        # Never accept a secret on the command line or put it in captures/reports.
        pair_code = getpass.getpass('Board pairing code (hidden; do not share): ').strip()
        reader = WiFiPreviewReader(host=host, pair_code=pair_code, mount=mount, bias=bias.values)
        pair_code = None
        args.output_directory.mkdir(parents=True, exist_ok=True)
        name = 'mpu6500-wifi-' + datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S') + '-' + reader.session[:8]
        raw = args.output_directory / (name + '.partial.csv')
        preview = args.output_directory / (name + '.body-preview.partial.csv')
        report_path = args.output_directory / (name + '.wifi.json')
        report = {**identity, 'transport': 'wifi_tcp_preview', 'session': reader.session,
                  'host': host, 'port': PORT, 'model_ready': False, 'status': 'refused',
                  'timing_source': 'device_acquisition_not_network_arrival',
                  'bias_refit_on_movement': False, 'no_automatic_reconnect': True}
        # Reserve the unique report before any capture or network connection.
        with report_path.open('x', encoding='utf-8') as report_file:
            operation = 'capture_file_open'
            try:
                with raw.open('x', encoding='utf-8', newline='') as raw_file, preview.open('x', encoding='utf-8', newline='') as body_file:
                    reader.open()
                    operation = 'capture_file_write'
                    raw_file.write(reader.metadata + '\n' + ','.join(HEADER) + '\n')
                    writer = csv.writer(body_file)
                    writer.writerow(PREVIEW_HEADER)
                    print(f'wifi_stream_started session={reader.session} duration_seconds={args.seconds}', flush=True)
                    print('PREVIEW only; keep breadboard on a nonconductive surface. Ctrl+C preserves partial files.', flush=True)
                    started = time.monotonic()
                    while reader.state != 'completed':
                        if time.monotonic() - started >= args.seconds:
                            reader.request_stop()
                        sample = reader.poll()
                        if sample is not None:
                            raw_file.write(reader.last_line + '\n')
                            writer.writerow((sample.seq, sample.t_us, *sample.values))
                    raw_file.write(reader.last_line + '\n')
                    report.update(reader.quality)
            except (OSError, ValueError, KeyboardInterrupt) as exc:
                report.update(status='refused', reason='operator_cancelled' if isinstance(exc, KeyboardInterrupt)
                              else str(exc) if isinstance(exc, ValueError) else 'wifi_capture_file_error',
                              samples=reader.preview.count)
                if isinstance(exc, WiFiTransportError):
                    report.update(exc.details)
                elif isinstance(exc, OSError):
                    report.update(safe_os_error(exc, operation, 'wifi_capture_file_error'))
                elif isinstance(exc, ValueError):
                    report['error_stage'] = reader.stage
            finally:
                reader.close()
                report['raw_capture'] = str(raw.resolve())
                report['preview_capture'] = str(preview.resolve())
                if report['status'] == 'preview_completed':
                    # A refused capture is never promoted or made model-ready.
                    raw_final = raw.with_name(raw.name.replace('.partial.csv', '.csv'))
                    body_final = preview.with_name(preview.name.replace('.partial.csv', '.csv'))
                    if raw_final.exists() or body_final.exists():
                        raise ValueError('wifi_capture_output_exists')
                    raw.rename(raw_final)
                    preview.rename(body_final)
                    report.update(raw_capture=str(raw_final.resolve()), preview_capture=str(body_final.resolve()))
                json.dump(report, report_file, indent=2, allow_nan=False)
        for key in ('status', 'samples', 'sample_rate_hz', 'timing_ok', 'abnormal_intervals',
                    'near_range_samples', 'model_ready', 'reason', 'error_stage', 'error_type',
                    'os_errno', 'winerror', 'raw_capture'):
            if key in report:
                print(key + '=' + str(report[key]))
        print('report=' + str(report_path))
        return 0 if report['status'] == 'preview_completed' else 1
    except (OSError, ValueError, TypeError) as exc:
        parser.exit(2, 'FAIL ' + (str(exc) if isinstance(exc, (ValueError, TypeError)) else 'setup_or_file_error') + '\n')


if __name__ == '__main__':
    raise SystemExit(main())
