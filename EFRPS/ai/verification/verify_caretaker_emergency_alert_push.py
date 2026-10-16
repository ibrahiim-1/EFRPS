"""Slice A caretaker emergency alert push checks (in-memory; fake transport).

Simulated persistence / restart evidence only — **not** real Firestore
durability or FCM proof.

Run from ``EFRPS/``:

  python -m ai.verification.verify_caretaker_emergency_alert_push
"""

from __future__ import annotations

import sys
import unittest
from copy import deepcopy
from datetime import datetime, timedelta, timezone
from pathlib import Path
from tempfile import TemporaryDirectory

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from ai.runtime.records.caretaker_emergency_alerts import (
    ALERT_STATUS_CREATED,
    ALERT_STATUS_SKIPPED_NON_EMERGENCY,
    build_emergency_alert_payload,
    create_or_confirm_emergency_alert,
    emergency_alert_path,
    format_alert_created_at,
)
from ai.runtime.records.caretaker_emergency_alert_push import (
    ANDROID_APPLICATION_ID,
    EXCLUDE_CAP_EXCEEDED,
    GENERIC_NOTIFICATION_BODY,
    GENERIC_NOTIFICATION_TITLE,
    PLAN_STATUS_COMPLETED,
    PLAN_STATUS_COMPLETED_PARTIAL,
    PLAN_STATUS_FAILED,
    PLAN_STATUS_OPEN,
    PLAN_STATUS_SKIPPED_NO_REGISTRATION,
    TARGET_ACCEPTED,
    TARGET_ACCESS_REVOKED,
    TARGET_CLAIMED,
    TARGET_EXPIRED,
    TARGET_FAILED_PERMANENT,
    TARGET_FAILED_RETRYABLE,
    TARGET_REGISTRATION_INVALID,
    TEST_ONLY_PUSH_DISPATCH_POLICY,
    TRANSPORT_ACCEPTED,
    TRANSPORT_MALFORMED,
    TRANSPORT_RATE_LIMITED,
    TRANSPORT_TRANSIENT,
    TRANSPORT_UNCERTAIN,
    TRANSPORT_UNREGISTERED,
    CreatedAlertCandidate,
    FakePushTransport,
    FakeTransportResult,
    advance_push_target,
    device_registration_path,
    ensure_push_dispatch_plan,
    list_created_alert_candidates_from_state_dir,
    push_dispatch_document_id,
    push_dispatch_path,
    push_target_document_id,
    push_target_path,
    registration_document_id,
    require_push_dispatch_policy,
    run_push_dispatch_sweep,
    token_fingerprint,
    token_ownership_path,
    upsert_android_device_registration,
    validate_push_dispatch_plan_document,
    verify_matching_stored_alert,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.fall_response import (
    JOURNAL_COMPLETED,
    OUTCOME_APPLIED,
    FixedClock,
    PublicationJournal,
    PublicationJournalStore,
)
from ai.runtime.records.identity import document_id_for
from ai.runtime.records.storage import InMemoryRecordStorage, PreconditionFailed, WriteOp

PROJECT = 'demo-efrps-accounts'
PATIENT = 'push_patient_1'
CARETAKER = 'push_caretaker_1'
LINK_ID = 'rel_push_1'
INSTALL = 'install_push'
EPOCH = 'epoch_push_1'
NAMESPACE = f'{INSTALL}:{EPOCH}'
RUNTIME_EVENT = 'PFE_PUSH_1'
FALL_DOC = document_id_for(NAMESPACE, RUNTIME_EVENT)
ALERT_CREATED = datetime(2026, 10, 16, 12, 0, 0, tzinfo=timezone.utc)
ALERT_CREATED_TEXT = format_alert_created_at(ALERT_CREATED)
CLINICAL_RESOLVED = '2026-03-02T10:00:05.995000'
SWEEP_T0 = datetime(2026, 10, 16, 12, 0, 5, tzinfo=timezone.utc)


def _seed_profiles(
    storage: InMemoryRecordStorage,
    *,
    patient_id: str = PATIENT,
    caretaker_id: str = CARETAKER,
    patient_status: str = 'active',
    caretaker_status: str = 'active',
) -> None:
    if storage.get(f'users/{patient_id}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'users/{patient_id}',
                    data={
                        'displayName': 'Push Patient',
                        'email': f'{patient_id}@efrps.local',
                        'role': 'patient',
                        'status': patient_status,
                    },
                    require_absent=True,
                )
            ]
        )
    if storage.get(f'users/{caretaker_id}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'users/{caretaker_id}',
                    data={
                        'displayName': 'Push Care',
                        'email': f'{caretaker_id}@efrps.local',
                        'role': 'caretaker',
                        'status': caretaker_status,
                    },
                    require_absent=True,
                )
            ]
        )


def _seed_link(
    storage: InMemoryRecordStorage,
    *,
    patient_id: str = PATIENT,
    caretaker_id: str = CARETAKER,
    link_id: str = LINK_ID,
    phase: str = 'linked',
    rel_status: str = 'active',
) -> None:
    if storage.get(f'relationships/{link_id}') is None:
        storage.commit(
            [
                WriteOp(
                    path=f'relationships/{link_id}',
                    data={
                        'linkId': link_id,
                        'patientId': patient_id,
                        'caretakerId': caretaker_id,
                        'status': rel_status,
                        'sourceLinkRequestId': f'lr_{link_id}',
                    },
                    require_absent=True,
                )
            ]
        )
    state_path = f'patientLinkState/{patient_id}'
    state = {
        'patientId': patient_id,
        'phase': phase,
        'activeLinkId': link_id,
        'activeCaretakerId': caretaker_id,
        'pendingLinkRequestId': None,
        'pendingUnlinkRequestId': None,
    }
    existing = storage.get(state_path)
    if existing is None:
        storage.commit([WriteOp(path=state_path, data=state, require_absent=True)])
    else:
        storage.commit(
            [WriteOp(path=state_path, data=state, expected_version=existing.version)]
        )


