"""Offline read authorization and HTTP routing; no real keys/Auth/FCM/emulator."""

import io
import json
import unittest
from contextlib import redirect_stderr, redirect_stdout
from types import SimpleNamespace
from unittest import mock

from ai.runtime.records.authorized_emergency_incident import (
    AuthorizedEmergencyIncidentService, READ_ACTION, READ_PATH,
    BINDING_READ_ACTION, BINDING_READ_PATH,
)
from ai.runtime.records.caretaker_emergency_alert_push import (
    push_dispatch_document_id, upsert_android_device_registration,
)
from datetime import datetime, timezone
from copy import deepcopy
from ai.runtime.records.caretaker_emergency_alerts import emergency_alert_path
from ai.runtime.records.fcm_http_v1 import FCM_PROJECT_ID
from ai.runtime.records.production_registration_confirmation import RegistrationConfirmationRejected
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.serve_authenticated_emergency_demo import EmergencyDemoHandler, EmergencyDemoServer
from ai.verification.serve_authenticated_enrollment import AuthenticatedEnrollmentHandler
from ai.verification.verify_authenticated_enrollment_launcher import _MemorySocket
from ai.verification.verify_caretaker_emergency_alert_push import (
    CARETAKER, PATIENT, LINK_ID, FALL_DOC, NAMESPACE, RUNTIME_EVENT,
    CLINICAL_RESOLVED, _seed_profiles, _seed_link, _publish_created_alert,
)


