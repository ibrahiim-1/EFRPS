"""Check a saved IMU capture without running inference or sending alerts."""

import argparse
import csv
import json
from pathlib import Path

from ai.runtime.imu_capture_check import POSES, TURNS, check_capture, read_samples
from ai.runtime.runtime_contract import load_runtime_contract


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('capture', type=Path)
    physical = parser.add_mutually_exclusive_group()
    physical.add_argument('--pose', choices=POSES)
    physical.add_argument('--turn', choices=TURNS)
    options = parser.parse_args(argv)
    try:
        with options.capture.open(encoding='utf-8-sig', newline='') as handle:
            samples = read_samples(handle)
        result = check_capture(
            samples, contract=load_runtime_contract(), pose=options.pose, turn=options.turn,
        )
    except (OSError, ValueError, csv.Error, OverflowError) as exc:
        parser.exit(2, f'FAIL {exc}\n')
    print(json.dumps(result, indent=2))
    return 0 if result['timing_ok'] and result.get('physical_ok', True) else 1


if __name__ == '__main__':
    raise SystemExit(main())
