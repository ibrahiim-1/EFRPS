"""Read-only local incident view behind the selected real-Auth verifier.

No proof/token endpoint. Opaque push IDs do not authorize access. Current
profiles and the exact original relationship must still permit the read.
"""

from .caretaker_emergency_alert_push import (
    locked_relationship_still_authorizes, push_dispatch_document_id,
    verify_matching_stored_alert,
    ANDROID_APPLICATION_ID, device_registration_path, registration_document_id,
    validate_android_registration_dict,
)
from .caretaker_emergency_alerts import build_emergency_alert_payload, emergency_alert_path
from .errors import PublicationValidationError
from .fall_response import require_safe_document_id
from .projection import ProjectedDocument
from .production_registration_confirmation import RegistrationConfirmationRejected
from .validation import validate_projected_document, require_safe_patient_id
from .timestamps import parse_naive_timestamp_text
from .caretaker_hospital_response import read_caretaker_hospital_response

READ_ACTION = 'read_emergency_incident'
READ_PATH = '/v1/emergency-incidents:read'
BINDING_READ_ACTION = 'read_owned_device_binding'
BINDING_READ_PATH = '/v1/device-registrations:read'
RECENT_ACTION = 'list_recent_emergencies'
RECENT_PATH = '/v1/emergency-incidents:recent'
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
        if action not in (READ_ACTION, BINDING_READ_ACTION, RECENT_ACTION):
            return self.enrollment.handle(action, id_token=id_token, body=body)
        try:
            # Reuse the selected verifier, including revocation and UID guard.
            uid = self.enrollment._verified_uid(id_token)
            method = {READ_ACTION: self._read, BINDING_READ_ACTION: self._binding, RECENT_ACTION: self._recent}[action]
            return 200, method(uid, body)
        except RegistrationConfirmationRejected as exc:
            return exc.status, {'error': exc.code}
        except (PublicationValidationError, KeyError, TypeError, ValueError):
            return 403, {'error': 'incident_unavailable'}

    def _recent(self, uid, body):
        if not isinstance(body, dict) or body:
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        uid = require_safe_patient_id(uid)
        profile = self.storage.get(f'users/{uid}')
        if profile is None or profile.data.get('role') != 'caretaker' or profile.data.get('status') != 'active':
            raise RegistrationConfirmationRejected(403, 'incident_unavailable')
        candidates = self.storage.recent_emergency_alerts(uid)
        if len(candidates) > 20:
            raise PublicationValidationError('Too many recent-alert candidates.')
        observations = []
        for path, candidate in candidates:
            try:
                parts = path.split('/')
                if (len(parts) != 4 or parts[0] != 'relationships' or parts[2] != 'emergencyAlerts'
                        or candidate.data.get('caretakerId') != uid):
                    continue
                link, fall = parts[1], parts[3]
                push_id = push_dispatch_document_id(project_id=self.enrollment.project_id,
                                                    link_id=link, fall_document_id=fall)
                # Discovery uses exactly the existing validated incident read.
                result = self._read(uid, {'pushDispatchId': push_id, 'linkId': link, 'fallDocumentId': fall})
                alert = result['alert']
                observations.append((path, candidate.version, {
                    'pushDispatchId': push_id, 'linkId': link, 'fallDocumentId': fall,
                    'patientId': alert['patientId'], 'createdAt': alert['createdAt'],
                }))
            except (RegistrationConfirmationRejected, PublicationValidationError, KeyError, TypeError, ValueError):
                continue  # Ended/changed relationships and invalid records disclose no row.
        items = []
        for path, version, item in observations:
            live = self.storage.get(path)
            if (live is not None and live.version == version and locked_relationship_still_authorizes(
                    self.storage, patient_id=item['patientId'], caretaker_id=uid, link_id=item['linkId'])):
                items.append(item)
        live_profile = self.storage.get(f'users/{uid}')
        if live_profile is None or live_profile.version != profile.version:
            raise RegistrationConfirmationRejected(403, 'incident_unavailable')
        items.sort(key=lambda item: (item['createdAt'], item['linkId'], item['fallDocumentId']), reverse=True)
        return {'schemaVersion': 1, 'projectId': self.enrollment.project_id, 'ownerUid': uid, 'items': items}

    def _binding(self, uid, body):
        # Cleanup stays available after profile removal/role change, as does
        # existing exact-generation deactivate. Auth/selected owner still apply.
        if not isinstance(body, dict) or set(body) != {'projectId', 'androidAppId', 'installationId'}:
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        if body['projectId'] != self.enrollment.project_id or body['androidAppId'] != ANDROID_APPLICATION_ID:
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        installation = body['installationId']
        if not isinstance(installation, str) or installation != installation.strip():
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        require_safe_document_id(installation, field='installationId')
        document_id = registration_document_id(project_id=self.enrollment.project_id,
                                               owner_uid=uid, installation_id=installation)
        stored = self.storage.get(device_registration_path(uid, document_id))
        public = None
        if stored is not None:
            registration = validate_android_registration_dict(stored.data)
            if (registration.owner_uid != uid or registration.project_id != self.enrollment.project_id
                    or registration.android_app_id != ANDROID_APPLICATION_ID
                    or registration.installation_id != installation
                    or registration.registration_doc_id != document_id):
                raise RegistrationConfirmationRejected(403, 'incident_unavailable')
            public = {'registrationDocId': document_id,
                      'bindingGeneration': registration.binding_generation, 'active': registration.active}
        return {'schemaVersion': 1, 'projectId': self.enrollment.project_id,
                'androidAppId': ANDROID_APPLICATION_ID, 'ownerUid': uid,
                'installationId': installation, 'registration': public}

    def _read(self, uid, body):
        if not isinstance(body, dict) or set(body) not in (_FIELDS, _FIELDS | {'viewVersion'}):
            raise RegistrationConfirmationRejected(400, 'invalid_argument')
        include_hospital = 'viewVersion' in body
        if include_hospital and (type(body['viewVersion']) is not int or body['viewVersion'] != 2):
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
        hospital, observations = (read_caretaker_hospital_response(
            self.storage, patient_id=patient, fall_document_id=fall_id,
        ) if include_hospital else (None, []))
        # Recheck mutable access and versions, including hospital/name observations.
        for observed_path, version in observations:
            live = self.storage.get(observed_path)
            if (None if live is None else live.version) != version:
                raise RegistrationConfirmationRejected(403, 'incident_unavailable')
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
            'schemaVersion': 2 if include_hospital else 1, 'projectId': self.enrollment.project_id,
            'ownerUid': uid, 'pushDispatchId': body['pushDispatchId'],
            'alert': alert,
            'fall': {key: value for key, value in snapshot.items() if key in _FALL_FIELDS},
            **({'hospital': hospital} if include_hospital else {}),
        }
