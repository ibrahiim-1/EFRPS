"""Read-only BLE bench policy preflight. No device, model, backend or sends."""
import csv
import hashlib
import io
import json
import math
from pathlib import Path
import re

from ai.runtime.bench_ble_mount import BenchVerifiedBLEMount, SCOPE, checked_bytes
from ai.runtime.mounted_imu_stream import PREFIX, PREVIEW_HEADER, StreamPreview
from ai.runtime.mpu6500_calibration import HEADER
from ai.verification.check_mounted_imu_stream import preflight
from ai.verification.combined_mount_capture import CombinedMountGuide, PROTOCOL

POLICY = Path(__file__).resolve().parents[2] / 'hardware/mounts/lower_back_belt_v1.ble-bench-policy.json'


def verified_preflight(calibration, mount_path, evidence, address, *, policy_path=POLICY):
    # CLI always uses the committed policy. No operator flag creates/edits approval.
    policy_bytes = checked_bytes(policy_path, limit=32_000)
    policy = json.loads(policy_bytes.decode('utf-8-sig'))
    digest_keys = ('calibration_report_sha256', 'calibration_raw_sha256', 'mount_sha256',
                   'evidence_report_sha256', 'evidence_raw_sha256', 'evidence_preview_sha256')
    if (not isinstance(policy, dict) or policy.get('schema') != 1 or policy.get('scope') != SCOPE or
            policy.get('source') != 'ble_sensor' or policy.get('delivery') != 'fake' or
            type(policy.get('allow_test_family_email', False)) is not bool or
            policy.get('protocol') != PROTOCOL or policy.get('device_address') != address.upper() or
            any(not isinstance(policy.get(k), str) or not re.fullmatch('[0-9a-f]{64}', policy[k]) for k in digest_keys)):
        raise ValueError('bench_mount_policy_or_device_refused')
    bias, mount, identity = preflight(calibration, mount_path)
    if mount.mount_id != policy.get('mount_id') or any(policy.get(k) != identity[k] for k in (
            'calibration_report_sha256', 'calibration_raw_sha256', 'mount_sha256')):
        raise ValueError('bench_mount_configuration_changed')
    evidence = Path(evidence).resolve()
    if not evidence.name.endswith('.ble.json') or '.partial.' in evidence.name:
        raise ValueError('bench_mount_evidence_filename_refused')
    stem = evidence.name[:-len('.ble.json')]
    raw, preview = evidence.with_name(stem+'.chip.csv'), evidence.with_name(stem+'.body-preview.csv')
    paths = ((Path(policy_path).resolve(), hashlib.sha256(policy_bytes).hexdigest()),
             (Path(mount_path).resolve(), identity['mount_sha256']),
             (bias.report_path, bias.report_sha256), (bias.raw_path, bias.raw_sha256),
             (evidence, policy['evidence_report_sha256']),
             (raw, policy['evidence_raw_sha256']), (preview, policy['evidence_preview_sha256']))
    # Hash report before trusting its content; never follow embedded file paths.
    report = json.loads(checked_bytes(evidence, paths[4][1], limit=64_000).decode('utf-8-sig'))
    if (not isinstance(report, dict) or Path(report.get('raw_capture', '')).resolve() != raw or
            Path(report.get('preview_capture', '')).resolve() != preview or
            report.get('transport') != 'ble_gatt_preview' or
            report.get('bias_refit_on_movement') is not False or
            report.get('no_automatic_reconnect') is not True or
            any(report.get(k) != identity[k] for k in identity)):
        raise ValueError('bench_mount_evidence_identity_refused')
    lines = checked_bytes(raw, paths[5][1]).decode('utf-8-sig').splitlines()
    if (not 9500 <= len(lines)-3 <= 11000 or
            lines[0] != PREFIX.replace('_STREAM_V1 ', '_BLE_V1 ')+report['session'] or
            lines[1] != ','.join(HEADER)):
        raise ValueError('bench_mount_evidence_raw_refused')
    parser = StreamPreview(report['session'], mount, bias.values)
    samples = [parser.accept(line) for line in lines[2:-1]]
    quality = parser.finish(lines[-1])
    if any(report.get(k) != v for k,v in quality.items()):
        raise ValueError('bench_mount_evidence_quality_changed')
    rows = list(csv.reader(io.StringIO(checked_bytes(preview, paths[6][1]).decode('utf-8-sig'))))
    if tuple(rows[0]) != PREVIEW_HEADER or len(rows)-1 != len(samples):
        raise ValueError('bench_mount_evidence_preview_refused')
    if not all(len(row)==8 and int(row[0])==s.seq and int(row[1])==s.t_us and all(
            math.isclose(float(v), w, rel_tol=0, abs_tol=1e-12) for v,w in zip(row[2:],s.values))
            for row,s in zip(rows[1:],samples)):
        raise ValueError('bench_mount_evidence_preview_refused')
    saved = report.get('combined_mount_check', {})
    guide = CombinedMountGuide(mount)
    guide.samples, guide.origin_us, guide.prompts = samples, samples[0].t_us, saved.get('prompts', [])
    result = guide.finish(quality)
    if result != saved or result['status'] != 'passed':
        raise ValueError('bench_mount_combined_check_refused')
    verified = BenchVerifiedBLEMount(mount, paths, tuple(bias.values), address.upper(),
                                    allow_test_family_email=policy.get('allow_test_family_email', False))
    verified.require_model_ready()
    configuration = {**identity, 'mount_status': SCOPE, 'bench_model_input_allowed': True,
                     'allowed_delivery': 'fake', 'device_address': address.upper(),
                     'mount_policy_sha256': paths[0][1],
                     **{k: policy[k] for k in ('evidence_report_sha256', 'evidence_raw_sha256', 'evidence_preview_sha256')}}
    return bias, verified, configuration