def _publish_created_alert(
    storage: InMemoryRecordStorage,
    *,
    fall_document_id: str = FALL_DOC,
    link_id: str = LINK_ID,
    caretaker_id: str = CARETAKER,
    patient_id: str = PATIENT,
    action: str = 'CALL_FOR_HELP',
    created_at: str = ALERT_CREATED_TEXT,
) -> None:
    payload = build_emergency_alert_payload(
        patient_id=patient_id,
        fall_document_id=fall_document_id,
        caretaker_id=caretaker_id,
        link_id=link_id,
        action=action,
        clinical_resolved_at=CLINICAL_RESOLVED,
        created_at=created_at,
    )
    create_or_confirm_emergency_alert(storage, payload=payload)


def _candidate(
    *,
    fall_document_id: str = FALL_DOC,
    link_id: str = LINK_ID,
    caretaker_id: str = CARETAKER,
    patient_id: str = PATIENT,
    created_at: str = ALERT_CREATED_TEXT,
    status: str = ALERT_STATUS_CREATED,
    alerts_published: bool = True,
) -> CreatedAlertCandidate:
    return CreatedAlertCandidate(
        patient_id=patient_id,
        fall_document_id=fall_document_id,
        alert_publication_status=status,
        alert_link_id=link_id,
        alert_caretaker_id=caretaker_id,
        alert_created_at=created_at,
        alerts_published=alerts_published,
    )


def _register(
    storage: InMemoryRecordStorage,
    clock: FixedClock,
    *,
    owner_uid: str = CARETAKER,
    installation_id: str,
    token: str,
) -> None:
    upsert_android_device_registration(
        storage,
        project_id=PROJECT,
        owner_uid=owner_uid,
        installation_id=installation_id,
        registration_token=token,
        android_app_id=ANDROID_APPLICATION_ID,
        now=clock.now(),
    )


def _minimal_journal(
    *,
    fall_document_id: str = FALL_DOC,
    status: str = ALERT_STATUS_CREATED,
    alerts_published: bool = True,
    link_id: str | None = LINK_ID,
    caretaker_id: str | None = CARETAKER,
    created_at: str | None = ALERT_CREATED_TEXT,
) -> PublicationJournal:
    return PublicationJournal(
        version=1,
        patient_id=PATIENT,
        fall_document_id=fall_document_id,
        action='CALL_FOR_HELP',
        winning_command_id='cmd_1',
        clinical_resolved_at=CLINICAL_RESOLVED,
        risk_document_id='risk_1',
        risk_sequence=1,
        source_namespace=NAMESPACE,
        fall_payload={'fallDocumentId': fall_document_id},
        risk_payload={'riskDocumentId': 'risk_1'},
        engine_state_after={},
        engine_version_before=0,
        engine_version_after=1,
        outcome=OUTCOME_APPLIED,
        phase=JOURNAL_COMPLETED,
        projections_published=True,
        alerts_published=alerts_published,
        alert_publication_status=status,
        alert_link_id=link_id,
        alert_caretaker_id=caretaker_id,
        alert_created_at=created_at,
    )


class PolicyTests(unittest.TestCase):
    def test_policy_required(self):
        with self.assertRaises(PublicationValidationError):
            require_push_dispatch_policy(None)

    def test_test_only_policy_labeled(self):
        policy = require_push_dispatch_policy(TEST_ONLY_PUSH_DISPATCH_POLICY)
        self.assertEqual(policy.label, 'TEST_ONLY_DEFAULTS')
        self.assertEqual(policy.ttl, timedelta(seconds=300))
        self.assertEqual(policy.max_attempts_per_target, 8)
        self.assertEqual(policy.max_registrations, 5)


