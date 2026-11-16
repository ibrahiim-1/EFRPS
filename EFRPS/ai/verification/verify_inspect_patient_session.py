"""Focused read-only selector and actual Windows CMD export checks. No emulator."""

import io
import os
import shutil
import subprocess
import unittest
from contextlib import redirect_stdout, redirect_stderr
from copy import deepcopy
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

from ai.runtime.records.storage import StoredDocument
from ai.runtime.records.usb_monitoring_session import sensor_path, reserved_incident
from ai.verification.inspect_patient_session import inspect_current, main

P, C, RUN, FALL = 'patient-fixture', 'caretaker-fixture', 'a' * 32, 'b' * 64
REQUEST = 'applink_' + 'c' * 32
LINK = 'rel_' + REQUEST
NOW = datetime(2026, 11, 12, 18, tzinfo=timezone.utc)
JOB = f'patientSessionPreparations/{P}'
BINDING = f'patientMonitoringBindings/{P}'
CASE = f'hospitalDemoRuns/{RUN}'


class ReadOnlyStorage:
    def __init__(self):
        self.docs = {
            f'users/{P}': {'role': 'patient', 'status': 'active', 'displayName': 'DO-NOT-PRINT'},
            f'users/{C}': {'role': 'caretaker', 'status': 'active'},
            f'patientLinkState/{P}': {'patientId': P, 'phase': 'linked', 'activeLinkId': LINK,
                                     'activeCaretakerId': C},
            f'relationships/{LINK}': {'linkId': LINK, 'patientId': P, 'caretakerId': C,
                                     'status': 'active', 'sourceLinkRequestId': REQUEST},
            f'linkRequests/{REQUEST}': {'requestId': REQUEST, 'patientId': P, 'caretakerId': C, 'status': 'accepted'},
            JOB: {'schemaVersion': 1, 'ownerUid': P, 'caretakerUid': C, 'runId': RUN, 'linkId': LINK,
                  'status': 'ready', 'delivery': 'fake', 'eventSource': 'recorded_sisfall',
                  'workerCheckedAt': '2026-11-12T17:59:59.000000Z'},
            BINDING: {'schemaVersion': 1, 'ownerUid': P, 'runId': RUN, 'linkId': LINK, 'active': True},
            CASE: {'runId': RUN, 'patientId': P, 'patientAccountUid': P, 'sourceLinkId': LINK,
                   'fallDocumentId': FALL, 'appPrepared': True, 'monitoring': {'status': 'triggered'}},
        }
        self.reads = []

    def get(self, path):
        self.reads.append(path)
        data = self.docs.get(path)
        return None if data is None else StoredDocument(deepcopy(data), 'version-1')

    def commit(self, _ops):
        raise AssertionError('Inspection must never write')


