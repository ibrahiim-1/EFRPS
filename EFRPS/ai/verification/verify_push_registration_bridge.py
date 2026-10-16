"""In-memory tests for the emulator registration bridge.

These tests do not start Auth, Firestore, or the HTTP listener except for one
loopback handler check that the response does not echo a bearer token. They do
not prove emulator token verification.
"""

from __future__ import annotations

import base64
import json
import unittest
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

from ai.runtime.records.caretaker_emergency_alert_push import (
    device_registration_path,
    registration_document_id,
    token_fingerprint,
    token_ownership_path,
)
from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.push_registration_bridge import (
    BridgeError,
    EmulatorAccountsLookupVerifier,
    PushRegistrationBridge,
    launch_dedicated_registration_bridge,
    require_dedicated_bridge_config,
    start_registration_bridge_thread,
    uid_from_accounts_lookup,
)
from ai.runtime.records.storage import InMemoryRecordStorage, WriteOp

PROJECT = 'demo-efrps-accounts'
APP = 'com.example.efrps_mobile'
T0 = datetime(2026, 10, 17, 8, 0, tzinfo=timezone.utc)


class MapVerifier:
    def __init__(self, tokens: dict[str, str]):
        self.tokens = tokens

    def verify(self, id_token: str) -> str:
        uid = self.tokens.get(id_token)
        if uid is None:
            raise BridgeError(401, 'unauthenticated')
        return uid


class Clock:
    def __init__(self) -> None:
        self.current = T0

    def now(self) -> datetime:
        return self.current

    def advance(self, seconds: int) -> None:
        self.current += timedelta(seconds=seconds)


def _profile(storage: InMemoryRecordStorage, uid: str, role: str, status: str = 'active') -> None:
    storage.commit(
        [
            WriteOp(
                path=f'users/{uid}',
                data={
                    'displayName': uid,
                    'email': f'{uid}@example.com',
                    'role': role,
                    'status': status,
                },
                require_absent=True,
            )
        ]
    )


def _bridge(storage: InMemoryRecordStorage, clock: Clock) -> PushRegistrationBridge:
    return PushRegistrationBridge(
        project_id=PROJECT,
        storage=storage,
        verifier=MapVerifier({'token-a': 'caretaker_a', 'token-b': 'caretaker_b'}),
        now=clock.now,
    )


def _rewrite_profile(storage: InMemoryRecordStorage, uid: str, **fields) -> None:
    stored = storage.get(f'users/{uid}')
    assert stored is not None
    data = dict(stored.data)
    data.update(fields)
    storage.commit(
        [WriteOp(path=f'users/{uid}', data=data, expected_version=stored.version)]
    )


def _deactivate_body(**overrides):
    body = {
        'projectId': PROJECT,
        'androidAppId': APP,
        'installationId': 'inst_a',
        'bindingGeneration': 1,
        'ownerUid': 'caretaker_a',
    }
    body.update(overrides)
    return body


def _unsigned_jwt(payload: dict) -> str:
    def part(value: dict) -> str:
        raw = json.dumps(value, separators=(',', ':')).encode('utf-8')
        return base64.urlsafe_b64encode(raw).decode('ascii').rstrip('=')

    return part({'alg': 'none', 'typ': 'JWT'}) + '.' + part(payload) + '.'


def _consistent_claims(**overrides) -> dict:
    claims = {
        'aud': PROJECT,
        'iss': f'https://securetoken.google.com/{PROJECT}',
        'sub': 'caretaker_a',
        'user_id': 'caretaker_a',
        'iat': int(T0.timestamp()),
        'exp': int(T0.timestamp()) + 3600,
        'firebase': {'sign_in_provider': 'password'},
    }
    claims.update(overrides)
    return claims


def _upsert_body(**overrides):
    body = {
        'projectId': PROJECT,
        'androidAppId': APP,
        'installationId': 'inst_a',
        'registrationToken': 'synthetic-fcm-token-a',
        'ownerUid': 'caretaker_a',
    }
    body.update(overrides)
    return body