class EligibilityTests(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        self.clock = FixedClock(SWEEP_T0)
        _seed_profiles(self.storage)
        _seed_link(self.storage)
        _publish_created_alert(self.storage)
        _register(
            self.storage, self.clock, installation_id='install_a', token='token-a'
        )

    def test_created_alert_plans_and_accepts(self):
        transport = FakePushTransport()
        summary = run_push_dispatch_sweep(
            storage=self.storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=self.clock,
            candidates=[_candidate()],
        )
        self.assertEqual(summary.targets_accepted, 1)
        self.assertEqual(len(transport.calls), 1)
        self.assertEqual(
            transport.calls[0].content.title, GENERIC_NOTIFICATION_TITLE
        )
        self.assertEqual(
            transport.calls[0].content.body, GENERIC_NOTIFICATION_BODY
        )
        self.assertNotIn(PATIENT, transport.calls[0].content.body)

    def test_skipped_non_emergency_not_planned(self):
        cand = _candidate(status=ALERT_STATUS_SKIPPED_NON_EMERGENCY)
        transport = FakePushTransport()
        summary = run_push_dispatch_sweep(
            storage=self.storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=self.clock,
            candidates=[cand],
        )
        self.assertEqual(summary.plans_ensured, 0)
        self.assertEqual(len(transport.calls), 0)
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        self.assertIsNone(self.storage.get(push_dispatch_path(dispatch_id)))

    def test_conflicting_alert_binding_rejected(self):
        path = emergency_alert_path(LINK_ID, FALL_DOC)
        stored = self.storage.get(path)
        assert stored is not None
        bad = dict(stored.data)
        bad['caretakerId'] = 'other_caretaker'
        self.storage.commit(
            [WriteOp(path=path, data=bad, expected_version=stored.version)]
        )
        with self.assertRaises(PublicationValidationError):
            verify_matching_stored_alert(
                self.storage,
                patient_id=PATIENT,
                fall_document_id=FALL_DOC,
                link_id=LINK_ID,
                caretaker_id=CARETAKER,
                alert_created_at=ALERT_CREATED_TEXT,
            )
        transport = FakePushTransport()
        summary = run_push_dispatch_sweep(
            storage=self.storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=self.clock,
            candidates=[_candidate()],
        )
        self.assertTrue(summary.errors)
        self.assertEqual(len(transport.calls), 0)


class SweepIdempotencyTests(unittest.TestCase):
    def test_repeated_sweep_no_duplicate_accepted_sends(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        transport = FakePushTransport()
        kwargs = dict(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        first = run_push_dispatch_sweep(**kwargs)
        second = run_push_dispatch_sweep(**kwargs)
        # Recreated dispatcher identity
        third = run_push_dispatch_sweep(
            **{**kwargs, 'claim_owner_id': 'dispatcher-2'}
        )
        self.assertEqual(first.targets_accepted, 1)
        self.assertEqual(second.targets_accepted, 0)
        self.assertEqual(third.targets_accepted, 0)
        self.assertEqual(len(transport.calls), 1)


class MultiDeviceTests(unittest.TestCase):
    def test_partial_success_and_cap_exclusion(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        # Six installs → one excluded under TEST max_registrations=5
        for i in range(6):
            _register(
                storage,
                clock,
                installation_id=f'install_{i}',
                token=f'token-{i}',
            )
        transport = FakePushTransport()
        # First five: accept, transient fail, accept, unregistered, accept
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/1'
            ),
            FakeTransportResult(
                kind=TRANSPORT_TRANSIENT, retry_after=timedelta(seconds=5)
            ),
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/3'
            ),
            FakeTransportResult(kind=TRANSPORT_UNREGISTERED),
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/5'
            ),
        )
        summary = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(summary.targets_accepted, 3)
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        plan = storage.get(push_dispatch_path(dispatch_id))
        assert plan is not None
        excluded = plan.data.get('excludedTargets') or []
        self.assertEqual(len(excluded), 1)
        self.assertEqual(excluded[0]['reason'], EXCLUDE_CAP_EXCEEDED)
        self.assertFalse(plan.data.get('fanOutComplete'))
        # Accepted targets stay accepted; retryable remains distinct
        statuses = []
        for tid in plan.data['lockedTargetIds']:
            t = storage.get(push_target_path(dispatch_id, tid))
            assert t is not None
            statuses.append(t.data['status'])
        self.assertEqual(statuses.count(TARGET_ACCEPTED), 3)
        self.assertIn(TARGET_FAILED_RETRYABLE, statuses)
        self.assertIn(TARGET_REGISTRATION_INVALID, statuses)
        # Successful devices must not be resent on next sweep
        calls_before = len(transport.calls)
        clock.advance(timedelta(seconds=10))
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/retry'
            )
        )
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        # Only the retryable target should send again (1 new call)
        self.assertEqual(len(transport.calls), calls_before + 1)


class ExpiryAndNoRegistrationTests(unittest.TestCase):
    def test_no_registration_is_terminal(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        self.assertEqual(plan['status'], PLAN_STATUS_SKIPPED_NO_REGISTRATION)
        # Later registration does not reopen
        _register(storage, clock, installation_id='late', token='late-token')
        transport = FakePushTransport()
        summary = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(len(transport.calls), 0)
        self.assertEqual(summary.targets_accepted, 0)
        again = storage.get(push_dispatch_path(plan['pushDispatchId']))
        assert again is not None
        self.assertEqual(
            again.data['status'], PLAN_STATUS_SKIPPED_NO_REGISTRATION
        )

    def test_expiry_from_alert_created_at_not_discovery_time(self):
        storage = InMemoryRecordStorage()
        # Discover long after alert createdAt; TTL still from alert createdAt.
        clock = FixedClock(ALERT_CREATED + timedelta(seconds=301))
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        transport = FakePushTransport()
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(len(transport.calls), 0)
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        plan = storage.get(push_dispatch_path(dispatch_id))
        assert plan is not None
        target_id = plan.data['lockedTargetIds'][0]
        target = storage.get(push_target_path(dispatch_id, target_id))
        assert target is not None
        self.assertEqual(target.data['status'], TARGET_EXPIRED)


class ClaimContentionTests(unittest.TestCase):
    def test_foreign_claim_blocks_until_lease_expires(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        transport = FakePushTransport()
        transport.enqueue(FakeTransportResult(kind=TRANSPORT_UNCERTAIN))
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='owner-a',
            clock=clock,
            candidates=[_candidate()],
        )
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        plan = storage.get(push_dispatch_path(dispatch_id)).data
        target_id = plan['lockedTargetIds'][0]
        target = storage.get(push_target_path(dispatch_id, target_id)).data
        self.assertEqual(target['status'], TARGET_CLAIMED)
        self.assertTrue(target['uncertainPending'])

        calls_before = len(transport.calls)
        # Other owner cannot steal during lease
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/steal'
            )
        )
        advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=target_id,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='owner-b',
            clock=clock,
        )
        self.assertEqual(len(transport.calls), calls_before)

        # After lease expiry, recovery may retry (duplicate accept possible)
        clock.advance(TEST_ONLY_PUSH_DISPATCH_POLICY.claim_lease)
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/recover'
            )
        )
        result = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=target_id,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='owner-b',
            clock=clock,
        )
        self.assertEqual(result.status, TARGET_ACCEPTED)
        self.assertTrue(result.transport_called)
        self.assertEqual(len(transport.calls), calls_before + 1)

    def test_stale_callback_does_not_apply(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')

        class HijackTransport:
            def __init__(self):
                self.calls = []

            def send(self, request):
                self.calls.append(request)
                # Simulate another claim winning before result apply
                path = push_target_path(
                    request.push_dispatch_id, request.target_id
                )
                stored = storage.get(path)
                assert stored is not None
                data = dict(stored.data)
                data['claimOwnerId'] = 'other-owner'
                data['claimGeneration'] = int(data['claimGeneration']) + 1
                storage.commit(
                    [
                        WriteOp(
                            path=path,
                            data=data,
                            expected_version=stored.version,
                        )
                    ]
                )
                return FakeTransportResult(
                    kind=TRANSPORT_ACCEPTED, message_name='fake/stale'
                )

        transport = HijackTransport()
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='owner-a',
            clock=clock,
            candidates=[_candidate()],
        )
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        plan = storage.get(push_dispatch_path(dispatch_id)).data
        target = storage.get(
            push_target_path(dispatch_id, plan['lockedTargetIds'][0])
        ).data
        self.assertNotEqual(target['status'], TARGET_ACCEPTED)
        self.assertEqual(target['claimOwnerId'], 'other-owner')