class IncidentReadTests(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        _seed_profiles(self.storage)
        _seed_link(self.storage)
        _publish_created_alert(self.storage)
        self.path = f'patients/{PATIENT}/fallEvents/{FALL_DOC}'
        self.storage.commit([WriteOp(self.path, {
            'schemaVersion': 1, 'patientId': PATIENT, 'sourceNamespace': NAMESPACE,
            'sourceRecordKey': RUNTIME_EVENT, 'runtimeEventId': RUNTIME_EVENT,
            'startedAt': '2026-03-02T10:00:00.995000', 'resolvedAt': CLINICAL_RESOLVED,
            'status': 'EMERGENCY_USER_REQUESTED', 'confirmationResult': 'CALL_FOR_HELP',
        }, require_absent=True)])
        self.enrollment = mock.Mock(project_id=FCM_PROJECT_ID)
        self.enrollment._verified_uid.return_value = CARETAKER
        self.service = AuthorizedEmergencyIncidentService(self.enrollment, self.storage)
        self.body = {
            'linkId': LINK_ID, 'fallDocumentId': FALL_DOC,
            'pushDispatchId': push_dispatch_document_id(
                project_id=FCM_PROJECT_ID, link_id=LINK_ID, fall_document_id=FALL_DOC,
            ),
        }

    def read(self, body=None):
        return self.service.handle(READ_ACTION, id_token='synthetic-id-token',
                                   body=self.body if body is None else body)

    def update(self, path, **fields):
        doc = self.storage.get(path)
        self.storage.commit([WriteOp(path, dict(doc.data, **fields), expected_version=doc.version)])

    def test_authorized_read_is_bounded_projection_and_performs_no_writes(self):
        self.update(self.path, ignoredSecret='synthetic-secret-not-for-response')
        before = self.storage.commit_count
        status, result = self.read()
        self.assertEqual(status, 200)
        self.assertEqual(result['ownerUid'], CARETAKER)
        self.assertEqual(result['alert']['fallDocumentId'], FALL_DOC)
        self.assertEqual(result['fall']['patientId'], PATIENT)
        self.assertNotIn('synthetic-secret-not-for-response', json.dumps(result))
        self.assertEqual(self.storage.commit_count, before)
        self.enrollment._verified_uid.assert_called_once_with('synthetic-id-token')

    def test_unverified_token_cannot_read(self):
        self.enrollment._verified_uid.side_effect = RegistrationConfirmationRejected(401, 'revoked')
        self.assertEqual(self.read(), (401, {'error': 'revoked'}))

    def test_different_verified_owner_cannot_read(self):
        self.enrollment._verified_uid.return_value = 'other-caretaker'
        self.assertEqual(self.read()[0], 403)

    def test_arbitrary_dispatch_id_cannot_read(self):
        self.assertEqual(self.read(dict(self.body, pushDispatchId='wrong-dispatch'))[0], 403)

    def test_unexpected_fields_and_path_input_are_rejected(self):
        for body in (dict(self.body, ownerUid=CARETAKER), dict(self.body, proof='secret'),
                     dict(self.body, linkId='../unsafe'), {}):
            self.assertIn(self.read(body)[0], (400, 403))

    def test_ended_link_is_denied_on_next_read(self):
        self.assertEqual(self.read()[0], 200)
        self.update(f'patientLinkState/{PATIENT}', phase='unlinked')
        self.assertEqual(self.read()[0], 403)

    def test_pending_unlink_retains_original_access(self):
        self.update(f'patientLinkState/{PATIENT}', phase='pending_unlink')
        self.assertEqual(self.read()[0], 200)

    def test_disabled_profiles_are_denied(self):
        for uid in (PATIENT, CARETAKER):
            self.update(f'users/{uid}', status='disabled')
            self.assertEqual(self.read()[0], 403)
            self.update(f'users/{uid}', status='active')

    def test_mismatched_fall_is_denied(self):
        self.update(self.path, patientId='wrong-patient')
        self.assertEqual(self.read()[0], 403)

    def test_changed_resolution_or_non_emergency_alert_is_denied(self):
        self.update(self.path, resolvedAt='2026-03-02T10:00:06.995000')
        self.assertEqual(self.read()[0], 403)
        self.update(emergency_alert_path(LINK_ID, FALL_DOC), resolutionStatus='DISMISSED')
        self.assertEqual(self.read()[0], 403)

    def test_equivalent_clinical_timestamp_precision_is_accepted(self):
        self.update(self.path, resolvedAt='2026-03-02T10:00:05.995')
        self.assertEqual(self.read()[0], 200)

    def test_enrollment_routes_keep_existing_service(self):
        self.enrollment.handle.return_value = (200, {'status': 'pending'})
        self.assertEqual(self.service.handle('begin', id_token='token', body={}),
                         (200, {'status': 'pending'}))
        self.enrollment.handle.assert_called_once_with('begin', id_token='token', body={})


class EmergencyHttpTests(unittest.TestCase):
    def request(self, handler=EmergencyDemoHandler, *, auth=True, method='POST', path=READ_PATH):
        service = mock.Mock()
        service.handle.return_value = (200, {'schemaVersion': 1})
        headers = 'Authorization: Bearer synthetic-token\r\n' if auth else ''
        raw = f'{method} {path} HTTP/1.1\r\nHost: localhost\r\n{headers}Content-Length: 2\r\n\r\n{{}}'
        sock = _MemorySocket(raw.encode())
        output = io.StringIO()
        with redirect_stdout(output), redirect_stderr(output):
            handler(sock, ('127.0.0.1', 123), SimpleNamespace(service=service))
        self.assertEqual(output.getvalue(), '')
        status = int(bytes(sock.output).split(b' ')[1])
        return status, service

    def test_new_route_requires_bearer_and_forwards_to_read_service(self):
        status, service = self.request()
        self.assertEqual(status, 200)
        service.handle.assert_called_once_with(READ_ACTION, id_token='synthetic-token', body={})
        status, service = self.request(auth=False)
        self.assertEqual(status, 401)
        service.handle.assert_not_called()

    def test_get_and_old_listener_do_not_expose_read_route(self):
        for kwargs in ({'method': 'GET'}, {'handler': AuthenticatedEnrollmentHandler}):
            status, service = self.request(**kwargs)
            self.assertEqual(status, 404)
            service.handle.assert_not_called()

    def test_new_listener_port_is_separate_and_loopback_only(self):
        with mock.patch.object(EmergencyDemoServer, 'server_bind'), \
             mock.patch.object(EmergencyDemoServer, 'server_activate'):
            server = EmergencyDemoServer()
            try:
                self.assertEqual(server.server_address, ('127.0.0.1', 18273))
            finally:
                server.server_close()

    def test_binding_read_is_new_listener_only_and_bearer_protected(self):
        status, service = self.request(path=BINDING_READ_PATH)
        self.assertEqual(status, 200)
        service.handle.assert_called_once_with(BINDING_READ_ACTION, id_token='synthetic-token', body={})
        for kwargs, expected in (({'handler': AuthenticatedEnrollmentHandler}, 404),
                                 ({'method': 'GET'}, 404), ({'auth': False}, 401)):
            status, service = self.request(path=BINDING_READ_PATH, **kwargs)
            self.assertEqual(status, expected)
            service.handle.assert_not_called()


class CaretakerHospitalReadTests(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        self.run = 'c' * 32
        self.patient = f'emu_emergency_{self.run}'
        self.run_path = f'hospitalDemoRuns/{self.run}'
        self.hospital = 'hreg-care-city'
        self.next_hospital = 'hreg-care-next'
        self.stamp = '2026-11-09T10:00:00.000000Z'
        _seed_profiles(self.storage, patient_id=self.patient)
        _seed_link(self.storage, patient_id=self.patient)
        _publish_created_alert(self.storage, patient_id=self.patient)
        self.storage.commit([WriteOp(f'patients/{self.patient}/fallEvents/{FALL_DOC}', {
            'schemaVersion': 1, 'patientId': self.patient, 'sourceNamespace': NAMESPACE,
            'sourceRecordKey': RUNTIME_EVENT, 'runtimeEventId': RUNTIME_EVENT,
            'startedAt': '2026-03-02T10:00:00.995000', 'resolvedAt': CLINICAL_RESOLVED,
            'status': 'EMERGENCY_USER_REQUESTED', 'confirmationResult': 'CALL_FOR_HELP',
        }, require_absent=True)])
        for hospital, name in ((self.hospital, 'Care City'), (self.next_hospital, 'Care Next')):
            self.storage.commit([WriteOp(f'hospitalDemoRegistrations/{hospital}', {
                'name': name, 'email': 'SYNTHETIC-PRIVATE-CONTACT', 'latitude': 33.71,
            }, require_absent=True)])
        self.enrollment = mock.Mock(project_id=FCM_PROJECT_ID)
        self.enrollment._verified_uid.return_value = CARETAKER
        self.service = AuthorizedEmergencyIncidentService(self.enrollment, self.storage)
        self.body = {'linkId': LINK_ID, 'fallDocumentId': FALL_DOC, 'viewVersion': 2,
                     'pushDispatchId': push_dispatch_document_id(
                         project_id=FCM_PROJECT_ID, link_id=LINK_ID, fall_document_id=FALL_DOC)}

    def state(self):
        return {
            'schemaVersion': 1, 'runId': self.run, 'patientId': self.patient, 'fallDocumentId': FALL_DOC,
            'registeredHospitals': True, 'assignedHospital': self.hospital,
            'acknowledgedAt': None, 'preparingAt': None, 'dispatchedAt': None, 'responseHistory': [],
            'patientLocation': {'status': 'captured', 'latitude': 33.71, 'longitude': 73.05, 'accuracyM': 15},
            'dispatch': {'candidates': [self.hospital, self.next_hospital], 'noResponse': [], 'deadline': self.stamp},
            'ignoredSecret': 'SYNTHETIC-PRIVATE-RUN',
        }

    def put(self, data, path=None):
        path = path or self.run_path
        old = self.storage.get(path)
        self.storage.commit([WriteOp(path, data, expected_version=None if old is None else old.version,
                                     require_absent=old is None)])

    def read(self, body=None):
        return self.service.handle(READ_ACTION, id_token='synthetic-id-token', body=self.body if body is None else body)

    def test_v2_projects_progress_and_strips_private_fields_without_writes(self):
        state = self.state()
        for field, reported in ((None, None), ('acknowledgedAt', 'acknowledged'),
                                ('preparingAt', 'preparing_response'), ('dispatchedAt', 'ambulance_dispatched')):
            if field:
                state[field] = self.stamp
                state['responseHistory'].append({'hospitalId': self.hospital, 'status': reported,
                                                 'recordedAt': self.stamp, 'private': 'SYNTHETIC-PRIVATE-HISTORY'})
            self.put(state)
            before = self.storage.commit_count
            status, result = self.read()
            self.assertEqual((status, result['schemaVersion']), (200, 2))
            hospital = result['hospital']
            self.assertEqual(hospital['assignedHospital'], {'id': self.hospital, 'name': 'Care City'})
            self.assertEqual(hospital['patientId'], self.patient)
            self.assertEqual(hospital['incidentId'], FALL_DOC)
            self.assertEqual(None if hospital['latestResponse'] is None else hospital['latestResponse']['status'], reported)
            self.assertEqual(hospital['dispatchedAt'], state['dispatchedAt'])
            for excluded in ('SYNTHETIC-PRIVATE', 'latitude', 'patientLocation', 'responseHistory', 'registrationToken'):
                self.assertNotIn(excluded, json.dumps(result))
            self.assertEqual(self.storage.commit_count, before)

    def test_legacy_contract_missing_run_and_invalid_version_inputs(self):
        before = self.storage.commit_count
        self.assertIsNone(self.read()[1]['hospital'])
        legacy = {key: value for key, value in self.body.items() if key != 'viewVersion'}
        status, result = self.read(legacy)
        self.assertEqual((status, result['schemaVersion']), (200, 1))
        self.assertNotIn('hospital', result)
        for version in (True, 2.0, '2', 1, 3):
            self.assertEqual(self.read(dict(self.body, viewVersion=version))[0], 400)
        self.assertEqual(self.read(dict(self.body, runId=self.run))[0], 400)
        self.assertEqual(self.storage.commit_count, before)

    def test_unauthorized_owner_link_and_profile_never_read_hospital_records(self):
        self.put(self.state())
        actual_get = self.storage.get
        for reason in ('owner', 'link', 'profile'):
            self.enrollment._verified_uid.return_value = 'other-owner' if reason == 'owner' else CARETAKER
            link_path = f'patientLinkState/{self.patient}'
            link = actual_get(link_path)
            self.put({**link.data, 'phase': 'unlinked' if reason == 'link' else 'linked'}, link_path)
            profile_path = f'users/{CARETAKER}'
            profile = actual_get(profile_path)
            self.put({**profile.data, 'status': 'disabled' if reason == 'profile' else 'active'}, profile_path)
            with mock.patch.object(self.storage, 'get', wraps=actual_get) as reads:
                self.assertEqual(self.read()[0], 403)
                self.assertFalse(any(call.args[0].startswith('hospitalDemo') for call in reads.call_args_list))

    def test_cross_incident_binding_and_malformed_response_are_denied(self):
        base = self.state()
        changes = [
            {'patientId': 'other-patient'}, {'runId': 'd' * 32}, {'fallDocumentId': 'other-fall'},
            {'schemaVersion': True}, {'assignedHospital': '../other'},
            {'dispatchedAt': self.stamp},
            {'responseHistory': [{'hospitalId': self.hospital, 'status': 'acknowledged', 'recordedAt': 'invalid'}]},
            {'responseHistory': [{'hospitalId': 'hreg-other', 'status': 'unable_to_respond', 'recordedAt': self.stamp}]},
        ]
        for change in changes:
            with self.subTest(change=change):
                self.put({**deepcopy(base), **change})
                self.assertEqual(self.read()[0], 403)

    def test_handoff_distinguishes_last_reporting_hospital_from_new_assignment(self):
        state = self.state()
        state['assignedHospital'] = self.next_hospital
        state['dispatch']['unableToRespond'] = [self.hospital]
        state['responseHistory'] = [{'hospitalId': self.hospital, 'status': 'unable_to_respond', 'recordedAt': self.stamp}]
        self.put(state)
        response = self.read()[1]['hospital']
        self.assertEqual(response['assignedHospital']['name'], 'Care Next')
        self.assertEqual(response['latestResponse']['hospitalName'], 'Care City')
        self.assertEqual(response['routingStatus'], 'awaiting_response')
        state['assignedHospital'] = None
        self.put(state)
        self.assertEqual(self.read()[1]['hospital']['routingStatus'], 'no_hospital_accepted')
        state.update(responseHistory=[], dispatch=None, patientLocation={'status': 'unavailable'})
        self.put(state)
        self.assertEqual(self.read()[1]['hospital']['routingStatus'], 'waiting_for_location')

    def test_concurrent_hospital_change_or_late_unlink_is_denied(self):
        actual_get = self.storage.get
        for changed_path in (self.run_path, f'hospitalDemoRegistrations/{self.hospital}',
                             f'patientLinkState/{self.patient}'):
            self.put(self.state())
            link_path = f'patientLinkState/{self.patient}'
            self.put({**actual_get(link_path).data, 'phase': 'linked'}, link_path)
            counts = {}

            def racing_get(path):
                record = actual_get(path)
                counts[path] = counts.get(path, 0) + 1
                watched = self.run_path if changed_path == link_path else changed_path
                if path == watched and counts[path] == 2:
                    changed = actual_get(changed_path)
                    self.storage.commit([WriteOp(changed_path, {
                        **changed.data, **({'phase': 'unlinked'} if changed_path == link_path else {'revisionMarker': 'changed'}),
                    }, expected_version=changed.version)])
                    return actual_get(path)
                return record

            with mock.patch.object(self.storage, 'get', side_effect=racing_get):
                self.assertEqual(self.read()[0], 403)


class OwnedBindingReadTests(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        self.enrollment = mock.Mock(project_id=FCM_PROJECT_ID)
        self.enrollment._verified_uid.return_value = CARETAKER
        self.service = AuthorizedEmergencyIncidentService(self.enrollment, self.storage)
        self.installation = 'auth-enroll-synthetic-binding'
        upsert_android_device_registration(self.storage, project_id=FCM_PROJECT_ID,
            owner_uid=CARETAKER, installation_id=self.installation,
            registration_token='synthetic-registration-token-SECRET',
            android_app_id='com.example.efrps_mobile', now=datetime(2026, 11, 5, tzinfo=timezone.utc))
        self.body = {'projectId': FCM_PROJECT_ID, 'androidAppId': 'com.example.efrps_mobile',
                     'installationId': self.installation}

    def read(self, body=None):
        return self.service.handle(BINDING_READ_ACTION, id_token='synthetic-id-token',
                                   body=self.body if body is None else body)

    def test_owned_binding_read_is_whitelisted_and_read_only(self):
        before = self.storage.commit_count
        status, result = self.read()
        self.assertEqual(status, 200)
        self.assertEqual(result['registration']['bindingGeneration'], 1)
        self.assertTrue(result['registration']['active'])
        self.assertEqual(set(result['registration']), {'registrationDocId', 'bindingGeneration', 'active'})
        for secret in ('registrationToken', 'tokenFingerprint', 'synthetic-registration-token-SECRET', 'proof'):
            self.assertNotIn(secret, json.dumps(result))
        self.assertEqual(self.storage.commit_count, before)

    def test_identity_is_derived_from_verifier_and_other_owner_is_not_exposed(self):
        self.enrollment._verified_uid.return_value = 'other-synthetic-owner'
        self.assertIsNone(self.read()[1]['registration'])
        self.assertEqual(self.read(dict(self.body, ownerUid=CARETAKER))[0], 400)

    def test_lookup_for_cleanup_does_not_require_active_profile(self):
        # There is deliberately no users/profile document in this fixture.
        self.assertEqual(self.read()[0], 200)

    def test_revoked_token_is_rejected(self):
        self.enrollment._verified_uid.side_effect = RegistrationConfirmationRejected(401, 'revoked')
        self.assertEqual(self.read(), (401, {'error': 'revoked'}))

    def test_invalid_binding_configuration_or_extra_fields_are_rejected(self):
        for body in (dict(self.body, projectId='wrong-project'),
                     dict(self.body, androidAppId='other.app'),
                     dict(self.body, installationId='../unsafe'),
                     dict(self.body, registrationToken='SECRET')):
            self.assertIn(self.read(body)[0], (400, 403))


if __name__ == '__main__':
    unittest.main()