class LookupParsingTests(unittest.TestCase):
    def test_lookup_uses_local_id_not_jwt_claims(self):
        uid = uid_from_accounts_lookup(
            {'users': [{'localId': 'caretaker_a', 'user_id': 'someone_else'}]}
        )
        self.assertEqual(uid, 'caretaker_a')

    def test_jwt_claims_without_lookup_users_are_rejected(self):
        with self.assertRaises(BridgeError) as caught:
            uid_from_accounts_lookup(
                {'sub': 'caretaker_a', 'user_id': 'caretaker_a', 'aud': PROJECT}
            )
        self.assertEqual(caught.exception.code, 'unauthenticated')

    def test_live_project_and_host_are_refused_before_network(self):
        with self.assertRaises(PublicationValidationError):
            EmulatorAccountsLookupVerifier(
                project_id='efrps-development-35b58',
                auth_emulator_host='127.0.0.1:9260',
            )
        with self.assertRaises(PublicationValidationError):
            EmulatorAccountsLookupVerifier(
                project_id=PROJECT,
                auth_emulator_host='securetoken.google.com:443',
            )

    def test_real_lookup_client_rejects_other_auth_port_before_opener(self):
        """Proves the network lookup client refuses Auth :9250 before an opener exists.

        This is not the injectable lookup double. The dedicated launcher has a
        separate test that rejects the same port before this class is constructed.
        """
        with patch(
            'ai.runtime.records.push_registration_bridge.urllib.request.build_opener',
            side_effect=AssertionError('opener constructed'),
        ):
            with self.assertRaises(PublicationValidationError):
                EmulatorAccountsLookupVerifier(
                    project_id=PROJECT,
                    auth_emulator_host='127.0.0.1:9250',
                )