class UncertainRecoveryTests(unittest.TestCase):
    def test_uncertain_then_accept_on_recovery(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        transport = FakePushTransport()
        transport.enqueue(FakeTransportResult(kind=TRANSPORT_UNCERTAIN))
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='owner-a',
            clock=clock,
            candidates=[_candidate()],
        )
        clock.advance(TEST_ONLY_PUSH_DISPATCH_POLICY.claim_lease)
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/ok'
            )
        )
        summary = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='owner-a',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(summary.targets_accepted, 1)
        self.assertEqual(len(transport.calls), 2)


class RelationshipAccessTests(unittest.TestCase):
    def test_pending_unlink_still_eligible(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage, phase='pending_unlink')
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        transport = FakePushTransport()
        summary = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(summary.targets_accepted, 1)

    def test_relink_does_not_retarget_old_alert(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        # End old link and create a new relationship to same caretaker
        rel = storage.get(f'relationships/{LINK_ID}')
        assert rel is not None
        ended = dict(rel.data)
        ended['status'] = 'ended'
        storage.commit(
            [
                WriteOp(
                    path=f'relationships/{LINK_ID}',
                    data=ended,
                    expected_version=rel.version,
                )
            ]
        )
        new_link = 'rel_push_2'
        _seed_link(storage, link_id=new_link, phase='linked')
        transport = FakePushTransport()
        # First ensure plan while still... actually access already revoked
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        result = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=plan['lockedTargetIds'][0],
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
        )
        self.assertEqual(result.status, TARGET_ACCESS_REVOKED)
        self.assertFalse(result.transport_called)
        self.assertEqual(len(transport.calls), 0)
        # No plan under the new link for the old fall
        new_dispatch = push_dispatch_document_id(
            project_id=PROJECT, link_id=new_link, fall_document_id=FALL_DOC
        )
        self.assertIsNone(storage.get(push_dispatch_path(new_dispatch)))

    def test_inactive_caretaker_revokes(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        caretaker = storage.get(f'users/{CARETAKER}')
        assert caretaker is not None
        inactive = dict(caretaker.data)
        inactive['status'] = 'inactive'
        storage.commit(
            [
                WriteOp(
                    path=f'users/{CARETAKER}',
                    data=inactive,
                    expected_version=caretaker.version,
                )
            ]
        )
        transport = FakePushTransport()
        result = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=plan['lockedTargetIds'][0],
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
        )
        self.assertEqual(result.status, TARGET_ACCESS_REVOKED)
        self.assertFalse(result.transport_called)
        self.assertEqual(len(transport.calls), 0)


