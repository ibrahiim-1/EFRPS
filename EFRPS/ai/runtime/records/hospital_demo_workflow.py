"""Durable assignment and response for a single synthetic demo emergency."""

from __future__ import annotations

import re
from collections.abc import Callable
from datetime import datetime

from .caretaker_emergency_alerts import format_alert_created_at
from .completed_emergency import read_completed_emergency
from .fall_response import require_safe_document_id
from .storage import PreconditionFailed, RecordStorage, WriteOp

ADMIN = 'admin'
HOSPITALS = ('city', 'riverside')
DEMO_ACTORS = (ADMIN, *HOSPITALS)


class HospitalDemoRefused(ValueError):
    def __init__(self, code: str, status: int = 400):
        super().__init__(code)
        self.status = status


def demo_patient_id(run_id: str, *, shared_emergency: bool = False) -> str:
    if not isinstance(run_id, str) or re.fullmatch(r'[0-9a-f]{32}', run_id) is None:
        raise HospitalDemoRefused('invalid_run')
    prefix = 'emu_emergency' if shared_emergency else 'emu_hospital'
    return f'{prefix}_{run_id}'


class HospitalDemoWorkflow:
    """Operator-selectable fictional actors. The caller supplies no record path."""

    def __init__(
        self, storage: RecordStorage, run_id: str, *, clock: Callable[[], datetime],
        shared_emergency: bool = False,
    ):
        self.patient_id = demo_patient_id(run_id, shared_emergency=shared_emergency)
        self.run_id = run_id
        self.path = f'hospitalDemoRuns/{run_id}'
        self.storage = storage
        self.clock = clock

    def create(self, fall_document_id: str) -> None:
        read_completed_emergency(
            self.storage, patient_id=self.patient_id, fall_document_id=fall_document_id,
        )
        self.storage.commit([WriteOp(self.path, {
            'schemaVersion': 1,
            'runId': self.run_id,
            'patientId': self.patient_id,
            'fallDocumentId': fall_document_id,
            'assignedHospital': None,
            'acknowledgedAt': None,
            'preparingAt': None,
        }, require_absent=True)])

    def execute(
        self, *, actor: str, action: str, run_id: str | None = None,
        hospital: str | None = None,
    ) -> dict:
        if actor not in DEMO_ACTORS or action not in ('view', 'assign', 'acknowledge', 'prepare'):
            raise HospitalDemoRefused('invalid_request')
        if action != 'view' and run_id != self.run_id:
            raise HospitalDemoRefused('run_changed', 409)
        if action == 'assign' and actor != ADMIN:
            raise HospitalDemoRefused('access_denied', 403)
        if action in ('acknowledge', 'prepare') and actor == ADMIN:
            raise HospitalDemoRefused('access_denied', 403)
        if action == 'assign' and hospital not in HOSPITALS:
            raise HospitalDemoRefused('invalid_hospital')

        for _ in range(3):
            stored = self.storage.get(self.path)
            if stored is None:
                raise HospitalDemoRefused('run_not_found', 404)
            current = stored.data
            if current.get('patientId') != self.patient_id or current.get('runId') != self.run_id:
                raise HospitalDemoRefused('invalid_run_state', 409)
            assigned = current['assignedHospital']
            if actor != ADMIN and actor != assigned:
                raise HospitalDemoRefused('access_denied', 403)
            fall_id = require_safe_document_id(current['fallDocumentId'], field='fallDocumentId')
            emergency = read_completed_emergency(
                self.storage, patient_id=self.patient_id, fall_document_id=fall_id,
            )

            updated = dict(current)
            if action == 'assign':
                if assigned is not None and assigned != hospital:
                    raise HospitalDemoRefused('already_assigned', 409)
                updated['assignedHospital'] = hospital
            elif action == 'acknowledge' and current['acknowledgedAt'] is None:
                updated['acknowledgedAt'] = format_alert_created_at(self.clock())
            elif action == 'prepare':
                if current['acknowledgedAt'] is None:
                    raise HospitalDemoRefused('acknowledgement_required', 409)
                if current['preparingAt'] is None:
                    updated['preparingAt'] = format_alert_created_at(self.clock())

            if updated != current:
                try:
                    self.storage.commit([WriteOp(self.path, updated, expected_version=stored.version)])
                except PreconditionFailed:
                    continue
            return {
                'runId': self.run_id,
                'incidentId': fall_id,
                'emergencyReason': emergency.reason,
                'assignedHospital': updated['assignedHospital'],
                'acknowledgedAt': updated['acknowledgedAt'],
                'preparingAt': updated['preparingAt'],
            }
        raise HospitalDemoRefused('write_conflict', 409)