class BridgeRequestTests(unittest.TestCase):
    def setUp(self):
        self.storage = InMemoryRecordStorage()
        self.clock = Clock()
        _profile(self.storage, 'caretaker_a', 'caretaker')
        _profile(self.storage, 'caretaker_b', 'caretaker')
        self.bridge = _bridge(self.storage, self.clock)

    def test_authorized_upsert_and_identical_retry_keep_generation(self):
        first = self.bridge.upsert(id_token='token-a', body=_upsert_body())
        self.clock.advance(5)
        second = self.bridge.upsert(id_token='token-a', body=_upsert_body())
        self.assertEqual(first['bindingGeneration'], 1)
        self.assertEqual(second['bindingGeneration'], 1)
        self.assertNotIn('registrationToken', first)
        self.assertEqual(
            first['registrationDocId'],
            registration_document_id(
                project_id=PROJECT,
                owner_uid='caretaker_a',
                installation_id='inst_a',
            ),
        )
        stored = self.storage.get(
            device_registration_path('caretaker_a', first['registrationDocId'])
        )
        assert stored is not None
        self.assertEqual(stored.data['registrationToken'], 'synthetic-fcm-token-a')
        self.assertNotIn('registrationToken', first)

    def test_rotation_bumps_generation(self):
        self.bridge.upsert(id_token='token-a', body=_upsert_body())
        self.clock.advance(1)
        rotated = self.bridge.upsert(
            id_token='token-a',
            body=_upsert_body(registrationToken='synthetic-fcm-token-a2'),
        )
        self.assertEqual(rotated['bindingGeneration'], 2)

    def test_invalid_token_uid_mismatch_and_profile_denials(self):
        before = self.storage.commit_count
        with self.assertRaises(BridgeError) as missing:
            self.bridge.upsert(id_token='', body=_upsert_body())
        self.assertEqual(missing.exception.code, 'unauthenticated')
        with self.assertRaises(BridgeError) as bad:
            self.bridge.upsert(id_token='nope', body=_upsert_body())
        self.assertEqual(bad.exception.code, 'unauthenticated')
        with self.assertRaises(BridgeError) as mismatch:
            self.bridge.upsert(
                id_token='token-a',
                body=_upsert_body(ownerUid='caretaker_b'),
            )
        self.assertEqual(mismatch.exception.code, 'uid_mismatch')
        _profile(self.storage, 'patient_a', 'patient')
        patient = PushRegistrationBridge(
            project_id=PROJECT,
            storage=self.storage,
            verifier=MapVerifier({'token-p': 'patient_a'}),
            now=self.clock.now,
        )
        with self.assertRaises(BridgeError) as patient_denied:
            patient.upsert(
                id_token='token-p',
                body=_upsert_body(ownerUid='patient_a'),
            )
        self.assertEqual(patient_denied.exception.code, 'profile_ineligible')
        _profile(self.storage, 'caretaker_idle', 'caretaker', status='inactive')
        idle = PushRegistrationBridge(
            project_id=PROJECT,
            storage=self.storage,
            verifier=MapVerifier({'token-i': 'caretaker_idle'}),
            now=self.clock.now,
        )
        with self.assertRaises(BridgeError) as inactive:
            idle.upsert(
                id_token='token-i',
                body=_upsert_body(ownerUid='caretaker_idle', installationId='inst_idle'),
            )
        self.assertEqual(inactive.exception.code, 'profile_ineligible')
        missing_profile = PushRegistrationBridge(
            project_id=PROJECT,
            storage=self.storage,
            verifier=MapVerifier({'token-m': 'caretaker_missing'}),
            now=self.clock.now,
        )
        with self.assertRaises(BridgeError) as absent:
            missing_profile.upsert(
                id_token='token-m',
                body=_upsert_body(ownerUid='caretaker_missing', installationId='inst_m'),
            )
        self.assertEqual(absent.exception.code, 'profile_ineligible')
        self.assertEqual(self.storage.commit_count, before + 2)

    def test_client_cannot_choose_registration_id_or_generation(self):
        with self.assertRaises(BridgeError) as caught:
            self.bridge.upsert(
                id_token='token-a',
                body={**_upsert_body(), 'registrationDocId': 'client-picked'},
            )
        self.assertEqual(caught.exception.code, 'invalid_argument')
        self.assertIsNone(
            self.storage.get(
                device_registration_path(
                    'caretaker_a',
                    registration_document_id(
                        project_id=PROJECT,
                        owner_uid='caretaker_a',
                        installation_id='inst_a',
                    ),
                )
            )
        )

    def test_cross_owner_and_cross_install_transfers_are_rejected(self):
        first = self.bridge.upsert(id_token='token-a', body=_upsert_body())
        commits = self.storage.commit_count
        with self.assertRaises(BridgeError) as other_owner:
            self.bridge.upsert(
                id_token='token-b',
                body=_upsert_body(
                    ownerUid='caretaker_b',
                    installationId='inst_b',
                ),
            )
        self.assertEqual(other_owner.exception.code, 'ownership_conflict')
        with self.assertRaises(BridgeError) as other_install:
            self.bridge.upsert(
                id_token='token-a',
                body=_upsert_body(installationId='inst_a2'),
            )
        self.assertEqual(other_install.exception.code, 'ownership_conflict')
        self.assertEqual(self.storage.commit_count, commits)
        stored = self.storage.get(
            device_registration_path('caretaker_a', first['registrationDocId'])
        )
        assert stored is not None
        self.assertTrue(stored.data['active'])
        self.assertEqual(stored.data['bindingGeneration'], 1)
        ownership = self.storage.get(
            token_ownership_path(
                project_id=PROJECT,
                fingerprint=token_fingerprint('synthetic-fcm-token-a'),
            )
        )
        assert ownership is not None
        self.assertEqual(ownership.data['ownerUid'], 'caretaker_a')
        self.assertEqual(ownership.data['installationId'], 'inst_a')
        self.assertIsNone(
            self.storage.get(
                device_registration_path(
                    'caretaker_b',
                    registration_document_id(
                        project_id=PROJECT,
                        owner_uid='caretaker_b',
                        installation_id='inst_b',
                    ),
                )
            )
        )

    def test_version_race_does_not_apply_partial_registration_write(self):
        created = self.bridge.upsert(id_token='token-a', body=_upsert_body())
        path = device_registration_path('caretaker_a', created['registrationDocId'])
        ownership_path = token_ownership_path(
            project_id=PROJECT,
            fingerprint=token_fingerprint('synthetic-fcm-token-a'),
        )
        before_reg = self.storage.get(path)
        before_owner = self.storage.get(ownership_path)
        assert before_reg is not None and before_owner is not None

        def bump_registration(_ops):
            self.storage.fail_before_commit = None
            self.storage._versions[path] = int(self.storage._versions[path]) + 50

        self.storage.fail_before_commit = bump_registration
        self.clock.advance(2)
        with self.assertRaises(BridgeError) as caught:
            self.bridge.upsert(
                id_token='token-a',
                body=_upsert_body(registrationToken='synthetic-fcm-token-rotated'),
            )
        self.assertEqual(caught.exception.code, 'conflict')
        after_reg = self.storage.get(path)
        after_owner = self.storage.get(ownership_path)
        assert after_reg is not None and after_owner is not None
        self.assertEqual(after_reg.data, before_reg.data)
        self.assertEqual(after_owner.data['ownerUid'], 'caretaker_a')
        self.assertEqual(after_owner.data['bindingGeneration'], 1)
        self.assertEqual(after_reg.data['registrationToken'], 'synthetic-fcm-token-a')
        self.assertTrue(after_reg.data['active'])

    def test_exact_deactivate_and_stale_generation(self):
        created = self.bridge.upsert(id_token='token-a', body=_upsert_body())
        deactivated = self.bridge.deactivate(
            id_token='token-a',
            body={
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_a',
                'bindingGeneration': 1,
                'ownerUid': 'caretaker_a',
            },
        )
        self.assertTrue(deactivated['deactivated'])
        self.assertEqual(deactivated['outcome'], 'deactivated')
        path = device_registration_path('caretaker_a', created['registrationDocId'])
        self.assertFalse(self.storage.get(path).data['active'])
        with self.assertRaises(BridgeError) as still_owned:
            self.bridge.upsert(
                id_token='token-b',
                body=_upsert_body(ownerUid='caretaker_b', installationId='inst_b'),
            )
        self.assertEqual(still_owned.exception.code, 'ownership_conflict')

        self.clock.advance(1)
        again = self.bridge.upsert(id_token='token-a', body=_upsert_body())
        self.assertEqual(again['bindingGeneration'], 2)
        self.clock.advance(1)
        rotated = self.bridge.upsert(
            id_token='token-a',
            body=_upsert_body(registrationToken='synthetic-fcm-token-a2'),
        )
        self.assertEqual(rotated['bindingGeneration'], 3)
        stale = self.bridge.deactivate(
            id_token='token-a',
            body={
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_a',
                'bindingGeneration': 1,
            },
        )
        self.assertFalse(stale['deactivated'])
        self.assertEqual(stale['outcome'], 'generation_mismatch')
        self.assertTrue(self.storage.get(path).data['active'])
        self.assertEqual(self.storage.get(path).data['bindingGeneration'], 3)

        other = self.bridge.deactivate(
            id_token='token-b',
            body={
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_a',
                'bindingGeneration': 3,
            },
        )
        self.assertEqual(other['outcome'], 'not_found')
        self.assertTrue(self.storage.get(path).data['active'])
        self.assertEqual(self.storage.get(path).data['ownerUid'], 'caretaker_a')

    def test_owner_deactivates_after_profile_inactivity_role_change_or_removal(self):
        """Upsert still requires an active caretaker. Deactivate does not.

        Proves an authenticated owner can exact-generation deactivate after the
        profile is inactive, the role is no longer caretaker, or the profile
        document is gone. Proves unauthenticated, foreign-uid, and stale
        generation requests do not change that registration or release ownership.
        """
        inactive = self.bridge.upsert(
            id_token='token-a',
            body=_upsert_body(
                installationId='inst_inactive',
                registrationToken='synthetic-fcm-token-inactive',
            ),
        )
        role_changed = self.bridge.upsert(
            id_token='token-a',
            body=_upsert_body(
                installationId='inst_role',
                registrationToken='synthetic-fcm-token-role',
            ),
        )
        removed = self.bridge.upsert(
            id_token='token-a',
            body=_upsert_body(
                installationId='inst_removed',
                registrationToken='synthetic-fcm-token-removed',
            ),
        )
        inactive_path = device_registration_path(
            'caretaker_a', inactive['registrationDocId']
        )
        role_path = device_registration_path(
            'caretaker_a', role_changed['registrationDocId']
        )
        removed_path = device_registration_path(
            'caretaker_a', removed['registrationDocId']
        )

        with self.assertRaises(BridgeError) as unauthenticated:
            self.bridge.deactivate(
                id_token='not-a-session',
                body=_deactivate_body(installationId='inst_inactive'),
            )
        self.assertEqual(unauthenticated.exception.code, 'unauthenticated')
        with self.assertRaises(BridgeError) as uid_mismatch:
            self.bridge.deactivate(
                id_token='token-b',
                body=_deactivate_body(
                    installationId='inst_inactive', ownerUid='caretaker_a'
                ),
            )
        self.assertEqual(uid_mismatch.exception.code, 'uid_mismatch')
        foreign = self.bridge.deactivate(
            id_token='token-b',
            body=_deactivate_body(
                installationId='inst_inactive', ownerUid='caretaker_b'
            ),
        )
        self.assertEqual(foreign['outcome'], 'not_found')
        self.assertTrue(self.storage.get(inactive_path).data['active'])

        _rewrite_profile(self.storage, 'caretaker_a', status='inactive')
        with self.assertRaises(BridgeError) as still_inactive:
            self.bridge.upsert(
                id_token='token-a',
                body=_upsert_body(
                    installationId='inst_new',
                    registrationToken='synthetic-fcm-token-new',
                ),
            )
        self.assertEqual(still_inactive.exception.code, 'profile_ineligible')
        stale = self.bridge.deactivate(
            id_token='token-a',
            body=_deactivate_body(installationId='inst_inactive', bindingGeneration=2),
        )
        self.assertEqual(stale['outcome'], 'generation_mismatch')
        self.assertTrue(self.storage.get(inactive_path).data['active'])
        self.assertEqual(self.storage.get(inactive_path).data['bindingGeneration'], 1)
        cleaned = self.bridge.deactivate(
            id_token='token-a',
            body=_deactivate_body(installationId='inst_inactive', bindingGeneration=1),
        )
        self.assertEqual(cleaned['outcome'], 'deactivated')
        self.assertFalse(self.storage.get(inactive_path).data['active'])
        self._assert_token_still_owned('synthetic-fcm-token-inactive', 'inst_inactive')

        _rewrite_profile(self.storage, 'caretaker_a', role='patient', status='active')
        with self.assertRaises(BridgeError) as patient_upsert:
            self.bridge.upsert(
                id_token='token-a',
                body=_upsert_body(
                    installationId='inst_role',
                    registrationToken='synthetic-fcm-token-role',
                ),
            )
        self.assertEqual(patient_upsert.exception.code, 'profile_ineligible')
        role_result = self.bridge.deactivate(
            id_token='token-a',
            body=_deactivate_body(installationId='inst_role', bindingGeneration=1),
        )
        self.assertEqual(role_result['outcome'], 'deactivated')
        self.assertFalse(self.storage.get(role_path).data['active'])
        self._assert_token_still_owned('synthetic-fcm-token-role', 'inst_role')

        self.storage._docs.pop('users/caretaker_a')
        self.storage._versions.pop('users/caretaker_a', None)
        self.assertIsNone(self.storage.get('users/caretaker_a'))
        with self.assertRaises(BridgeError) as missing_upsert:
            self.bridge.upsert(
                id_token='token-a',
                body=_upsert_body(
                    installationId='inst_removed',
                    registrationToken='synthetic-fcm-token-removed',
                ),
            )
        self.assertEqual(missing_upsert.exception.code, 'profile_ineligible')
        removed_result = self.bridge.deactivate(
            id_token='token-a',
            body=_deactivate_body(installationId='inst_removed', bindingGeneration=1),
        )
        self.assertEqual(removed_result['outcome'], 'deactivated')
        self.assertFalse(self.storage.get(removed_path).data['active'])
        self._assert_token_still_owned('synthetic-fcm-token-removed', 'inst_removed')
        self.assertTrue(self.storage.get(role_path).data['ownerUid'] == 'caretaker_a')

    def _assert_token_still_owned(self, token: str, installation_id: str) -> None:
        ownership = self.storage.get(
            token_ownership_path(
                project_id=PROJECT, fingerprint=token_fingerprint(token)
            )
        )
        assert ownership is not None
        self.assertEqual(ownership.data['ownerUid'], 'caretaker_a')
        self.assertEqual(ownership.data['installationId'], installation_id)
        with self.assertRaises(BridgeError) as claimed:
            self.bridge.upsert(
                id_token='token-b',
                body=_upsert_body(
                    ownerUid='caretaker_b',
                    installationId='inst_b',
                    registrationToken=token,
                ),
            )
        self.assertEqual(claimed.exception.code, 'ownership_conflict')