class RegistrationOwnershipTests(unittest.TestCase):
    def test_token_rotation_bumps_generation(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        first = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-v1',
            now=clock.now(),
        )
        self.assertEqual(first.binding_generation, 1)
        clock.advance(timedelta(seconds=1))
        second = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-v2',
            now=clock.now(),
        )
        self.assertEqual(second.binding_generation, 2)
        self.assertEqual(second.registration_token, 'token-v2')

    def test_account_switch_transfers_ownership_when_a_failed_deregister(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage, caretaker_id='caretaker_a')
        _seed_profiles(storage, caretaker_id='caretaker_b', patient_id='patient_x')
        a_reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid='caretaker_a',
            installation_id='phone_1',
            registration_token='shared-token',
            now=clock.now(),
        )
        # A fails best-effort deregistration (no deactivate call)
        clock.advance(timedelta(seconds=1))
        b_reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid='caretaker_b',
            installation_id='phone_1',
            registration_token='shared-token',
            now=clock.now(),
        )
        a_path = device_registration_path('caretaker_a', a_reg.registration_doc_id)
        a_after = storage.get(a_path)
        assert a_after is not None
        self.assertFalse(a_after.data['active'])
        self.assertTrue(b_reg.active)
        ownership = storage.get(
            token_ownership_path(
                project_id=PROJECT,
                fingerprint=token_fingerprint('shared-token'),
            )
        )
        assert ownership is not None
        self.assertEqual(ownership.data['ownerUid'], 'caretaker_b')

    def test_token_rotation_invalidates_locked_target_without_send(self):
        """Locked generation+fingerprint must match; rotation → registration_invalid."""
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-v1',
            now=clock.now(),
        )
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        target_before = storage.get(
            push_target_path(plan['pushDispatchId'], plan['lockedTargetIds'][0])
        ).data
        self.assertEqual(target_before['lockedBindingGeneration'], 1)
        self.assertEqual(
            target_before['tokenFingerprint'], token_fingerprint('token-v1')
        )

        clock.advance(timedelta(seconds=1))
        new_reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-v2',
            now=clock.now(),
        )
        self.assertEqual(new_reg.binding_generation, 2)
        self.assertEqual(new_reg.registration_doc_id, reg.registration_doc_id)

        transport = FakePushTransport()
        result = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=plan['lockedTargetIds'][0],
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
        )
        self.assertEqual(result.status, TARGET_REGISTRATION_INVALID)
        self.assertFalse(result.transport_called)
        self.assertEqual(len(transport.calls), 0)
        path = device_registration_path(CARETAKER, new_reg.registration_doc_id)
        live = storage.get(path)
        assert live is not None
        self.assertTrue(live.data['active'])
        self.assertEqual(live.data['bindingGeneration'], 2)
        self.assertEqual(live.data['registrationToken'], 'token-v2')

    def test_old_generation_unregistered_during_rotation_does_not_deactivate_new(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-v1',
            now=clock.now(),
        )
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        transport = FakePushTransport()
        transport.enqueue(FakeTransportResult(kind=TRANSPORT_UNCERTAIN))
        first = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=plan['lockedTargetIds'][0],
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
        )
        self.assertEqual(first.status, TARGET_CLAIMED)
        self.assertTrue(first.transport_called)

        # Rotate while claim is outstanding.
        clock.advance(timedelta(seconds=1))
        new_reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-v2',
            now=clock.now(),
        )
        self.assertEqual(new_reg.binding_generation, 2)

        from ai.runtime.records.caretaker_emergency_alert_push import (
            _deactivate_registration_if_generation,
        )

        # Late old-generation unregistered applies only to gen 1.
        deactivated = _deactivate_registration_if_generation(
            storage,
            owner_uid=CARETAKER,
            registration_doc_id=reg.registration_doc_id,
            binding_generation=1,
            now=clock.now(),
        )
        self.assertFalse(deactivated)
        path = device_registration_path(CARETAKER, new_reg.registration_doc_id)
        live = storage.get(path)
        assert live is not None
        self.assertTrue(live.data['active'])
        self.assertEqual(live.data['bindingGeneration'], 2)
        self.assertEqual(live.data['registrationToken'], 'token-v2')


class TransportOutcomeTests(unittest.TestCase):
    def test_malformed_does_not_deactivate_registration(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-a',
            now=clock.now(),
        )
        transport = FakePushTransport()
        transport.enqueue(FakeTransportResult(kind=TRANSPORT_MALFORMED))
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        path = device_registration_path(CARETAKER, reg.registration_doc_id)
        live = storage.get(path)
        assert live is not None
        self.assertTrue(live.data['active'])
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        plan = storage.get(push_dispatch_path(dispatch_id)).data
        target = storage.get(
            push_target_path(dispatch_id, plan['lockedTargetIds'][0])
        ).data
        self.assertEqual(target['status'], TARGET_FAILED_PERMANENT)

    def test_unregistered_deactivates_exact_generation(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-a',
            now=clock.now(),
        )
        transport = FakePushTransport()
        transport.enqueue(FakeTransportResult(kind=TRANSPORT_UNREGISTERED))
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        path = device_registration_path(CARETAKER, reg.registration_doc_id)
        live = storage.get(path)
        assert live is not None
        self.assertFalse(live.data['active'])

    def test_rate_limited_honors_retry_after_within_expiry(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        transport = FakePushTransport()
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_RATE_LIMITED,
                retry_after=timedelta(seconds=20),
            )
        )
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        plan = storage.get(push_dispatch_path(dispatch_id)).data
        target = storage.get(
            push_target_path(dispatch_id, plan['lockedTargetIds'][0])
        ).data
        self.assertEqual(target['status'], TARGET_FAILED_RETRYABLE)
        # Too early
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/early'
            )
        )
        clock.advance(timedelta(seconds=5))
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(len(transport.calls), 1)
        clock.advance(timedelta(seconds=20))
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/later'
            )
        )
        summary = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(summary.targets_accepted, 1)


