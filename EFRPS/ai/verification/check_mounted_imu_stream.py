"""Offline proposed mounting preview or read-only setup preflight."""
import argparse
import csv
import hashlib
import json
from pathlib import Path

from ai.runtime.mounted_imu_stream import mount_from_data, preview_file
from ai.runtime.mpu6500_pose_turn import load_fixed_bias


def preflight(calibration, mount_path):
    bias = load_fixed_bias(calibration)
    mount_bytes = Path(mount_path).read_bytes()
    mount = mount_from_data(json.loads(mount_bytes.decode('utf-8-sig')))
    return bias, mount, {'calibration_report_sha256': bias.report_sha256,
                        'calibration_raw_sha256': bias.raw_sha256,
                        'mount_sha256': hashlib.sha256(mount_bytes).hexdigest(),
                        'mount_status': mount.status, 'model_ready': False}


def analyze(capture, calibration, mount_path, expected=None):
    capture = Path(capture)
    if capture.name.endswith('.partial.csv'):
        raise ValueError('partial_stream_not_eligible')
    bias, mount, identity = preflight(calibration, mount_path)
    if expected is not None and any(expected.get(k) != identity[k] for k in (
            'calibration_report_sha256', 'calibration_raw_sha256', 'mount_sha256')):
        raise ValueError('stream_configuration_changed')
    report_path = capture.with_suffix('.stream.json')
    partial = capture.with_suffix('.body-preview.partial.csv')
    output = capture.with_suffix('.body-preview.csv')
    if any(p.exists() for p in (report_path, partial, output)):
        raise ValueError('stream_analysis_output_exists')
    try:
        with capture.open(encoding='utf-8-sig', newline='') as source, partial.open('x', encoding='utf-8', newline='') as destination:
            report = preview_file(iter(source), csv.writer(destination), mount, bias.values)
    except (ValueError, csv.Error, OverflowError) as exc:
        report = {'status': 'refused', 'reason': str(exc), 'model_ready': False}
    report.update(identity)
    report['capture_file'] = str(capture.resolve())
    with report_path.open('x', encoding='utf-8') as handle:
        json.dump(report, handle, indent=2, allow_nan=False)
    if report['status'] == 'preview_completed':
        # A preview header deliberately cannot be mistaken for canonical body input.
        partial.rename(output)
    return report, report_path


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--calibration', type=Path, required=True)
    parser.add_argument('--mount', type=Path, required=True)
    parser.add_argument('--preflight', action='store_true')
    parser.add_argument('--capture', type=Path)
    parser.add_argument('--expected-identity', type=Path)
    args = parser.parse_args(argv)
    try:
        if args.preflight:
            print(json.dumps(preflight(args.calibration, args.mount)[2]))
            return 0
        if args.capture is None:
            raise ValueError('capture_required')
        expected = None if args.expected_identity is None else json.loads(args.expected_identity.read_text(encoding='utf-8-sig'))
        report, path = analyze(args.capture, args.calibration, args.mount, expected)
    except (OSError, ValueError, TypeError, csv.Error, OverflowError) as exc:
        parser.exit(2, f'FAIL {exc}\n')
    print('stream_status=' + report['status'] + ' mount=proposed_unverified model_ready=False')
    for key in ('samples', 'sample_rate_hz', 'timing_ok', 'abnormal_intervals', 'near_range_samples', 'mean_proposed_body_acc_g', 'reason'):
        if key in report:
            print(key + '=' + str(report[key]))
    print('report=' + str(path))
    return 0 if report['status'] == 'preview_completed' else 1


if __name__ == '__main__':
    raise SystemExit(main())