class TokenConsistencyTests(unittest.TestCase):
    """Lookup is stubbed so these cases do not depend on Auth emulator behavior.

    A returned localId from the stub models the installed emulator accepting an
    unsigned token. Rejection after that return is this bridge's consistency
    check. None of these tests prove a signature or that a token was issued.
    """

    def _verifier(self, lookup):
        return EmulatorAccountsLookupVerifier(
            project_id=PROJECT,
            auth_emulator_host='127.0.0.1:9260',
            now=lambda: T0,
            lookup_response=lookup,
        )

    def _accepting_lookup(self):
        calls = []

        def lookup(token: str):
            calls.append(token)
            return {'users': [{'localId': 'caretaker_a'}]}

        return calls, lookup

    def test_consistent_unsigned_token_returns_lookup_uid_not_a_signature_proof(self):
        """Proves a consistent unsigned token is accepted only as lookup localId.

        The stub resolves the existing account. The returned caller is that
        localId. This does not prove issuance or cryptographic authenticity.
        """
        calls, lookup = self._accepting_lookup()
        with patch(
            'ai.runtime.records.push_registration_bridge.urllib.request.build_opener',
            side_effect=AssertionError('network client constructed'),
        ):
            verifier = self._verifier(lookup)
            uid = verifier.verify(_unsigned_jwt(_consistent_claims()))
        self.assertEqual(uid, 'caretaker_a')
        self.assertEqual(len(calls), 1)

    def test_wrong_audience_rejected_after_lookup_resolves_existing_account(self):
        """Proves aud other than the configured project is unauthenticated.

        Lookup still returns caretaker_a. The lookup uid is not authorized.
        This does not prove the emulator itself rejected the audience.
        """
        calls, lookup = self._accepting_lookup()
        token = _unsigned_jwt(_consistent_claims(aud='demo-efrps-records'))
        with self.assertRaises(BridgeError) as caught:
            self._verifier(lookup).verify(token)
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertEqual(calls, [token])

    def test_wrong_issuer_rejected_after_lookup_resolves_existing_account(self):
        """Proves iss other than the configured emulator issuer is unauthenticated.

        Lookup still returns caretaker_a. This does not prove signature rejection.
        """
        calls, lookup = self._accepting_lookup()
        token = _unsigned_jwt(
            _consistent_claims(iss='https://securetoken.google.com/other-project')
        )
        with self.assertRaises(BridgeError) as caught:
            self._verifier(lookup).verify(token)
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertEqual(calls, [token])

    def test_expired_token_rejected_after_lookup_resolves_existing_account(self):
        """Proves exp at or before the bridge clock is unauthenticated.

        Lookup still returns caretaker_a, including for an already expired
        unsigned token. This does not prove the emulator enforces exp.
        """
        calls, lookup = self._accepting_lookup()
        token = _unsigned_jwt(_consistent_claims(exp=int(T0.timestamp()) - 1))
        with self.assertRaises(BridgeError) as caught:
            self._verifier(lookup).verify(token)
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertEqual(calls, [token])

    def test_identity_disagreement_authorizes_neither_claim_nor_lookup_uid(self):
        """Proves disagreeing sub, user_id, and lookup localId do not authorize.

        Lookup returns caretaker_a while the claims name caretaker_b. Neither
        uid becomes the caller. Decoded claims are not an authorization source.
        """
        calls, lookup = self._accepting_lookup()
        token = _unsigned_jwt(
            _consistent_claims(sub='caretaker_b', user_id='caretaker_b')
        )
        with self.assertRaises(BridgeError) as caught:
            self._verifier(lookup).verify(token)
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertEqual(calls, [token])

    def test_split_sub_and_user_id_are_rejected_when_lookup_matches_user_id(self):
        """Proves sub and user_id must agree even when lookup matches user_id.

        Lookup returns caretaker_a, which equals user_id, while sub is
        caretaker_b. The request stays unauthenticated.
        """
        _calls, lookup = self._accepting_lookup()
        token = _unsigned_jwt(
            _consistent_claims(sub='caretaker_b', user_id='caretaker_a')
        )
        with self.assertRaises(BridgeError) as caught:
            self._verifier(lookup).verify(token)
        self.assertEqual(caught.exception.code, 'unauthenticated')

    def test_unsupported_tenant_rejected_after_lookup_resolves_existing_account(self):
        """Proves a non-empty firebase.tenant is unauthenticated.

        Lookup still returns caretaker_a. This project has no tenant support.
        """
        calls, lookup = self._accepting_lookup()
        token = _unsigned_jwt(
            _consistent_claims(
                firebase={'sign_in_provider': 'password', 'tenant': 'tenant-a'}
            )
        )
        with self.assertRaises(BridgeError) as caught:
            self._verifier(lookup).verify(token)
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertEqual(calls, [token])

    def test_valid_claims_without_a_resolved_account_do_not_authorize(self):
        """Proves decoded claims alone never authorize a request.

        The claims match the configured audience, issuer, expiry, and identity.
        Lookup returns no user, so the claim uid is not the caller.
        """
        def lookup(_token: str):
            return {'sub': 'caretaker_a', 'user_id': 'caretaker_a'}

        with self.assertRaises(BridgeError) as caught:
            self._verifier(lookup).verify(_unsigned_jwt(_consistent_claims()))
        self.assertEqual(caught.exception.code, 'unauthenticated')


