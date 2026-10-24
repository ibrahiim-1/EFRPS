"""Launcher boundaries for the physical enrollment demo.

These tests do not open a credential file, contact Google, bind port 18271,
or start the Firestore emulator.
"""

from __future__ import annotations

import socket
import unittest
from pathlib import Path
from unittest import mock

from ai.runtime.records.production_registration_confirmation import (
    PROPOSED_ENROLLMENT_CHALLENGE_POLICY,
)
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp
from ai.verification.inspect_enrollment_emulator_state import (
    parse_inspect_args,
    render_inspection,
    summarize_fields,
    CHALLENGE_PUBLIC,
    REGISTRATION_PUBLIC,
)
from ai.verification.serve_enrollment_real_delivery import (
    DEMO_UID,
    ENROLLMENT_PATHS,
    PORT,
    DemoIdentityVerifier,
    EnrollmentRealDeliveryServer,
    RealDeliveryRefused,
    RealDeliveryPlan,
    compose_real_delivery_service,
    load_service_account_info,
    parse_real_delivery_args,
    require_isolated_emulator_host,
    run_real_delivery,
    seed_demo_caretaker_if_absent,
)

_OUTSIDE = Path('C:/outside/efrps-not-read.json')


class RealDeliveryLauncherTest(unittest.TestCase):
    def test_real_delivery_is_off_without_both_options(self) -> None:
        with mock.patch(
            'ai.verification.serve_enrollment_real_delivery.load_service_account_info',
            side_effect=AssertionError('credential file was opened'),
        ):
            with self.assertRaises(RealDeliveryRefused):
                parse_real_delivery_args([])
            with self.assertRaises(RealDeliveryRefused):
                parse_real_delivery_args(['--real-delivery'])
            with self.assertRaises(RealDeliveryRefused):
                parse_real_delivery_args(['--credentials', str(_OUTSIDE)])

    def test_parse_accepts_an_external_path_without_opening_it(self) -> None:
        self.assertFalse(_OUTSIDE.exists())
        with mock.patch(
            'ai.verification.serve_enrollment_real_delivery.load_service_account_info',
            side_effect=AssertionError('credential file was opened'),
        ):
            plan = parse_real_delivery_args(
                ['--real-delivery', '--credentials', str(_OUTSIDE)]
            )
        self.assertEqual(plan.credential_path, _OUTSIDE)
        self.assertEqual(
            load_service_account_info.__module__,
            'ai.runtime.records.fcm_http_v1',
        )

    def test_relative_and_in_repo_paths_are_refused(self) -> None:
        with self.assertRaises(RealDeliveryRefused):
            parse_real_delivery_args(
                ['--real-delivery', '--credentials', 'secrets/efrps.json']
            )
        inside = Path(__file__).resolve()
        with self.assertRaises(RealDeliveryRefused):
            parse_real_delivery_args(
                ['--real-delivery', '--credentials', str(inside)]
            )

    def test_paths_are_only_the_four_enrollment_routes(self) -> None:
        self.assertEqual(
            ENROLLMENT_PATHS,
            {
                '/v1/proof-of-receipt-enrollments:begin',
                '/v1/proof-of-receipt-enrollments:status',
                '/v1/proof-of-receipt-enrollments:confirm',
                '/v1/proof-of-receipt-enrollments:deactivate',
            },
        )
        self.assertNotIn(18271, {18270, 8270, 18260})
        self.assertEqual(PORT, 18271)

    def test_credential_at_git_root_is_also_refused(self) -> None:
        checkout_root = Path(__file__).resolve().parents[3]
        with self.assertRaises(RealDeliveryRefused):
            parse_real_delivery_args([
                '--real-delivery', '--credentials',
                str(checkout_root / 'credential-not-read.json'),
            ])

    def test_wrong_host_is_refused_before_credential_read(self) -> None:
        with mock.patch(
            'ai.verification.serve_enrollment_real_delivery.load_service_account_info',
            side_effect=AssertionError('credential file was opened'),
        ):
            with self.assertRaises(RealDeliveryRefused):
                run_real_delivery(RealDeliveryPlan(_OUTSIDE), '127.0.0.1:8080')

    def test_composition_uses_mocked_identity_and_the_injected_delivery(self) -> None:
        delivery = object()
        service = compose_real_delivery_service(
            storage=InMemoryRecordStorage(),
            delivery=delivery,
        )
        self.assertIs(service.delivery, delivery)
        self.assertIsInstance(service.verifier, DemoIdentityVerifier)
        self.assertEqual(service.policy.name, 'proposed_default')
        self.assertEqual(service.policy.lifetime_seconds, 300)
        self.assertIs(service.policy, PROPOSED_ENROLLMENT_CHALLENGE_POLICY)
        self.assertEqual(
            service.verifier.verify('mock:careDemoA').uid,
            DEMO_UID,
        )

    def test_wrong_firestore_host_is_refused(self) -> None:
        with self.assertRaises(RealDeliveryRefused):
            require_isolated_emulator_host('127.0.0.1:8080')
        with self.assertRaises(RealDeliveryRefused):
            require_isolated_emulator_host('')
        self.assertEqual(
            require_isolated_emulator_host('127.0.0.1:8270'),
            '127.0.0.1:8270',
        )

    def test_occupied_and_reserved_ports_are_refused(self) -> None:
        with self.assertRaises(OSError):
            EnrollmentRealDeliveryServer(object(), 18270)  # type: ignore[arg-type]
        sock = socket.socket()
        sock.bind(('127.0.0.1', 0))
        sock.listen(1)
        port = sock.getsockname()[1]
        try:
            opened = None
            try:
                opened = EnrollmentRealDeliveryServer(object(), port)  # type: ignore[arg-type]
            except OSError:
                opened = None
            else:
                opened.server_close()
                self.fail(f'occupied port {port} was accepted')
        finally:
            sock.close()

    def test_seed_leaves_existing_profile_and_registration(self) -> None:
        storage = InMemoryRecordStorage()
        storage.commit([
            WriteOp(
                path=f'users/{DEMO_UID}',
                data={'role': 'caretaker', 'status': 'active'},
                require_absent=True,
            ),
            WriteOp(
                path=f'users/{DEMO_UID}/deviceRegistrations/reg-existing',
                data={
                    'bindingGeneration': 4,
                    'active': True,
                    'registrationToken': 'must-not-be-rewritten',
                },
                require_absent=True,
            ),
        ])
        self.assertEqual(seed_demo_caretaker_if_absent(storage), 'left_existing')
        kept = storage.get(f'users/{DEMO_UID}/deviceRegistrations/reg-existing')
        self.assertIsNotNone(kept)
        assert kept is not None
        self.assertEqual(kept.data['bindingGeneration'], 4)
        self.assertEqual(kept.data['registrationToken'], 'must-not-be-rewritten')

    def test_seed_creates_only_a_missing_profile(self) -> None:
        storage = InMemoryRecordStorage()
        self.assertEqual(seed_demo_caretaker_if_absent(storage), 'seeded')
        profile = storage.get(f'users/{DEMO_UID}')
        self.assertIsNotNone(profile)
        assert profile is not None
        self.assertEqual(profile.data['role'], 'caretaker')
        self.assertEqual(profile.data['status'], 'active')
        self.assertEqual(
            storage.list_documents(f'users/{DEMO_UID}/deviceRegistrations'),
            [],
        )

    def test_inspection_omits_tokens_proofs_and_id_tokens(self) -> None:
        challenge = {
            'status': 'pending',
            'deliveryAccepted': False,
            'enrollmentRequestId': 'req-demo',
            'installationId': 'inst-demo',
            'ownerUid': DEMO_UID,
            'challenge': 'proof-secret-value',
            'registrationToken': 'device-token-SECRET',
            'idToken': 'mock:careDemoA',
        }
        registration = {
            'bindingGeneration': 1,
            'active': True,
            'enrollmentRequestId': 'req-demo',
            'duplicate': False,
            'registrationToken': 'device-token-SECRET',
            'proof': 'proof-secret-value',
        }
        summary = summarize_fields(challenge, CHALLENGE_PUBLIC)
        rendered = '\n'.join(
            render_inspection(challenge=challenge, registrations=[registration])
        )
        self.assertEqual(summary['status'], 'pending')
        self.assertNotIn('challenge', summary)
        self.assertNotIn('registrationToken', summary)
        self.assertNotIn('device-token-SECRET', rendered)
        self.assertNotIn('proof-secret-value', rendered)
        self.assertNotIn('mock:', rendered)
        self.assertIn('status=pending', rendered)
        self.assertIn('bindingGeneration=1', rendered)
        self.assertIn('active=True', rendered)
        self.assertEqual(parse_inspect_args(['--request', 'req-demo']), 'req-demo')
        with self.assertRaises(RealDeliveryRefused):
            parse_inspect_args([])

    def test_modules_stay_isolated_from_the_fake_harness(self) -> None:
        launcher = Path(
            'ai/verification/serve_enrollment_real_delivery.py'
        ).read_text(encoding='utf-8')
        inspector = Path(
            'ai/verification/inspect_enrollment_emulator_state.py'
        ).read_text(encoding='utf-8')
        harness = Path(
            'ai/verification/serve_enrollment_http_harness.py'
        ).read_text(encoding='utf-8')
        self.assertNotIn('/harness/', launcher)
        self.assertNotIn('serve_enrollment_http_harness', launcher)
        self.assertNotIn('ProductionFirebaseIdTokenVerifier', launcher)
        self.assertNotIn('load_service_account_info', inspector)
        self.assertNotIn('FcmEnrollmentChallengeDelivery', inspector)
        self.assertIn('PORT = 18270', harness)
        self.assertIn('/harness/delivered-challenges', harness)
        self.assertIn('FakeChallengeDelivery', harness)
        self.assertNotIn('serve_enrollment_real_delivery', harness)


if __name__ == '__main__':
    unittest.main()