class IsolationTests(unittest.TestCase):
    def test_push_failure_does_not_mutate_alert_or_journal(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        alert_path = emergency_alert_path(LINK_ID, FALL_DOC)
        alert_before = deepcopy(storage.get(alert_path).data)

        with TemporaryDirectory() as tmp:
            journal_path = (
                Path(tmp) / PATIENT / 'journals' / f'{FALL_DOC}.json'
            )
            journal_path.parent.mkdir(parents=True)
            journal = _minimal_journal()
            store = PublicationJournalStore(journal_path)
            store.try_create(journal)
            before = journal_path.read_text(encoding='utf-8')

            transport = FakePushTransport()
            transport.enqueue(
                FakeTransportResult(kind=TRANSPORT_TRANSIENT)
            )
            # Discover from journals (simulated persistence)
            candidates = list_created_alert_candidates_from_state_dir(tmp)
            self.assertEqual(len(candidates), 1)
            run_push_dispatch_sweep(
                storage=storage,
                project_id=PROJECT,
                policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
                transport=transport,
                claim_owner_id='dispatcher-1',
                clock=clock,
                candidates=candidates,
            )
            after = journal_path.read_text(encoding='utf-8')
            self.assertEqual(before, after)

        alert_after = storage.get(alert_path).data
        self.assertEqual(alert_before, alert_after)

    def test_one_target_failure_does_not_block_other_target(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        _register(storage, clock, installation_id='install_b', token='token-b')
        transport = FakePushTransport()
        transport.enqueue(
            FakeTransportResult(kind=TRANSPORT_MALFORMED),
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/b'
            ),
        )
        summary = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(summary.targets_accepted, 1)
        self.assertEqual(len(transport.calls), 2)


class DeterministicIdTests(unittest.TestCase):
    def test_dispatch_ids_stable_and_not_underscore_concat(self):
        a = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        b = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        self.assertEqual(a, b)
        self.assertEqual(len(a), 64)
        self.assertNotIn('_', a)
        other = push_dispatch_document_id(
            project_id='demo-efrps-records',
            link_id=LINK_ID,
            fall_document_id=FALL_DOC,
        )
        self.assertNotEqual(a, other)


class SameOwnerLeaseTests(unittest.TestCase):
    def test_same_owner_immediate_resweep_blocked_until_lease_expires(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        transport = FakePushTransport()
        transport.enqueue(FakeTransportResult(kind=TRANSPORT_UNCERTAIN))
        first = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='same-owner',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(first.targets_attempted, 1)
        calls_after_first = len(transport.calls)
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/too-soon'
            )
        )
        second = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='same-owner',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(second.targets_attempted, 0)
        self.assertEqual(len(transport.calls), calls_after_first)

        clock.advance(TEST_ONLY_PUSH_DISPATCH_POLICY.claim_lease)
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/after-lease'
            )
        )
        third = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='same-owner',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(third.targets_accepted, 1)
        self.assertEqual(third.targets_attempted, 1)
        self.assertEqual(len(transport.calls), calls_after_first + 1)

    def test_overlapping_reentrant_calls_do_not_double_send(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        target_id = plan['lockedTargetIds'][0]
        started = []

        class BlockingTransport:
            def __init__(self):
                self.calls = []

            def send(self, request):
                self.calls.append(request)
                started.append(request)
                # Re-entrant advance while first claim is active.
                nested = advance_push_target(
                    storage,
                    project_id=PROJECT,
                    plan=plan,
                    target_id=target_id,
                    policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
                    transport=FakePushTransport(),
                    claim_owner_id='same-owner',
                    clock=clock,
                )
                self.nested = nested
                return FakeTransportResult(
                    kind=TRANSPORT_ACCEPTED, message_name='fake/outer'
                )

        transport = BlockingTransport()
        outer = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=target_id,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='same-owner',
            clock=clock,
        )
        self.assertEqual(outer.status, TARGET_ACCEPTED)
        self.assertEqual(len(transport.calls), 1)
        self.assertFalse(transport.nested.transport_called)

    def test_transport_exception_leaves_claim_until_lease_expires(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )

        class BoomTransport:
            def __init__(self):
                self.calls = []

            def send(self, request):
                self.calls.append(request)
                raise RuntimeError('simulated transport failure')

        boom = BoomTransport()
        result = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=plan['lockedTargetIds'][0],
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=boom,
            claim_owner_id='owner-a',
            clock=clock,
        )
        self.assertEqual(result.status, TARGET_CLAIMED)
        self.assertTrue(result.transport_called)
        self.assertEqual(len(boom.calls), 1)

        recovery = FakePushTransport()
        recovery.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/recover'
            )
        )
        blocked = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=plan['lockedTargetIds'][0],
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=recovery,
            claim_owner_id='owner-a',
            clock=clock,
        )
        self.assertIsNone(blocked.status)
        self.assertFalse(blocked.transport_called)
        self.assertEqual(len(recovery.calls), 0)

        clock.advance(TEST_ONLY_PUSH_DISPATCH_POLICY.claim_lease)
        recovered = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=plan['lockedTargetIds'][0],
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=recovery,
            claim_owner_id='owner-a',
            clock=clock,
        )
        self.assertEqual(recovered.status, TARGET_ACCEPTED)
        self.assertEqual(len(recovery.calls), 1)

    def test_stale_outcome_after_generation_bump_is_ignored(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        target_id = plan['lockedTargetIds'][0]

        class StaleTransport:
            def __init__(self):
                self.calls = []

            def send(self, request):
                self.calls.append(request)
                path = push_target_path(
                    request.push_dispatch_id, request.target_id
                )
                stored = storage.get(path)
                assert stored is not None
                data = dict(stored.data)
                # Simulate lease expiry reclaim by another attempt identity.
                data['claimGeneration'] = int(data['claimGeneration']) + 1
                data['claimOwnerId'] = 'reclaimer'
                storage.commit(
                    [
                        WriteOp(
                            path=path,
                            data=data,
                            expected_version=stored.version,
                        )
                    ]
                )
                return FakeTransportResult(
                    kind=TRANSPORT_ACCEPTED, message_name='fake/stale'
                )

        transport = StaleTransport()
        result = advance_push_target(
            storage,
            project_id=PROJECT,
            plan=plan,
            target_id=target_id,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='original',
            clock=clock,
        )
        self.assertIsNone(result.status)
        self.assertTrue(result.transport_called)
        target = storage.get(push_target_path(plan['pushDispatchId'], target_id)).data
        self.assertNotEqual(target['status'], TARGET_ACCEPTED)
        self.assertEqual(target['claimOwnerId'], 'reclaimer')


class AtomicOwnershipTransferTests(unittest.TestCase):
    def test_failed_commit_does_not_partially_deactivate_prior_owner(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        a_reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid='caretaker_a',
            installation_id='phone_1',
            registration_token='shared-token',
            now=clock.now(),
        )
        a_path = device_registration_path('caretaker_a', a_reg.registration_doc_id)
        ownership_path = token_ownership_path(
            project_id=PROJECT,
            fingerprint=token_fingerprint('shared-token'),
        )

        def fail_transfer(ops):
            # Fail only when the atomic transfer batch includes ownership update
            # plus prior deactivation (multi-path commit).
            paths = {op.path for op in ops}
            if a_path in paths and ownership_path in paths and len(ops) >= 3:
                raise PreconditionFailed('injected transfer failure')

        storage.fail_before_commit = fail_transfer
        clock.advance(timedelta(seconds=1))
        with self.assertRaises(PublicationValidationError):
            upsert_android_device_registration(
                storage,
                project_id=PROJECT,
                owner_uid='caretaker_b',
                installation_id='phone_1',
                registration_token='shared-token',
                now=clock.now(),
            )
        storage.fail_before_commit = None

        a_after = storage.get(a_path)
        assert a_after is not None
        self.assertTrue(a_after.data['active'])
        ownership = storage.get(ownership_path)
        assert ownership is not None
        self.assertEqual(ownership.data['ownerUid'], 'caretaker_a')
        self.assertIsNone(
            storage.get(
                device_registration_path(
                    'caretaker_b',
                    registration_document_id(
                        project_id=PROJECT,
                        owner_uid='caretaker_b',
                        installation_id='phone_1',
                    ),
                )
            )
        )

    def test_competing_transfers_one_wins_without_partial_state(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        a_reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid='caretaker_a',
            installation_id='phone_1',
            registration_token='shared-token',
            now=clock.now(),
        )
        ownership_path = token_ownership_path(
            project_id=PROJECT,
            fingerprint=token_fingerprint('shared-token'),
        )
        # Snapshot the version both competitors would have read.
        owned_before = storage.get(ownership_path)
        assert owned_before is not None
        stale_version = owned_before.version

        clock.advance(timedelta(seconds=1))
        b_reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid='caretaker_b',
            installation_id='phone_1',
            registration_token='shared-token',
            now=clock.now(),
        )
        self.assertEqual(
            storage.get(ownership_path).data['ownerUid'], 'caretaker_b'
        )
        a_after = storage.get(
            device_registration_path('caretaker_a', a_reg.registration_doc_id)
        )
        assert a_after is not None
        self.assertFalse(a_after.data['active'])

        # Loser applies a stale ownership precondition (as if overlapping).
        c_reg_id = registration_document_id(
            project_id=PROJECT,
            owner_uid='caretaker_c',
            installation_id='phone_1',
        )
        with self.assertRaises(PreconditionFailed):
            storage.commit(
                [
                    WriteOp(
                        path=device_registration_path('caretaker_c', c_reg_id),
                        data={
                            'schemaVersion': 1,
                            'registrationDocId': c_reg_id,
                            'ownerUid': 'caretaker_c',
                            'platform': 'android',
                            'registrationToken': 'shared-token',
                            'projectId': PROJECT,
                            'androidAppId': ANDROID_APPLICATION_ID,
                            'installationId': 'phone_1',
                            'bindingGeneration': 1,
                            'active': True,
                            'createdAt': format_alert_created_at(clock.now()),
                            'updatedAt': format_alert_created_at(clock.now()),
                        },
                        require_absent=True,
                    ),
                    WriteOp(
                        path=ownership_path,
                        data={
                            **dict(owned_before.data),
                            'ownerUid': 'caretaker_c',
                            'registrationDocId': c_reg_id,
                            'installationId': 'phone_1',
                            'bindingGeneration': 1,
                        },
                        expected_version=stale_version,
                    ),
                ]
            )
        ownership = storage.get(ownership_path)
        assert ownership is not None
        self.assertEqual(ownership.data['ownerUid'], 'caretaker_b')
        self.assertEqual(
            ownership.data['registrationDocId'], b_reg.registration_doc_id
        )
        self.assertIsNone(
            storage.get(device_registration_path('caretaker_c', c_reg_id))
        )

    def test_retry_after_ambiguous_commit_response(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        storage.lose_commit_response = True
        with self.assertRaises(RuntimeError):
            upsert_android_device_registration(
                storage,
                project_id=PROJECT,
                owner_uid=CARETAKER,
                installation_id='install_a',
                registration_token='token-a',
                now=clock.now(),
            )
        # Commit applied despite lost response; retry is idempotent.
        again = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid=CARETAKER,
            installation_id='install_a',
            registration_token='token-a',
            now=clock.now(),
        )
        self.assertTrue(again.active)
        self.assertEqual(again.binding_generation, 1)
        ownership = storage.get(
            token_ownership_path(
                project_id=PROJECT,
                fingerprint=token_fingerprint('token-a'),
            )
        )
        assert ownership is not None
        self.assertEqual(ownership.data['ownerUid'], CARETAKER)