class DedicatedStartupTests(unittest.TestCase):
    def test_exact_stack_config_does_not_construct_clients(self):
        """Proves destination validation returns before any emulator client exists."""
        with patch(
            'ai.runtime.records.push_registration_bridge.EmulatorFirestoreStorage',
            side_effect=AssertionError('firestore client'),
        ) as firestore, patch(
            'ai.runtime.records.push_registration_bridge.EmulatorAccountsLookupVerifier',
            side_effect=AssertionError('auth client'),
        ) as auth:
            config = require_dedicated_bridge_config(
                project_id=PROJECT,
                auth_emulator_host='127.0.0.1:9260',
                firestore_emulator_host='127.0.0.1:8260',
            )
        firestore.assert_not_called()
        auth.assert_not_called()
        self.assertEqual(config.project_id, PROJECT)
        self.assertEqual(config.auth_emulator_host, '127.0.0.1:9260')
        self.assertEqual(config.firestore_emulator_host, '127.0.0.1:8260')
        self.assertEqual(config.bind_host, '127.0.0.1')
        self.assertEqual(config.bind_port, 18260)

    def test_other_destinations_rejected_before_clients_or_sockets(self):
        """Proves the executable launcher rejects other stacks before clients.

        Includes the caretaker-inbox Auth port 9250, other demo Firestore ports,
        a live project, a live host, and a non-loopback bind. No storage client,
        lookup client, or listening socket is constructed.
        """
        with patch(
            'ai.runtime.records.push_registration_bridge.EmulatorFirestoreStorage',
            side_effect=AssertionError('firestore client'),
        ) as firestore, patch(
            'ai.runtime.records.push_registration_bridge.EmulatorAccountsLookupVerifier',
            side_effect=AssertionError('auth client'),
        ) as auth, patch(
            'ai.runtime.records.push_registration_bridge.serve_registration_bridge',
            side_effect=AssertionError('socket'),
        ) as serve:
            rejected = (
                {
                    'project_id': PROJECT,
                    'auth_emulator_host': '127.0.0.1:9250',
                    'firestore_emulator_host': '127.0.0.1:8260',
                },
                {
                    'project_id': PROJECT,
                    'auth_emulator_host': '127.0.0.1:9099',
                    'firestore_emulator_host': '127.0.0.1:8260',
                },
                {
                    'project_id': PROJECT,
                    'auth_emulator_host': '127.0.0.1:9260',
                    'firestore_emulator_host': '127.0.0.1:8250',
                },
                {
                    'project_id': PROJECT,
                    'auth_emulator_host': '127.0.0.1:9260',
                    'firestore_emulator_host': '127.0.0.1:8080',
                },
                {
                    'project_id': 'efrps-development-35b58',
                    'auth_emulator_host': '127.0.0.1:9260',
                    'firestore_emulator_host': '127.0.0.1:8260',
                },
                {
                    'project_id': 'demo-efrps-records',
                    'auth_emulator_host': '127.0.0.1:9260',
                    'firestore_emulator_host': '127.0.0.1:8260',
                },
                {
                    'project_id': PROJECT,
                    'auth_emulator_host': 'securetoken.google.com:443',
                    'firestore_emulator_host': '127.0.0.1:8260',
                },
                {
                    'project_id': PROJECT,
                    'auth_emulator_host': '127.0.0.1:9260',
                    'firestore_emulator_host': '127.0.0.1:8260',
                    'bind_host': '0.0.0.0',
                },
            )
            for kwargs in rejected:
                with self.subTest(**kwargs):
                    with self.assertRaises(PublicationValidationError):
                        launch_dedicated_registration_bridge(**kwargs)
        firestore.assert_not_called()
        auth.assert_not_called()
        serve.assert_not_called()


