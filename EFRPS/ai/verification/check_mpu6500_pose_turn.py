"""Read-only calibration preflight or offline chip-frame pose/turn analysis."""

import argparse
import csv
import hashlib
import json
from pathlib import Path

from ai.runtime.imu_capture_check import POSES
from ai.runtime.mpu6500_calibration import HEADER, read_raw
from ai.runtime.mpu6500_pose_turn import TURNS, check_pose_turn, load_fixed_bias


def analyze(path, calibration, *, pose=None, turn=None, expected_report_sha=None, expected_raw_sha=None):
    path = Path(path).resolve()
    if path.name.endswith('.partial.csv'):
        raise ValueError('partial_capture_not_eligible')
    bias = load_fixed_bias(calibration)
    if ((expected_report_sha is not None and expected_report_sha != bias.report_sha256)
            or (expected_raw_sha is not None and expected_raw_sha != bias.raw_sha256)):
        raise ValueError('calibration_changed_during_capture')
    if path == bias.raw_path:
        raise ValueError('fresh_pose_turn_capture_required')
    report_path = path.with_suffix('.pose-turn.json')
    corrected_path = path.with_suffix('.pose-turn-corrected.csv')
    if report_path.exists() or corrected_path.exists():
        raise ValueError('analysis_output_already_exists')
    raw_bytes = path.read_bytes()
    try:
        samples = read_raw(iter(raw_bytes.decode('utf-8-sig').splitlines()))
        report, corrected = check_pose_turn(samples, bias, pose=pose, turn=turn)
    except (ValueError, csv.Error, OverflowError) as exc:
        report, corrected = {'status': 'refused', 'frame': 'chip', 'reason': str(exc),
                             'pose': pose, 'turn': turn, 'bias_refit_on_movement': False}, []
    report.update(raw_file=str(path), raw_sha256=hashlib.sha256(raw_bytes).hexdigest(),
                  calibration_report_sha256=bias.report_sha256, calibration_raw_sha256=bias.raw_sha256)
    with report_path.open('x', encoding='utf-8') as handle:
        json.dump(report, handle, indent=2, allow_nan=False)
    if corrected:
        with corrected_path.open('x', encoding='utf-8', newline='') as handle:
            writer = csv.writer(handle)
            writer.writerow(HEADER)
            writer.writerows((s.seq, s.t_us, *s.values) for s in corrected)
    return report, report_path, corrected_path if corrected else None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--calibration', type=Path, required=True)
    parser.add_argument('--validate-calibration', action='store_true')
    parser.add_argument('--capture', type=Path)
    parser.add_argument('--expected-report-sha')
    parser.add_argument('--expected-raw-sha')
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument('--pose', choices=POSES)
    selection.add_argument('--turn', choices=TURNS)
    options = parser.parse_args(argv)
    try:
        if options.validate_calibration:
            if options.capture or options.pose or options.turn:
                raise ValueError('preflight_does_not_analyze_capture')
            bias = load_fixed_bias(options.calibration)
            print(json.dumps({'report_sha256': bias.report_sha256, 'raw_sha256': bias.raw_sha256,
                              'bias_rad_s': bias.values, 'frame': 'chip'}))
            return 0
        if options.capture is None or (options.pose is None and options.turn is None):
            raise ValueError('capture_and_pose_or_turn_required')
        report, report_path, corrected_path = analyze(options.capture, options.calibration,
            pose=options.pose, turn=options.turn, expected_report_sha=options.expected_report_sha,
            expected_raw_sha=options.expected_raw_sha)
    except (OSError, ValueError, csv.Error, OverflowError, TypeError) as exc:
        parser.exit(2, f'FAIL {exc}\n')
    print('pose_turn_check=' + report['status'] + ' frame=chip not_model_ready')
    print('selection=' + str(options.pose or options.turn) + ' bias_refit_on_movement=False')
    print('reason=' + report['reason'])
    print('timing_ok=' + str(report.get('timing', {}).get('timing_ok')))
    if 'pose_result' in report:
        print('mean_acc_g=' + str(report['pose_result']['mean_acc_g']))
    if 'integrated_gyro_rad' in report:
        print('integrated_gyro_rad=' + str([round(v, 4) for v in report['integrated_gyro_rad']]))
        print('initial_rest_ok=' + str(report['initial_rest_ok'])
              + ' final_rest_ok=' + str(report['final_rest_ok'])
              + ' turn_geometry_ok=' + str(report['turn_geometry_ok']))
    print('report=' + str(report_path))
    if corrected_path:
        print('corrected_capture=' + str(corrected_path))
    return 0 if report['status'] == 'passed' else 1


if __name__ == '__main__':
    raise SystemExit(main())
