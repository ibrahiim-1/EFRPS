"""Owner-only, read-only completed emergencies; no current link/run dependency."""

from .caretaker_emergency_alerts import format_alert_created_at
from .caretaker_hospital_response import read_caretaker_hospital_response
from .completed_emergency import read_completed_emergency
from .errors import PublicationValidationError
from .fall_response import fall_path, workflow_projection_path, require_safe_document_id
from .hospital_demo_directory import HospitalDemoRefused
from .projection import ProjectedDocument
from .validation import validate_projected_document, require_safe_patient_id


class PatientEmergencyHistory:
    def __init__(self, storage):
        self.storage = storage

    def _profile(self, uid):
        uid = require_safe_patient_id(uid)
        path = f'users/{uid}'
        profile = self.storage.get(path)
        if profile is None or profile.data.get('role') != 'patient' or profile.data.get('status') != 'active':
            raise HospitalDemoRefused('access_denied', 403)
        return path, profile.version

    def _stable(self, observations):
        for path, version in observations:
            live = self.storage.get(path)
            if (None if live is None else live.version) != version:
                raise HospitalDemoRefused('history_changed', 403)

    def _record(self, uid, fall_id):
        fall_id = require_safe_document_id(fall_id, field='fallDocumentId')
        fall_doc, workflow_doc = fall_path(uid, fall_id), workflow_projection_path(uid, fall_id)
        fall, workflow = self.storage.get(fall_doc), self.storage.get(workflow_doc)
        if fall is None or workflow is None:
            raise HospitalDemoRefused('history_unavailable', 403)
        snapshot = validate_projected_document(ProjectedDocument('fallEvents', fall_id, dict(fall.data)),
                                               expected_patient_id=uid).data
        emergency = read_completed_emergency(self.storage, patient_id=uid, fall_document_id=fall_id)
        hospital, observed = read_caretaker_hospital_response(self.storage, patient_id=uid, fall_document_id=fall_id)
        for path, version in observed:
            if path.startswith('hospitalDemoRuns/'):
                run = self.storage.get(path)
                if (run is None or run.version != version or
                        run.data.get('monitoring', {}).get('status') in ('waiting', 'ready')):
                    raise HospitalDemoRefused('history_unavailable', 403)
        observations = [(fall_doc, fall.version), (workflow_doc, workflow.version), *observed]
        self._stable(observations)
        return {'patientId': uid, 'fallDocumentId': fall_id, 'reason': emergency.reason,
                'startedAt': snapshot['startedAt'], 'resolvedAt': snapshot['resolvedAt'],
                'publishedAt': format_alert_created_at(emergency.completed_at), 'hospital': hospital}, observations

    def read(self, uid, fall_id):
        profile = self._profile(uid)
        result, observed = self._record(uid, fall_id)
        self._stable([profile, *observed])
        return result

    def recent(self, uid):
        profile = self._profile(uid)
        candidates = self.storage.patient_emergency_candidates(uid)
        if len(candidates) > 20:
            raise HospitalDemoRefused('history_unavailable', 403)
        rows = []
        for fall_id, candidate in candidates:
            try:
                if candidate.data.get('patientId') != uid or candidate.data.get('fallDocumentId') != fall_id:
                    continue
                result, observed = self._record(uid, fall_id)
                if (workflow_projection_path(uid, fall_id), candidate.version) not in observed:
                    continue
                rows.append(({key: result[key] for key in ('fallDocumentId', 'reason', 'resolvedAt', 'publishedAt')}, observed))
            except (HospitalDemoRefused, PublicationValidationError, KeyError, TypeError, ValueError):
                continue
        items = []
        for row, observed in rows:
            try:
                self._stable(observed)
                items.append(row)
            except HospitalDemoRefused:
                continue
        self._stable([profile])
        items.sort(key=lambda item: (item['publishedAt'], item['fallDocumentId']), reverse=True)
        return {'items': items, 'limit': 20}