class PersistedBindingValidationTests(unittest.TestCase):
    def test_tampered_target_owner_rejected_with_zero_sends(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_profiles(storage, caretaker_id='caretaker_b', patient_id='patient_b')
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        b_reg = upsert_android_device_registration(
            storage,
            project_id=PROJECT,
            owner_uid='caretaker_b',
            installation_id='install_b',
            registration_token='token-b',
            now=clock.now(),
        )
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        target_id = plan['lockedTargetIds'][0]
        path = push_target_path(plan['pushDispatchId'], target_id)
        stored = storage.get(path)
        assert stored is not None
        tampered = dict(stored.data)
        # Keep original target document ID but point fields at B.
        tampered['ownerUid'] = 'caretaker_b'
        tampered['registrationDocId'] = b_reg.registration_doc_id
        tampered['installationId'] = 'install_b'
        tampered['tokenFingerprint'] = token_fingerprint('token-b')
        tampered['lockedBindingGeneration'] = b_reg.binding_generation
        storage.commit(
            [WriteOp(path=path, data=tampered, expected_version=stored.version)]
        )

        transport = FakePushTransport()
        with self.assertRaises(PublicationValidationError):
            advance_push_target(
                storage,
                project_id=PROJECT,
                plan=plan,
                target_id=target_id,
                policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
                transport=transport,
                claim_owner_id='dispatcher-1',
                clock=clock,
            )
        self.assertEqual(len(transport.calls), 0)

        # ensure_push_dispatch_plan must also reject conflicting persisted plan
        # when candidate bindings disagree with a corrupted plan document.
        plan_path = push_dispatch_path(plan['pushDispatchId'])
        plan_stored = storage.get(plan_path)
        assert plan_stored is not None
        bad_plan = dict(plan_stored.data)
        bad_plan['caretakerId'] = 'caretaker_b'
        storage.commit(
            [
                WriteOp(
                    path=plan_path,
                    data=bad_plan,
                    expected_version=plan_stored.version,
                )
            ]
        )
        with self.assertRaises(PublicationValidationError):
            ensure_push_dispatch_plan(
                storage,
                project_id=PROJECT,
                candidate=_candidate(),
                policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
                now=clock.now(),
            )
        with self.assertRaises(PublicationValidationError):
            validate_push_dispatch_plan_document(
                bad_plan,
                project_id=PROJECT,
                candidate=_candidate(),
            )


class AggregateCompletionTests(unittest.TestCase):
    def test_all_failed_permanent_marks_plan_failed(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        _register(storage, clock, installation_id='install_b', token='token-b')
        transport = FakePushTransport()
        transport.enqueue(
            FakeTransportResult(kind=TRANSPORT_MALFORMED),
            FakeTransportResult(kind=TRANSPORT_MALFORMED),
        )
        summary = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(summary.targets_attempted, 2)
        self.assertEqual(summary.targets_accepted, 0)
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        plan = storage.get(push_dispatch_path(dispatch_id)).data
        self.assertEqual(plan['status'], PLAN_STATUS_FAILED)
        self.assertNotEqual(plan['status'], PLAN_STATUS_OPEN)

    def test_partial_acceptance_and_all_accepted_aggregates(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        _register(storage, clock, installation_id='install_b', token='token-b')
        transport = FakePushTransport()
        transport.enqueue(
            FakeTransportResult(
                kind=TRANSPORT_ACCEPTED, message_name='fake/a'
            ),
            FakeTransportResult(kind=TRANSPORT_MALFORMED),
        )
        run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        dispatch_id = push_dispatch_document_id(
            project_id=PROJECT, link_id=LINK_ID, fall_document_id=FALL_DOC
        )
        plan = storage.get(push_dispatch_path(dispatch_id)).data
        self.assertEqual(plan['status'], PLAN_STATUS_COMPLETED_PARTIAL)
        self.assertEqual(plan.get('excludedTargets'), [])

        # Fresh alert/plan for all-accepted
        fall2 = document_id_for(NAMESPACE, 'PFE_PUSH_2')
        _publish_created_alert(storage, fall_document_id=fall2)
        transport2 = FakePushTransport()
        summary2 = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport2,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate(fall_document_id=fall2)],
        )
        self.assertEqual(summary2.targets_accepted, 2)
        plan2 = storage.get(
            push_dispatch_path(
                push_dispatch_document_id(
                    project_id=PROJECT, link_id=LINK_ID, fall_document_id=fall2
                )
            )
        ).data
        self.assertEqual(plan2['status'], PLAN_STATUS_COMPLETED)

    def test_missing_locked_target_keeps_plan_open(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(SWEEP_T0)
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        plan = ensure_push_dispatch_plan(
            storage,
            project_id=PROJECT,
            candidate=_candidate(),
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            now=clock.now(),
        )
        # Corrupt lockedTargetIds to reference a missing target id while keeping
        # the real target document — refresh must refuse completion.
        plan_path = push_dispatch_path(plan['pushDispatchId'])
        stored = storage.get(plan_path)
        assert stored is not None
        fake_tid = push_target_document_id(
            project_id=PROJECT,
            push_dispatch_id=plan['pushDispatchId'],
            registration_doc_id=registration_document_id(
                project_id=PROJECT,
                owner_uid=CARETAKER,
                installation_id='missing_install',
            ),
        )
        corrupted = dict(stored.data)
        corrupted['lockedTargetIds'] = [fake_tid]
        storage.commit(
            [
                WriteOp(
                    path=plan_path,
                    data=corrupted,
                    expected_version=stored.version,
                )
            ]
        )
        from ai.runtime.records.caretaker_emergency_alert_push import (
            _refresh_plan_status,
        )

        refreshed = _refresh_plan_status(
            storage,
            plan=corrupted,
            project_id=PROJECT,
            now=clock.now(),
        )
        self.assertEqual(refreshed['status'], PLAN_STATUS_OPEN)

    def test_attempt_counts_are_transport_calls_not_expiry_transitions(self):
        storage = InMemoryRecordStorage()
        clock = FixedClock(ALERT_CREATED + timedelta(seconds=301))
        _seed_profiles(storage)
        _seed_link(storage)
        _publish_created_alert(storage)
        _register(storage, clock, installation_id='install_a', token='token-a')
        transport = FakePushTransport()
        summary = run_push_dispatch_sweep(
            storage=storage,
            project_id=PROJECT,
            policy=TEST_ONLY_PUSH_DISPATCH_POLICY,
            transport=transport,
            claim_owner_id='dispatcher-1',
            clock=clock,
            candidates=[_candidate()],
        )
        self.assertEqual(len(transport.calls), 0)
        self.assertEqual(summary.targets_attempted, 0)
        self.assertEqual(summary.targets_accepted, 0)


if __name__ == '__main__':
    unittest.main()