class CurrentSessionInspectionTests(unittest.TestCase):
    def setUp(self):
        self.no_network = patch('socket.socket', side_effect=AssertionError('No network in focused checks'))
        self.no_network.start()
        self.addCleanup(self.no_network.stop)

    def test_ble_usb_current_reservation_release_and_authority_are_read_only(self):
        for source in ('ble_sensor', 'usb_sensor'):
            storage = ReadOnlyStorage()
            storage.docs[JOB]['eventSource'] = source
            path = sensor_path(source, RUN)
            storage.docs[path] = {'schemaVersion': 1, 'ownerUid': P, 'runId': RUN, 'linkId': LINK,
                                  'state': 'streaming', 'monitoring': {'status': 'ready'}}
            case = storage.docs.pop(CASE)
            before = deepcopy(storage.docs)
            result = inspect_current(storage, P, now=NOW)
            self.assertEqual(result['incidentId'], reserved_incident(RUN))
            self.assertFalse(result['incidentPublished'])
            self.assertEqual(result['monitoringStatus'], 'ready')
            self.assertEqual(storage.docs, before)
            output = io.StringIO()
            with redirect_stdout(output):
                self.assertEqual(main(['--patient-uid', P, '--run-id-only'], environ={
                    'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8280'}, storage_factory=lambda **_: storage), 0)
            self.assertEqual(output.getvalue(), RUN+'\n')
            for change in (lambda d:d[path].update(ownerUid='wrong'), lambda d:d[path].update(state='failed'),
                           lambda d:d[path].update(linkId='wrong'), lambda d:d[JOB].update(delivery='live'),
                           lambda d:d[BINDING].update(active=False),
                           lambda d:d[f'linkRequests/{REQUEST}'].update(status='rejected')):
                storage.docs = deepcopy(before)
                change(storage.docs)
                with self.assertRaises(ValueError): inspect_current(storage, P, now=NOW)
            storage.docs = deepcopy(before)
            storage.docs[CASE] = {**case, 'fallDocumentId': reserved_incident(RUN)}
            with self.assertRaisesRegex(ValueError, 'sensor_mismatch'): inspect_current(storage, P, now=NOW)
            storage.docs[path]['state'] = 'released'
            result = inspect_current(storage, P, now=NOW)
            self.assertTrue(result['incidentPublished'])
            self.assertEqual(result['sessionState'], 'released')
            original = storage.get
            reads = []
            def changing(key):
                doc = original(key)
                if key == path:
                    reads.append(key)
                    if len(reads)>1: return StoredDocument(doc.data, 'changed')
                return doc
            storage.get = changing
            with self.assertRaisesRegex(ValueError, 'session_changed'):inspect_current(storage, P, now=NOW)

    def test_exact_current_selection_is_read_only_and_stale_worker_is_labeled_not_authorized(self):
        storage = ReadOnlyStorage()
        before = deepcopy(storage.docs)
        result = inspect_current(storage, P, now=NOW)
        self.assertEqual(result, {'runId': RUN, 'incidentId': FALL, 'eventSource': 'recorded_sisfall',
                                  'delivery': 'fake', 'workerFresh': True})
        self.assertEqual(storage.docs, before)
        self.assertFalse(inspect_current(storage, P, now=NOW + timedelta(seconds=20))['workerFresh'])
        del storage.docs[JOB]['eventSource']
        self.assertEqual(inspect_current(storage, P, now=NOW)['eventSource'], 'manual_synthetic')

    def test_pending_mismatched_or_revoked_state_never_returns_an_old_selector(self):
        changes = (
            lambda d: d[JOB].update(status='queued'),
            lambda d: d[JOB].update(status='preparing'),
            lambda d: d[JOB].update(status='failed'),
            lambda d: d.pop(JOB),
            lambda d: d[JOB].update(ownerUid='someone-else'),
            lambda d: d[JOB].update(runId='bad&DO-NOT-PRINT'),
            lambda d: d[JOB].update(delivery='live'),  # Recorded/live is invalid.
            lambda d: d[BINDING].update(runId='d' * 32),
            lambda d: d[BINDING].update(active=1),
            lambda d: d[CASE].update(patientAccountUid='someone-else'),
            lambda d: d[CASE].update(sourceLinkId='new-link'),
            lambda d: d[CASE].update(fallDocumentId='bad&DO-NOT-PRINT'),
            lambda d: d[f'linkRequests/{REQUEST}'].update(status='rejected'),
        )
        for change in changes:
            with self.subTest(change=change):
                storage = ReadOnlyStorage()
                change(storage.docs)
                out, error = io.StringIO(), io.StringIO()
                with redirect_stdout(out), redirect_stderr(error):
                    code = main(['--patient-uid', P, '--run-id-only'], environ={
                        'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8280'}, storage_factory=lambda **_: storage)
                self.assertEqual(code, 2)
                self.assertEqual(out.getvalue(), '')
                self.assertNotIn('DO-NOT-PRINT', error.getvalue())

    def test_changed_binding_version_during_read_refuses_selection(self):
        storage = ReadOnlyStorage()
        original = storage.get
        count = 0
        def changing(path):
            nonlocal count
            result = original(path)
            if path == BINDING:
                count += 1
                if count > 1:
                    return StoredDocument(result.data, 'changed-version')
            return result
        storage.get = changing
        with self.assertRaisesRegex(ValueError, 'session_changed_read_again'):
            inspect_current(storage, P, now=NOW)

    def test_cli_emits_one_safe_run_and_rejects_remote_hosts_before_storage_creation(self):
        storage = ReadOnlyStorage()
        out = io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(main(['--patient-uid', P, '--run-id-only'], environ={
                'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8280'}, storage_factory=lambda **_: storage), 0)
        self.assertEqual(out.getvalue(), RUN + '\n')
        factory = Mock(side_effect=AssertionError('Storage must not be created'))
        for env in ({}, {'FIRESTORE_EMULATOR_HOST': 'https://firestore.googleapis.com'},
                    {'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8270'},
                    {'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8280', 'FIREBASE_AUTH_EMULATOR_HOST': 'localhost:9099'}):
            with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
                self.assertEqual(main(['--patient-uid', P], environ=env, storage_factory=factory), 2)
        factory.assert_not_called()
        out, error = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(error):
            self.assertEqual(main(['--patient-uid', P], environ={'FIRESTORE_EMULATOR_HOST': '127.0.0.1:8280'},
                                  storage_factory=Mock(side_effect=RuntimeError('DO-NOT-PRINT'))), 2)
        self.assertEqual(out.getvalue(), '')
        self.assertEqual(error.getvalue(), 'FAIL session_inspection_failed\n')

    @unittest.skipUnless(os.name == 'nt', 'Actual Windows CMD check')
    def test_cmd_helper_exports_to_caller_and_clears_stale_selection_on_failure(self):
        source = Path(__file__).resolve().parents[2] / 'scripts/set_current_patient_run.cmd'
        with TemporaryDirectory(prefix='efrps cmd lookup ') as temp:
            root = Path(temp)
            (root / 'scripts').mkdir()
            helper = root / 'scripts/set_current_patient_run.cmd'
            shutil.copyfile(source, helper)
            fake_python = root / 'fake python.cmd'
            fake_python.write_text('@echo off\nif "%EFRPS_TEST_FAIL%"=="1" (\n echo FAIL synthetic_lookup_failed 1>&2\n exit /b 2\n)\necho ' + RUN + '\n', encoding='ascii')
            for fail in (False, True):
                env = {**os.environ, 'EFRPS_PYTHON': str(fake_python), 'EFRPS_PATIENT_UID': P,
                       'EFRPS_SHARED_RUN': 'stale-run', 'EFRPS_TEST_FAIL': '1' if fail else '0'}
                command = (f'cmd.exe /d /v:on /s /c "call "{helper}" & echo STATUS=!errorlevel! & '
                           'if defined EFRPS_SHARED_RUN (echo RESULT=!EFRPS_SHARED_RUN!) else (echo RESULT=)"')
                result = subprocess.run(command,
                    cwd=root, env=env, capture_output=True, text=True, timeout=15)
                self.assertIn('STATUS=2' if fail else 'STATUS=0', result.stdout, result.stderr)
                self.assertIn('RESULT=\n' if fail else 'RESULT=' + RUN, result.stdout)
                self.assertNotIn('stale-run', result.stdout)


if __name__ == '__main__':
    unittest.main()
