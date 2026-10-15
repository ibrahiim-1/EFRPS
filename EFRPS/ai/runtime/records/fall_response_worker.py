"""Guarded emulator-only fall-response worker (persistent manual stack).

Discovers commands and due timeouts, resumes unfinished work, and relies on
FallResponseProcessor projections. Retains the per-patient operation lock and
explicit profile/destination validation. Not for live Firebase.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, Mapping, Optional

_ROOT = Path(__file__).resolve().parents[3]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import (
    WORKFLOW_ARMED,
    WORKFLOW_RESOLVED,
    FallResponseWorkflowStore,
)
from ai.runtime.records.fall_response_processor import FallResponseProcessor
from ai.runtime.records.validation import require_safe_patient_id

PROJECT = 'demo-efrps-accounts'
PREFERRED_FIRESTORE = '127.0.0.1:8230'
# Do not claim reserved manual stacks or other isolated demos.
RESERVED_PORTS = frozenset({8080, 9099, 8200, 9200, 8210, 9210, 8220})


def require_worker_destination(emulator_host: str) -> str:
    project, host, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=emulator_host
    )
    if port in RESERVED_PORTS:
        raise PublicationValidationError(
            f'Firestore port {port} is reserved for another stack. '
            f'Use the fall-response UI emulator (preferred {PREFERRED_FIRESTORE}).'
        )
    if project != PROJECT:
        raise PublicationValidationError(
            f'Refusing worker destination project {project!r}.'
        )
    return format_emulator_netloc(host, port)


def _profile_lookup(storage: EmulatorFirestoreStorage) -> Callable[[str], Optional[Mapping[str, Any]]]:
    def lookup(uid: str):
        stored = storage.get(f'users/{uid}')
        return stored.data if stored is not None else None

    return lookup


def _list_patient_state_dirs(state_dir: Path) -> list[str]:
    if not state_dir.is_dir():
        return []
    out: list[str] = []
    for path in sorted(state_dir.iterdir()):
        if path.is_dir() and not path.name.startswith('.'):
            try:
                out.append(require_safe_patient_id(path.name))
            except PublicationValidationError:
                continue
    return out


def _armed_workflows(state_dir: Path, patient_id: str) -> list[str]:
    workflows = state_dir / patient_id / 'workflows'
    if not workflows.is_dir():
        return []
    fall_ids: list[str] = []
    for path in sorted(workflows.glob('*.json')):
        if path.name.endswith('.lock') or '.tmp' in path.name:
            continue
        try:
            workflow = FallResponseWorkflowStore(path).load()
        except PublicationValidationError:
            continue
        if workflow is None:
            continue
        if workflow.status == WORKFLOW_ARMED:
            fall_ids.append(workflow.fall_document_id)
        elif workflow.status == WORKFLOW_RESOLVED:
            continue
    return fall_ids


def discover_pending_command_ids(
    storage: EmulatorFirestoreStorage, patient_id: str
) -> list[str]:
    """List command document ids for a patient (bounded discovery)."""
    collection = f'patients/{patient_id}/fallResponseCommands'
    try:
        docs = storage.list_documents(collection)
    except Exception:
        return []
    return [doc_id for doc_id, _ in docs]


def run_once(
    processor: FallResponseProcessor,
    storage: EmulatorFirestoreStorage,
    *,
    state_dir: Path,
    patient_ids: list[str] | None = None,
) -> dict[str, Any]:
    """One discovery/process pass. Safe to call repeatedly."""
    summary: dict[str, Any] = {
        'patients': [],
        'commands': 0,
        'timeouts': 0,
        'resumes': 0,
        'errors': [],
    }
    ids = patient_ids or _list_patient_state_dirs(state_dir)
    for patient_id in ids:
        patient_summary: dict[str, Any] = {
            'patient_id': patient_id,
            'results': [],
        }
        try:
            resumed = processor.resume_outstanding_for_patient(patient_id)
            summary['resumes'] += len(resumed)
            for result in resumed:
                patient_summary['results'].append(result.to_dict())
        except Exception as exc:  # noqa: BLE001 — worker must continue
            summary['errors'].append(
                {'patient_id': patient_id, 'phase': 'resume', 'error': str(exc)}
            )

        for command_id in discover_pending_command_ids(storage, patient_id):
            try:
                result = processor.process_command(
                    patient_id=patient_id, command_id=command_id
                )
                summary['commands'] += 1
                patient_summary['results'].append(result.to_dict())
            except Exception as exc:  # noqa: BLE001
                summary['errors'].append(
                    {
                        'patient_id': patient_id,
                        'command_id': command_id,
                        'phase': 'command',
                        'error': str(exc),
                    }
                )

        for fall_document_id in _armed_workflows(state_dir, patient_id):
            try:
                due = processor.process_due(
                    patient_id=patient_id, fall_document_id=fall_document_id
                )
                for result in due:
                    summary['timeouts'] += 1
                    patient_summary['results'].append(result.to_dict())
            except Exception as exc:  # noqa: BLE001
                summary['errors'].append(
                    {
                        'patient_id': patient_id,
                        'fall_document_id': fall_document_id,
                        'phase': 'due',
                        'error': str(exc),
                    }
                )

        # Post-clinical alert retries must not block command/timeout progress.
        try:
            alert_summary = processor.retry_pending_alerts_for_patient(patient_id)
            patient_summary['alerts'] = alert_summary
            summary.setdefault('alerts_attempted', 0)
            summary.setdefault('alerts_completed', 0)
            summary['alerts_attempted'] += int(alert_summary.get('attempted') or 0)
            summary['alerts_completed'] += int(alert_summary.get('completed') or 0)
            for item in alert_summary.get('errors') or []:
                summary['errors'].append(
                    {
                        'patient_id': patient_id,
                        'fall_document_id': item.get('fall_document_id'),
                        'phase': 'alert',
                        'error': item.get('error'),
                    }
                )
        except Exception as exc:  # noqa: BLE001
            summary['errors'].append(
                {
                    'patient_id': patient_id,
                    'phase': 'alert',
                    'error': str(exc),
                }
            )

        summary['patients'].append(patient_summary)
    summary['at'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.%f')[:-3] + 'Z'
    return summary


def run_loop(
    *,
    emulator_host: str,
    state_dir: Path,
    poll_seconds: float = 2.0,
    once: bool = False,
) -> int:
    host = require_worker_destination(emulator_host)
    state_dir = Path(state_dir)
    state_dir.mkdir(parents=True, exist_ok=True)
    storage = EmulatorFirestoreStorage(project_id=PROJECT, emulator_host=host)
    processor = FallResponseProcessor(
        storage,
        state_dir=state_dir,
        profile_lookup=_profile_lookup(storage),
    )
    print(
        json.dumps(
            {
                'worker': 'fall_response',
                'emulator': host,
                'state_dir': str(state_dir),
                'poll_seconds': poll_seconds,
                'once': once,
            },
            indent=2,
        ),
        flush=True,
    )
    while True:
        summary = run_once(processor, storage, state_dir=state_dir)
        if (
            summary['commands']
            or summary['timeouts']
            or summary['resumes']
            or summary.get('alerts_attempted')
            or summary['errors']
        ):
            print(json.dumps(summary, indent=2), flush=True)
        if once:
            return 0 if not summary['errors'] else 1
        time.sleep(max(0.5, float(poll_seconds)))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description='Emulator-only fall-response worker (ports 8230 preferred).'
    )
    parser.add_argument(
        '--emulator-host',
        default=os.environ.get('FIRESTORE_EMULATOR_HOST', PREFERRED_FIRESTORE),
    )
    parser.add_argument(
        '--state-dir',
        default=str(
            _ROOT
            / 'ai'
            / 'evaluation'
            / 'FallResponse'
            / 'ui_demo'
            / 'processor_state'
        ),
    )
    parser.add_argument('--poll-seconds', type=float, default=2.0)
    parser.add_argument('--once', action='store_true')
    args = parser.parse_args(argv)
    try:
        return run_loop(
            emulator_host=args.emulator_host,
            state_dir=Path(args.state_dir),
            poll_seconds=args.poll_seconds,
            once=args.once,
        )
    except PublicationValidationError as exc:
        print(f'ERROR: {exc}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
