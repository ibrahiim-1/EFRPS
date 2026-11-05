"""Read-only local incident view behind the selected real-Auth verifier.

No list/proof/token endpoint. Opaque push IDs do not authorize access. Current
profiles and the exact original relationship must still permit the read.
"""

from .caretaker_emergency_alert_push import (
    locked_relationship_still_authorizes, push_dispatch_document_id,
    verify_matching_stored_alert,
)
from .caretaker_emergency_alerts import build_emergency_alert_payload, emergency_alert_path
from .errors import PublicationValidationError
from .fall_response import require_safe_document_id
from .projection import ProjectedDocument
from .production_registration_confirmation import RegistrationConfirmationRejected
from .validation import validate_projected_document, require_safe_patient_id
from .timestamps import parse_naive_timestamp_text

READ_ACTION = 'read_emergency_incident'
READ_PATH = '/v1/emergency-incidents:read'
_FIELDS = frozenset({'pushDispatchId', 'linkId', 'fallDocumentId'})
_FALL_FIELDS = frozenset({
    'schemaVersion', 'patientId', 'sourceNamespace', 'sourceRecordKey',
    'runtimeEventId', 'eventId', 'startedAt', 'resolvedAt', 'status',
    'confirmationResult', 'peakFallProbability', 'positiveWindowCount',
})


class AuthorizedEmergencyIncidentService:
    def __init__(self, enrollment, storage):
        self.enrollment = enrollment
        self.storage = storage

    def handle(self, action, *, id_token, body):
        if action != READ_ACTION:
            return self.enrollment.handle(action, id_token=id_token, body=body)
        try:
            # Reuse the selected verifier, including revocation and UID guard.
            uid = self.enrollment._verified_uid(id_token)
            return 200, self._read(uid, body)
        except RegistrationConfirmationRejected as exc:
            return exc.status, {'error': exc.code}
        except (PublicationValidationError, KeyError, TypeError, ValueError):
            return 403, {'error': 'incident_unavailable'}

    def _read(self, uid, body):
        if not isinstance(body, dict) or set(body) != _FIELDS:
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        for field in _FIELDS:
            if not isinstance(body[field], str) or body[field] != body[field].strip():
                raise RegistrationConfirmationRejected(400, 'invalid_argument')
            require_safe_document_id(body[field], field=field)
        link, fall_id = body['linkId'], body['fallDocumentId']
        if body['pushDispatchId'] != push_dispatch_document_id(
            project_id=self.enrollment.project_id, link_id=link, fall_document_id=fall_id,
        ):
            raise RegistrationConfirmationRejected(403, 'incident_unavailable')
        alert_path = emergency_alert_path(link, fall_id)
        stored = self.storage.get(alert_path)
        if stored is None or stored.data.get('caretakerId') != uid:
            raise RegistrationConfirmationRejected(403, 'incident_unavailable')
        patient = require_safe_patient_id(stored.data.get('patientId'))
        if not locked_relationship_still_authorizes(
            self.storage, patient_id=patient, caretaker_id=uid, link_id=link,
        ):
            raise RegistrationConfirmationRejected(403, 'incident_unavailable')
        verified = verify_matching_stored_alert(
            self.storage, patient_id=patient, caretaker_id=uid, link_id=link,
            fall_document_id=fall_id, alert_created_at=stored.data.get('createdAt'),
        )
        alert = build_emergency_alert_payload(
            patient_id=patient, caretaker_id=uid, link_id=link,
            fall_document_id=fall_id, action=verified.get('resolutionAction'),
            clinical_resolved_at=verified.get('clinicalResolvedAt'),
            created_at=verified.get('createdAt'),
        )
        if dict(verified) != alert:
            raise PublicationValidationError('Malformed alert.')
        path = f'patients/{patient}/fallEvents/{fall_id}'
        fall = self.storage.get(path)
        if fall is None:
            raise PublicationValidationError('Missing incident.')
        snapshot = validate_projected_document(
            ProjectedDocument('fallEvents', fall_id, dict(fall.data)),
            expected_patient_id=patient,
        ).data
        if (
            snapshot.get('status') != alert['resolutionStatus']
            or snapshot.get('confirmationResult') != alert['resolutionAction']
            or parse_naive_timestamp_text(snapshot.get('resolvedAt'), field='resolvedAt')
            != parse_naive_timestamp_text(alert['clinicalResolvedAt'], field='clinicalResolvedAt')
        ):
            raise PublicationValidationError('Incident does not match alert.')
        # Recheck mutable access and versions before returning this observation.
        live_alert, live_fall = self.storage.get(alert_path), self.storage.get(path)
        if (
            live_alert is None or live_alert.version != stored.version
            or live_fall is None or live_fall.version != fall.version
            or not locked_relationship_still_authorizes(
                self.storage, patient_id=patient, caretaker_id=uid, link_id=link,
            )
        ):
            raise RegistrationConfirmationRejected(403, 'incident_unavailable')
        return {
            'schemaVersion': 1, 'projectId': self.enrollment.project_id,
            'ownerUid': uid, 'pushDispatchId': body['pushDispatchId'],
            'alert': alert,
            'fall': {key: value for key, value in snapshot.items() if key in _FALL_FIELDS},
        }
