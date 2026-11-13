"""Analyze one saved raw MPU-6500 USB capture; no board/network access."""

import argparse
import csv
import json
from pathlib import Path

from ai.runtime.mpu6500_calibration import HEADER, calibrate, read_raw


def analyze(path):
    path = Path(path)
    if path.name.endswith('.partial.csv'):
        raise ValueError('partial_capture_not_eligible')
    report_path = path.with_suffix('.calibration.json')
    corrected_path = path.with_suffix('.gyro-corrected.csv')
    if report_path.exists() or corrected_path.exists():
        raise ValueError('analysis_output_already_exists_use_new_capture')
    try:
        with path.open(encoding='utf-8-sig', newline='') as handle:
            samples = read_raw(iter(handle))
        report, corrected = calibrate(samples)
    except (ValueError, csv.Error, OverflowError) as exc:
        report, corrected = {'status': 'refused', 'frame': 'chip', 'reason': str(exc)}, []
    report['raw_file'] = str(path.resolve())
    # Never overwrite raw data or earlier analysis, including refused results.
    with report_path.open('x', encoding='utf-8') as handle:
        json.dump(report, handle, indent=2, allow_nan=False)
    if corrected:
        with corrected_path.open('x', encoding='utf-8', newline='') as handle:
            writer = csv.writer(handle)
            writer.writerow(HEADER)
            for sample in corrected:
                writer.writerow((sample.seq, sample.t_us, *sample.values))
    return report, report_path, corrected_path if corrected else None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('capture', type=Path)
    options = parser.parse_args(argv)
    try:
        report, report_path, corrected_path = analyze(options.capture)
    except (OSError, ValueError) as exc:
        parser.exit(2, f'FAIL {exc}\n')
    print('gyro_calibration=' + report['status'] + ' frame=chip not_model_ready')
    print('reason=' + report['reason'])
    timing = report.get('timing', {})
    print('sample_rate_hz=' + str(timing.get('sample_rate_hz')) + ' timing_ok=' + str(timing.get('timing_ok')))
    if 'bias_deg_s' in report:
        print('gyro_bias_deg_s=' + ','.join(f'{v:.4f}' for v in report['bias_deg_s']))
    print('report=' + str(report_path))
    if corrected_path:
        print('corrected_capture=' + str(corrected_path))
    return 0 if report['status'] == 'passed' else 1


if __name__ == '__main__':
    raise SystemExit(main())
