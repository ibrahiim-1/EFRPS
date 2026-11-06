"""Durable assignment and response for a single synthetic demo emergency."""

from __future__ import annotations

import re
from collections.abc import Callable
from datetime import datetime, timedelta

from .caretaker_emergency_alerts import format_alert_created_at
from .completed_emergency import read_completed_emergency
from .fall_response import require_safe_document_id
from .storage import PreconditionFailed, RecordStorage, WriteOp

ADMIN = 'admin'
HOSPITALS = ('city', 'riverside')
DEMO_ACTORS = (ADMIN, *HOSPITALS)
RESPONSE_WINDOW = timedelta(seconds=60)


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

    def create(self, fall_document_id: str, *, candidates: tuple[str, ...] | None = None) -> None:
        read_completed_emergency(
            self.storage, patient_id=self.patient_id, fall_document_id=fall_document_id,
        )
        state = {
            'schemaVersion': 1,
            'runId': self.run_id,
            'patientId': self.patient_id,
            'fallDocumentId': fall_document_id,
            'assignedHospital': None,
            'acknowledgedAt': None,
            'preparingAt': None,
        }
        if candidates is not None:
            state['dispatch'] = {
                'candidates': list(candidates),
                'noResponse': [],
                'deadline': None,
            }
        self.storage.commit([WriteOp(self.path, state, require_absent=True)])

    @staticmethod
    def _advance(current: dict, now: datetime) -> dict:
        dispatch = current.get('dispatch')
        if dispatch is None or current['acknowledgedAt'] is not None:
            return current
        assigned, deadline = current['assignedHospital'], dispatch['deadline']
        if assigned is not None and (
            deadline is None or format_alert_created_at(now) < deadline
        ):
            return current
        expired = dispatch['noResponse']
        if assigned is not None:
            expired = [*expired, assigned]
        remaining = dispatch['candidates'][len(expired):]
        if not remaining and assigned is None:
            return current
        return {
            **current,
            'assignedHospital': remaining[0] if remaining else None,
            'dispatch': {
                **dispatch,
                'noResponse': expired,
                'deadline': format_alert_created_at(now + RESPONSE_WINDOW) if remaining else None,
            },
        }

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

        for _ in range(5):
            stored = self.storage.get(self.path)
            if stored is None:
                raise HospitalDemoRefused('run_not_found', 404)
            current = stored.data
            if current.get('patientId') != self.patient_id or current.get('runId') != self.run_id:
                raise HospitalDemoRefused('invalid_run_state', 409)
            now = self.clock()
            advanced = self._advance(current, now)
            assigned = current['assignedHospital']
            if advanced == current and actor != ADMIN and actor != assigned:
                raise HospitalDemoRefused('access_denied', 403)
            fall_id = require_safe_document_id(current['fallDocumentId'], field='fallDocumentId')
            emergency = read_completed_emergency(
                self.storage, patient_id=self.patient_id, fall_document_id=fall_id,
            )
            if advanced != current:
                try:
                    self.storage.commit([WriteOp(self.path, advanced, expected_version=stored.version)])
                except PreconditionFailed:
                    pass
                continue

            updated = dict(current)
            if action == 'assign':
                if assigned is not None and assigned != hospital:
                    raise HospitalDemoRefused('already_assigned', 409)
                updated['assignedHospital'] = hospital
            elif action == 'acknowledge' and current['acknowledgedAt'] is None:
                updated['acknowledgedAt'] = format_alert_created_at(now)
            elif action == 'prepare':
                if current['acknowledgedAt'] is None:
                    raise HospitalDemoRefused('acknowledgement_required', 409)
                if current['preparingAt'] is None:
                    updated['preparingAt'] = format_alert_created_at(now)

            if updated != current:
                try:
                    self.storage.commit([WriteOp(self.path, updated, expected_version=stored.version)])
                except PreconditionFailed:
                    continue
            result = {
                'runId': self.run_id,
                'incidentId': fall_id,
                'emergencyReason': emergency.reason,
                'assignedHospital': updated['assignedHospital'],
                'acknowledgedAt': updated['acknowledgedAt'],
                'preparingAt': updated['preparingAt'],
            }
            if dispatch := updated.get('dispatch'):
                deadline = dispatch['deadline']
                if updated['acknowledgedAt'] is not None:
                    status, deadline = 'acknowledged', None
                elif deadline is not None:
                    status = 'awaiting_response'
                elif updated['assignedHospital'] is not None:
                    status = 'manually_assigned'
                else:
                    status = 'no_hospital_accepted'
                result['dispatchStatus'] = status
                result['responseDeadline'] = deadline
                if actor == ADMIN:
                    result['noResponseHospitals'] = dispatch['noResponse']
            return result
        raise HospitalDemoRefused('write_conflict', 409)
