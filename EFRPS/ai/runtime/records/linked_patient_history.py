"""Read-only completed history restricted to one original Caretaker link."""

from types import SimpleNamespace

from .authorized_emergency_incident import AuthorizedEmergencyIncidentService
from .caretaker_emergency_alert_push import push_dispatch_document_id
from .caretaker_emergency_alerts import emergency_alert_path
from .hospital_demo_directory import HospitalDemoRefused
from .patient_emergency_history import PatientEmergencyHistory
from .production_auth_verifier import PRODUCTION_AUTH_PROJECT_ID
from .production_registration_confirmation import RegistrationConfirmationRejected
from .timestamps import parse_naive_timestamp_text


class LinkedPatientHistory(PatientEmergencyHistory):
    def __init__(self, storage, *, caretaker, link):
        super().__init__(storage)
        self.caretaker, self.link = caretaker, link
        # Only the existing internal read path is used. The API caller verifies
        # identity and current exact-link authority before/after the whole read.
        self.reader = AuthorizedEmergencyIncidentService(
            SimpleNamespace(project_id=PRODUCTION_AUTH_PROJECT_ID), storage)

    def _record(self, patient, fall_id):
        path = emergency_alert_path(self.link, fall_id)
        original = self.storage.get(path)
        if original is None:
            raise HospitalDemoRefused('incident_unavailable', 403)
        try:
            authorized = self.reader._read(self.caretaker, {
                'linkId': self.link, 'fallDocumentId': fall_id,
                'pushDispatchId': push_dispatch_document_id(project_id=PRODUCTION_AUTH_PROJECT_ID,
                                                           link_id=self.link, fall_document_id=fall_id),
            })
        except RegistrationConfirmationRejected:
            raise HospitalDemoRefused('incident_unavailable', 403) from None
        alert = authorized['alert']
        if alert['patientId'] != patient or original.data != alert:
            raise HospitalDemoRefused('incident_unavailable', 403)
        detail, observed = super()._record(patient, fall_id)
        if (detail['reason'] != alert['resolutionStatus'] or
                parse_naive_timestamp_text(detail['resolvedAt']) != parse_naive_timestamp_text(alert['clinicalResolvedAt'])):
            raise HospitalDemoRefused('incident_unavailable', 403)
        observed.append((path, original.version))
        self._stable(observed)
        return detail, observed