class HttpSanitizationTests(unittest.TestCase):
    def test_http_error_does_not_echo_bearer_token(self):
        storage = InMemoryRecordStorage()
        bridge = PushRegistrationBridge(
            project_id=PROJECT,
            storage=storage,
            verifier=MapVerifier({}),
            now=lambda: T0,
        )
        server, _thread = start_registration_bridge_thread(bridge, port=0)
        try:
            port = server.server_address[1]
            secret = 'synthetic-bearer-secret'
            request = urllib.request.Request(
                f'http://127.0.0.1:{port}/v1/device-registrations:upsert',
                data=json.dumps(_upsert_body()).encode('utf-8'),
                headers={
                    'Content-Type': 'application/json',
                    'Authorization': f'Bearer {secret}',
                },
                method='POST',
            )
            with self.assertRaises(urllib.error.HTTPError) as caught:
                urllib.request.urlopen(request, timeout=5)
            body = caught.exception.read().decode('utf-8')
            self.assertEqual(caught.exception.code, 401)
            self.assertEqual(json.loads(body), {'error': 'unauthenticated'})
            self.assertNotIn(secret, body)
            self.assertNotIn('Authorization', body)
        finally:
            server.shutdown()
            server.server_close()


if __name__ == '__main__':
    unittest.main()
