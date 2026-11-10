"""Focused fake identity/role/binding/transaction tests, without real Auth or sends."""

import unittest
from datetime import datetime, timezone
from types import SimpleNamespace
from unittest.mock import Mock, patch

from ai.runtime.records.authenticated_hospital_access import AuthenticatedHospitalAccess
from ai.runtime.records.hospital_demo_workflow import HospitalDemoWorkflow
from ai.runtime.records.fall_response import workflow_projection_path, OUTCOME_APPLIED, PROJECTION_SCHEMA_VERSION, PROJECTION_STATUS_COMPLETED
from ai.runtime.records.production_auth_verifier import ProductionAuthRejected, VerifiedFirebaseIdentity
from ai.verification import verify_authenticated_emergency_demo as fixtures
from ai.verification.serve_authenticated_hospital import HospitalAccessHandler, PATH, parse_args


class AuthenticatedHospitalTests(unittest.TestCase):
    def setUp(self):
        self.fixture = fixtures.CaretakerHospitalReadTests()
        self.fixture.setUp()
        self.storage = self.fixture.storage
        self.run = self.fixture.run
        self.clock = lambda: datetime(2026, 11, 9, 9, 59, tzinfo=timezone.utc)
        self.a, self.b = self.fixture.hospital, self.fixture.next_hospital
        self.fixture.put(self.fixture.state())
        self.fixture.put({'schemaVersion': PROJECTION_SCHEMA_VERSION, 'status': PROJECTION_STATUS_COMPLETED,
                          'patientId': self.fixture.patient, 'fallDocumentId': fixtures.FALL_DOC,
                          'action': 'CALL_FOR_HELP', 'outcome': OUTCOME_APPLIED,
                          'clinicalResolvedAt': fixtures.CLINICAL_RESOLVED, 'updatedAt': self.fixture.stamp},
                         workflow_projection_path(self.fixture.patient, fixtures.FALL_DOC))
        self.pending = 'hreg-review-pending'
        for hospital, latitude in ((self.a, 33.71), (self.b, 33.73), (self.pending, 33.75)):
            self.fixture.put({'name': hospital, 'email': 'office@example.invalid', 'contact': 'synthetic',
                              'address': 'Synthetic street', 'latitude': latitude, 'longitude': 73.05,
                              'status': 'pending' if hospital == self.pending else 'approved',
                              'active': hospital != self.pending}, f'hospitalDemoRegistrations/{hospital}')
        for uid, role, hospital in (('hospital-a', 'hospital', self.a), ('hospital-b', 'hospital', self.b),
                                    ('admin-account', 'admin', None), ('caretaker-account', 'caretaker', None)):
            self.fixture.put({'role': role, 'status': 'active'}, f'users/{uid}')
            if hospital:
                self.fixture.put({'schemaVersion': 1, 'ownerUid': uid, 'hospitalId': hospital, 'active': True},
                                 f'hospitalAccountBindings/{uid}')
        self.verifier = Mock()

        def verify(token):
            if token == 'revoked':
                raise ProductionAuthRejected('revoked')
            return VerifiedFirebaseIdentity(uid=token)

        self.verifier.verify.side_effect = verify
        self.service = AuthenticatedHospitalAccess(self.storage, self.verifier, self.run,
                                                   clock=self.clock, shared_emergency=True)

    def request(self, uid='hospital-a', action='view', **fields):
        return self.service.handle(uid, {'action': action, **({'runId': self.run} if action not in ('view', 'session') else {}), **fields})

    def test_verified_binding_controls_access_and_spoofed_actor_is_rejected(self):
        status, body = self.request()
        self.assertEqual(status, 200)
        self.assertEqual(body['ownerUid'], 'hospital-a')
        self.assertEqual(body['hospitalId'], self.a)
        self.assertEqual(body['result']['incidentId'], fixtures.FALL_DOC)
        self.assertIn('patientLocation', body['result'])
        self.assertEqual([item['id'] for item in body['result']['hospitalOptions']], [self.a])
        self.assertEqual(self.request('hospital-b')[0], 403)
        before = self.storage.commit_count
        for fields in ({'actor': 'admin'}, {'hospital': self.b}, {'ownerUid': 'admin-account'}):
            self.assertEqual(self.request(**fields)[0], 400)
        self.assertEqual(self.request('caretaker-account')[0], 403)
        self.assertEqual(self.request('revoked')[0], 401)
        self.assertEqual(self.storage.commit_count, before)

    def test_only_admin_can_review_or_change_directory_and_cannot_report_hospital_response(self):
        self.assertEqual(self.request(action='registrations')[0], 403)
        self.assertEqual(self.request(action='review', hospital=self.pending, value='approved')[0], 403)
        self.assertEqual(self.request('admin-account', 'acknowledge')[0], 403)
        self.assertEqual(self.request('admin-account', 'review', hospital=self.pending, value='approved')[0], 200)
        self.assertTrue(self.storage.get(f'hospitalDemoRegistrations/{self.pending}').data['active'])
        self.assertEqual(self.request('admin-account', 'availability', hospital=self.pending, value='inactive')[0], 200)
        self.assertEqual(self.request('admin-account', 'assign', hospital=self.a)[0], 400)

    def test_handoff_and_dispatch_preserve_incident_and_old_hospital_loses_access(self):
        self.assertEqual(self.request(action='acknowledge')[0], 200)
        self.assertEqual(self.request(action='prepare')[0], 200)
        status, receipt = self.request(action='unable_to_respond')
        self.assertEqual(status, 200)
        self.assertEqual(receipt['result']['recordedResponse']['hospitalId'], self.a)
        self.assertNotIn('patientLocation', receipt['result'])
        self.assertIsNone(receipt['result']['assignedHospital'])
        self.assertEqual(self.request()[0], 403)
        self.assertEqual(self.request('hospital-b', 'acknowledge')[0], 200)
        status, dispatched = self.request('hospital-b', 'ambulance_dispatched')
        self.assertEqual(status, 200)
        self.assertEqual(dispatched['result']['incidentId'], fixtures.FALL_DOC)
        self.assertTrue(dispatched['result']['dispatchedAt'])
        self.assertEqual(self.request('hospital-b', 'ambulance_dispatched')[1]['result']['dispatchedAt'],
                         dispatched['result']['dispatchedAt'])

    def test_missing_disabled_or_cross_owner_binding_denies(self):
        path = 'hospitalAccountBindings/hospital-a'
        original = self.storage.get(path).data
        for changed in ({'active': False}, {'ownerUid': 'hospital-b'}, {'hospitalId': '../unsafe'}, {'schemaVersion': True}):
            self.fixture.put({**original, **changed}, path)
            self.assertEqual(self.request(action='session')[0], 403)
        self.fixture.put(original, path)
        self.fixture.put({'role': 'hospital', 'status': 'disabled'}, 'users/hospital-a')
        self.assertEqual(self.request()[0], 403)

    def test_role_revocation_racing_with_response_cannot_commit(self):
        def revoke(_ops):
            self.storage.fail_before_commit = None
            self.fixture.put({'role': 'caretaker', 'status': 'active'}, 'users/hospital-a')
        self.storage.fail_before_commit = revoke
        self.assertEqual(self.request(action='acknowledge')[0], 403)
        self.assertIsNone(self.storage.get(self.fixture.run_path).data['acknowledgedAt'])

    def test_late_binding_change_discards_read_result(self):
        original = HospitalDemoWorkflow.execute
        def changed(workflow, **fields):
            result = original(workflow, **fields)
            path = 'hospitalAccountBindings/hospital-a'
            self.fixture.put({**self.storage.get(path).data, 'active': False}, path)
            return result
        with patch.object(HospitalDemoWorkflow, 'execute', changed):
            self.assertEqual(self.request()[0], 403)

    def test_admin_revocation_racing_with_approval_cannot_commit(self):
        def revoke(_ops):
            self.storage.fail_before_commit = None
            self.fixture.put({'role': 'caretaker', 'status': 'active'}, 'users/admin-account')
        self.storage.fail_before_commit = revoke
        self.assertEqual(self.request('admin-account', 'review', hospital=self.pending, value='approved')[0], 403)
        self.assertEqual(self.storage.get(f'hospitalDemoRegistrations/{self.pending}').data['status'], 'pending')

    def test_authority_guards_preserve_profile_metadata_and_emit_masked_preconditions(self):
        from ai.runtime.records.storage import WriteOp
        from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
        path = 'users/hospital-a'
        original = {**self.storage.get(path).data, 'createdAt': {'syntheticTypedMetadata': 'preserve'}}
        self.fixture.put(original, path)
        self.assertEqual(self.request(action='acknowledge')[0], 200)
        self.assertEqual(self.storage.get(path).data, original)
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        op = WriteOp(path, {'role': 'hospital', 'status': 'active'}, expected_version='synthetic-version',
                     merge_fields=('role', 'status'))
        with patch.object(adapter, '_request', return_value=(200, {})) as request:
            adapter.commit([op])
            wire = request.call_args.kwargs['body']['writes'][0]
            self.assertEqual(wire['updateMask'], {'fieldPaths': ['role', 'status']})
            self.assertEqual(wire['currentDocument'], {'updateTime': 'synthetic-version'})
            self.assertNotIn('createdAt', wire['update']['fields'])

    def test_http_bearer_guard_and_no_legacy_route(self):
        from contextlib import redirect_stdout, redirect_stderr
        import io
        from ai.verification.verify_authenticated_enrollment_launcher import _MemorySocket
        for path, auth, method, expected in ((PATH, True, 'POST', 200), (PATH, False, 'POST', 401),
                                            ('/v1/hospital-demo', True, 'POST', 404), (PATH, True, 'GET', 404)):
            service = Mock()
            service.handle.return_value = (200, {'ok': True})
            body = '{"action":"session"}'
            header = 'Authorization: Bearer synthetic-token\r\n' if auth else ''
            request = (f'{method} {path} HTTP/1.1\r\nHost: localhost\r\n{header}'
                       f'Content-Type: application/json\r\nContent-Length: {len(body)}\r\n\r\n{body}')
            sock = _MemorySocket(request.encode())
            output = io.StringIO()
            with redirect_stdout(output), redirect_stderr(output):
                HospitalAccessHandler(sock, ('127.0.0.1', 123), SimpleNamespace(service=service))
            self.assertEqual(int(bytes(sock.output).split(b' ')[1]), expected)
            self.assertEqual(output.getvalue(), '')
            if expected == 200:
                service.handle.assert_called_once_with('synthetic-token', {'action': 'session'})
            else:
                service.handle.assert_not_called()

    def test_launcher_requires_explicit_auth_external_path_and_run(self):
        args = ['--real-auth', '--shared-run', '--auth-credentials', r'C:\outside\auth-reader.json', '--run', self.run]
        plan = parse_args(args)
        self.assertTrue(plan.shared)
        self.assertEqual(plan.run, self.run)
        for invalid in (args[1:], [*args, '--fcm-credentials', r'C:\outside\fcm.json']):
            with self.assertRaises(Exception):
                parse_args(invalid)

    def test_fixture_setup_is_missing_only_and_cannot_overwrite_existing_authority(self):
        from ai.verification.setup_hospital_access_profile import create_missing_access_fixture, list_access_hospitals
        self.assertTrue(all(set(item) == {'id', 'name', 'status', 'active'} for item in list_access_hospitals(self.storage)))
        before = self.storage.commit_count
        self.assertEqual(create_missing_access_fixture(self.storage, 'hospital-a', 'hospital', self.a), 'left_existing')
        self.assertEqual(self.storage.commit_count, before)
        with self.assertRaises(Exception):
            create_missing_access_fixture(self.storage, 'hospital-a', 'admin')
        with self.assertRaises(Exception):
            create_missing_access_fixture(self.storage, 'hospital-a', 'hospital', self.b)
        self.assertEqual(self.storage.commit_count, before)
        self.assertEqual(create_missing_access_fixture(self.storage, 'new-hospital', 'hospital', self.b), 'created_missing')
        self.assertEqual(self.storage.get('hospitalAccountBindings/new-hospital').data['hospitalId'], self.b)

    def inbox_service(self):
        return AuthenticatedHospitalAccess(self.storage, self.verifier, None, clock=self.clock)

    def test_inbox_filters_multiple_cases_and_open_rechecks_assignment(self):
        import json
        second = 'd' * 32
        for path, data in self.storage.snapshot().items():
            if path.startswith(f'patients/{self.fixture.patient}/') or path == self.fixture.run_path:
                self.fixture.put(json.loads(json.dumps(data).replace(self.run, second)), path.replace(self.run, second))
        service = self.inbox_service()
        status, reply = service.handle('hospital-a', {'action': 'cases'})
        self.assertEqual(status, 200)
        self.assertEqual({row['runId'] for row in reply['result']['cases']}, {self.run, second})
        self.assertNotIn('patientLocation', str(reply['result']))
        self.assertEqual(service.handle('hospital-b', {'action': 'cases'})[1]['result']['cases'], [])
        self.assertEqual(service.handle('hospital-a', {'action': 'view_case', 'runId': second})[0], 200)
        self.fixture.put({**self.storage.get(self.fixture.run_path).data, 'assignedHospital': self.b})
        self.assertEqual(service.handle('hospital-a', {'action': 'view_case', 'runId': self.run})[0], 403)
        self.assertEqual(service.handle('hospital-a', {'action': 'acknowledge', 'runId': self.run})[0], 403)
        self.assertEqual(service.handle('hospital-b', {'action': 'view_case', 'runId': self.run})[0], 200)
        self.assertEqual(service.handle('hospital-a', {'action': 'view_case', 'runId': '../unsafe'})[0], 400)

    def test_inbox_discards_assignment_and_binding_changes_during_read(self):
        original = HospitalDemoWorkflow.execute
        def reassign(workflow, **fields):
            result = original(workflow, **fields)
            self.fixture.put({**self.storage.get(self.fixture.run_path).data, 'assignedHospital': self.b})
            return result
        service = self.inbox_service()
        with patch.object(HospitalDemoWorkflow, 'execute', reassign):
            self.assertEqual(service.handle('hospital-a', {'action': 'cases'})[1]['result']['cases'], [])
        self.fixture.put(self.fixture.state())
        def revoke(workflow, **fields):
            result = original(workflow, **fields)
            path = 'hospitalAccountBindings/hospital-a'
            self.fixture.put({**self.storage.get(path).data, 'active': False}, path)
            return result
        with patch.object(HospitalDemoWorkflow, 'execute', revoke):
            self.assertEqual(service.handle('hospital-a', {'action': 'cases'})[0], 403)

    def test_all_run_directory_is_admin_only_and_guarded_without_selected_case(self):
        service = self.inbox_service()
        self.assertTrue(service.handle('admin-account', {'action': 'session'})[1]['result']['caseDiscovery'])
        review = {'action': 'review', 'hospital': self.pending, 'value': 'approved'}
        self.assertEqual(service.handle('hospital-a', review)[0], 403)
        def revoke(_ops):
            self.storage.fail_before_commit = None
            self.fixture.put({'role': 'hospital', 'status': 'active'}, 'users/admin-account')
        self.storage.fail_before_commit = revoke
        self.assertEqual(service.handle('admin-account', review)[0], 403)
        self.assertEqual(self.storage.get(f'hospitalDemoRegistrations/{self.pending}').data['status'], 'pending')
        self.fixture.put({'role': 'admin', 'status': 'active'}, 'users/admin-account')
        self.assertEqual(service.handle('admin-account', review)[0], 200)
        self.assertEqual(service.handle('admin-account', {'action': 'registrations'})[0], 200)

    def test_hospital_query_is_bounded_and_filters_binding_on_wire(self):
        from ai.runtime.records.emulator_storage import EmulatorFirestoreStorage
        adapter = EmulatorFirestoreStorage(project_id='demo-efrps-accounts', emulator_host='127.0.0.1:8280')
        with patch.object(adapter, '_request', return_value=(200, [])) as request:
            self.assertEqual(adapter.hospital_run_candidates(self.a), [])
            query = request.call_args.kwargs['body']['structuredQuery']
            self.assertEqual(query['limit'], 20)
            self.assertEqual(query['from'], [{'collectionId': 'hospitalDemoRuns'}])
            self.assertEqual(query['where']['fieldFilter']['value'], {'stringValue': self.a})
            self.assertEqual(query['orderBy'][0], {'field': {'fieldPath': 'dispatchedAt'}, 'direction': 'ASCENDING'})
            adapter.hospital_run_candidates(None)
            self.assertNotIn('where', request.call_args.kwargs['body']['structuredQuery'])
        for index in range(25):
            run = f'{index:032x}'
            self.fixture.put({'assignedHospital': self.a, 'dispatchedAt': None if index == 0 else '2026-11-09T10:00:00Z'},
                             f'hospitalDemoRuns/{run}')
        candidates = self.storage.hospital_run_candidates(self.a)
        self.assertEqual(len(candidates), 20)
        self.assertIsNone(candidates[0][1].data['dispatchedAt'])
        self.assertTrue(all(doc.data['assignedHospital'] == self.a for _, doc in candidates))

    def test_all_runs_launcher_is_explicit_and_rejects_namespace_or_run_overrides(self):
        args = ['--real-auth', '--all-runs', '--auth-credentials', r'C:\outside\auth-reader.json']
        self.assertIsNone(parse_args(args).run)
        for extra in (['--shared-run'], ['--run', self.run], ['--all-runs']):
            with self.assertRaises(Exception):
                parse_args([*args, *extra])


if __name__ == '__main__':
    unittest.main()
