"""Focused fake recent-incident recovery checks; no keys, providers or emulator."""

import unittest
from copy import deepcopy
from types import SimpleNamespace
from unittest.mock import Mock, patch

from ai.runtime.records.authorized_emergency_incident import (
    AuthorizedEmergencyIncidentService, RECENT_ACTION, RECENT_PATH, READ_ACTION, READ_PATH,
)
from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage, _encode_document
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.storage import StoredDocument
from ai.verification import serve_authenticated_emergency_demo as launcher
from ai.verification import verify_authenticated_emergency_demo as existing


class RecentEmergencyTests(unittest.TestCase):
    def setUp(self):
        self.fixture = existing.CaretakerHospitalReadTests()
        self.fixture.setUp()
        self.fixture.put(self.fixture.state())
        self.storage = self.fixture.storage
        self.service = self.fixture.service

    def recent(self, body=None):
        return self.service.handle(RECENT_ACTION, id_token='synthetic-token', body={} if body is None else body)

    def test_read_only_launcher_serves_selected_caretaker_history_without_enrollment(self):
        verifier = Mock()
        verifier.verify.return_value = SimpleNamespace(uid=existing.CARETAKER)
        server = Mock()
        before = self.storage.commit_count
        with (
            patch.object(launcher, 'IncidentReadOnlyServer') as listener,
            patch.object(launcher, 'EmulatorFirestoreStorage', return_value=self.storage),
            patch.object(launcher.enrollment, '_require_fresh_auth_app'),
            patch.object(launcher.enrollment, '_delete_owned_auth_app'),
            patch.object(launcher.enrollment, 'run_authenticated_enrollment') as enrollment,
            patch.object(launcher, 'load_service_account_info', return_value={}) as read_key,
            patch.object(launcher, 'service_account_readiness', return_value='ready'),
            patch.object(launcher.credentials, 'Certificate'),
            patch.object(launcher, 'ProductionFirebaseIdTokenVerifier', return_value=verifier),
            patch.dict('os.environ', {'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8280',
                                      'FIREBASE_AUTH_EMULATOR_HOST': ''}),
        ):
            listener.return_value.__enter__.return_value = server
            launcher.main(['--read-only', '--real-auth', '--auth-credentials',
                           str(launcher.enrollment._REPO_ROOT.parent / 'unused-test-auth.json'),
                           '--caretaker-uid', existing.CARETAKER])
            read_key.assert_called_once()
            enrollment.assert_not_called()
            server.serve_forever.assert_called_once()
        status, result = server.service.handle(RECENT_ACTION, id_token='synthetic-token', body={})
        self.assertEqual(status, 200)
        self.assertEqual(result['items'][0]['fallDocumentId'], existing.FALL_DOC)
        verifier.verify.return_value = SimpleNamespace(uid='other-caretaker')
        self.assertEqual(server.service.handle(RECENT_ACTION, id_token='synthetic-token', body={})[0], 403)
        self.assertEqual(self.storage.commit_count, before)
        harness = existing.EmergencyHttpTests()
        for path, auth, expected in ((RECENT_PATH, True, 200), (READ_PATH, False, 401),
                                     ('/v1/proof-of-receipt-enrollments:begin', True, 404)):
            self.assertEqual(harness.request(handler=launcher.IncidentReadOnlyHandler,
                                             path=path, auth=auth)[0], expected)

    def test_new_service_after_restart_discovers_and_reopens_current_hospital_without_writes(self):
        before = self.storage.commit_count
        status, result = self.recent()
        self.assertEqual(status, 200)
        self.assertEqual(set(result), {'schemaVersion', 'projectId', 'ownerUid', 'items'})
        self.assertEqual(len(result['items']), 1)
        item = result['items'][0]
        self.assertEqual(set(item), {'pushDispatchId', 'linkId', 'fallDocumentId', 'patientId', 'createdAt'})
        state = self.fixture.state()
        state.update(acknowledgedAt=self.fixture.stamp, dispatchedAt=self.fixture.stamp)
        self.fixture.put(state)
        reopened = AuthorizedEmergencyIncidentService(self.fixture.enrollment, self.storage)
        status, detail = reopened.handle(READ_ACTION, id_token='synthetic-token', body={
            **{key: item[key] for key in ('pushDispatchId', 'linkId', 'fallDocumentId')}, 'viewVersion': 2,
        })
        self.assertEqual(status, 200)
        self.assertEqual(detail['hospital']['dispatchedAt'], self.fixture.stamp)
        self.assertEqual(self.storage.commit_count, before + 1)  # Only the hospital fixture update.

    def test_verifier_profile_and_input_guard_before_query(self):
        with patch.object(self.storage, 'recent_emergency_alerts', wraps=self.storage.recent_emergency_alerts) as query:
            for body in ({'ownerUid': existing.CARETAKER}, {'limit': 500}, {'path': 'relationships'}, []):
                self.assertEqual(self.recent(body)[0], 400)
            self.fixture.enrollment._verified_uid.return_value = 'other-owner'
            self.assertEqual(self.recent()[0], 403)
            self.fixture.enrollment._verified_uid.return_value = existing.CARETAKER
            self.fixture.put({'role': 'caretaker', 'status': 'disabled'}, f'users/{existing.CARETAKER}')
            self.assertEqual(self.recent()[0], 403)
            query.assert_not_called()

    def test_ended_link_malformed_record_and_other_owner_are_not_listed(self):
        alert_path = existing.emergency_alert_path(existing.LINK_ID, existing.FALL_DOC)
        alert = self.storage.get(alert_path).data
        self.fixture.put({**alert, 'caretakerId': 'other-owner'}, alert_path)
        self.assertEqual(self.recent()[1]['items'], [])
        self.fixture.put({**alert, 'resolutionStatus': 'DISMISSED'}, alert_path)
        self.assertEqual(self.recent()[1]['items'], [])
        self.fixture.put(alert, alert_path)
        link_path = f'patientLinkState/{self.fixture.patient}'
        self.fixture.put({**self.storage.get(link_path).data, 'phase': 'unlinked'}, link_path)
        self.assertEqual(self.recent()[1]['items'], [])
        self.assertEqual(self.fixture.read()[0], 403)

    def test_newest_twenty_candidate_bound_and_deterministic_order(self):
        alert_path = existing.emergency_alert_path(existing.LINK_ID, existing.FALL_DOC)
        alert = self.storage.get(alert_path).data
        fall_path = f'patients/{self.fixture.patient}/fallEvents/{existing.FALL_DOC}'
        fall = self.storage.get(fall_path).data
        for index in range(25):
            record = f'recent-fixture-{index:02}'
            doc_id = document_id_for(fall['sourceNamespace'], record)
            self.fixture.put({**deepcopy(fall), 'sourceRecordKey': record, 'runtimeEventId': record},
                             f'patients/{self.fixture.patient}/fallEvents/{doc_id}')
            self.fixture.put({**alert, 'alertId': doc_id, 'fallDocumentId': doc_id,
                              'createdAt': f'2026-11-09T12:00:{index:02}.000000Z'},
                             existing.emergency_alert_path(existing.LINK_ID, doc_id))
        before = self.storage.commit_count
        result = self.recent()[1]['items']
        self.assertEqual(len(result), 20)
        self.assertEqual([item['createdAt'] for item in result],
                         [f'2026-11-09T12:00:{index:02}.000000Z' for index in range(24, 4, -1)])
        self.assertEqual(self.storage.commit_count, before)

    def test_late_unlink_after_candidate_read_is_filtered_and_open_rechecks(self):
        original_read = self.service._read
        link_path = f'patientLinkState/{self.fixture.patient}'

        def unlink_after_read(uid, body):
            result = original_read(uid, body)
            self.fixture.put({**self.storage.get(link_path).data, 'phase': 'unlinked'}, link_path)
            return result

        with patch.object(self.service, '_read', side_effect=unlink_after_read):
            self.assertEqual(self.recent()[1]['items'], [])
        self.assertEqual(self.fixture.read()[0], 403)

    def test_recent_route_requires_bearer_and_is_not_on_older_listener(self):
        harness = existing.EmergencyHttpTests()
        status, service = harness.request(path=RECENT_PATH)
        self.assertEqual(status, 200)
        service.handle.assert_called_once_with(RECENT_ACTION, id_token='synthetic-token', body={})
        for args, expected in (({'auth': False}, 401), ({'method': 'GET'}, 404),
                               ({'handler': existing.AuthenticatedEnrollmentHandler}, 404)):
            status, service = harness.request(path=RECENT_PATH, **args)
            self.assertEqual(status, expected)
            service.handle.assert_not_called()

    def test_emulator_query_is_owner_filtered_bounded_and_path_checked_without_network(self):
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        path = existing.emergency_alert_path(existing.LINK_ID, existing.FALL_DOC)
        doc = self.storage.get(path)
        resource = 'projects/demo-efrps-accounts/databases/(default)/documents/'
        response = [{'document': {'name': resource + path, 'updateTime': 'synthetic-version', **_encode_document(doc.data)}}]
        with patch.object(adapter, '_request', return_value=(200, response)) as request:
            items = adapter.recent_emergency_alerts(existing.CARETAKER)
            self.assertEqual(items, [(path, StoredDocument(doc.data, 'synthetic-version'))])
            args, kwargs = request.call_args
            self.assertEqual(args, ('POST', adapter._base + ':runQuery'))
            query = kwargs['body']['structuredQuery']
            self.assertEqual(query['limit'], 20)
            self.assertEqual(query['from'], [{'collectionId': 'emergencyAlerts', 'allDescendants': True}])
            self.assertEqual(query['where']['fieldFilter']['value'], {'stringValue': existing.CARETAKER})
            self.assertEqual(query['where']['fieldFilter']['field'], {'fieldPath': 'caretakerId'})
            response[0]['document']['name'] = resource + 'other/private'
            with self.assertRaises(ValueError):
                adapter.recent_emergency_alerts(existing.CARETAKER)


if __name__ == '__main__':
    unittest.main()
