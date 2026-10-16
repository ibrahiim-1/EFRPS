"""HTTP + Auth/Firestore emulator evidence for the registration bridge.

Requires the isolated loopback emulators on 127.0.0.1:9260 (Auth) and
127.0.0.1:8260 (Firestore). Refuses every other destination. Synthetic
registration tokens only.

Auth emulator accounts:lookup success is account-resolution evidence only.
It does not prove the emulator issued the token, that a signature is valid,
or that the caller possesses an FCM token. The HTTP service is started through
the dedicated launcher, which accepts only this project's 9260/8260 stack.
"""

from __future__ import annotations

import base64
import json
import os
import sys
import threading
import unittest
import urllib.error
import urllib.request
from datetime import datetime, timezone

from ai.runtime.records.caretaker_emergency_alert_push import (
    device_registration_path,
    token_fingerprint,
    token_ownership_path,
)
from ai.runtime.records.emulator_storage import (
    EmulatorFirestoreStorage,
    format_emulator_netloc,
    require_emulator_destination,
)
from ai.runtime.records.push_registration_bridge import (
    launch_dedicated_registration_bridge,
)
from ai.runtime.records.storage import WriteOp

PROJECT = 'demo-efrps-accounts'
APP = 'com.example.efrps_mobile'
AUTH_HOST = '127.0.0.1:9260'
FIRESTORE_HOST = '127.0.0.1:8260'
TOKEN_A = 'synthetic-fcm-token-bridge-a'
TOKEN_A2 = 'synthetic-fcm-token-bridge-a2'


def _require_isolated_emulator(raw: str, expected: str, label: str) -> None:
    _project, hostname, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=raw
    )
    actual = format_emulator_netloc(hostname, port)
    if actual != expected:
        raise RuntimeError(
            f'{label} must be the isolated endpoint {expected}, got {actual}. '
            'Refusing to use another demo stack.'
        )


def _refuse_foreign_project() -> None:
    for key in ('GCLOUD_PROJECT', 'GOOGLE_CLOUD_PROJECT', 'FIREBASE_PROJECT'):
        value = (os.environ.get(key) or '').strip()
        if value and value != PROJECT:
            raise RuntimeError(
                f'{key}={value!r} is not the demo project. Refusing credential '
                'or live-project fallback.'
            )


def _http_json(method: str, url: str, body: dict | None = None, headers: dict | None = None):
    data = None if body is None else json.dumps(body).encode('utf-8')
    request = urllib.request.Request(
        url,
        data=data,
        headers=headers or {'Content-Type': 'application/json'},
        method=method,
    )
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(request, timeout=20) as response:
            raw = response.read().decode('utf-8')
            return response.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode('utf-8')
        try:
            payload = json.loads(raw) if raw else None
        except json.JSONDecodeError:
            payload = {'raw': raw}
        return exc.code, payload


def _sign_up(email: str) -> dict[str, str]:
    _project, hostname, port = require_emulator_destination(
        project_id=PROJECT, emulator_host=os.environ['FIREBASE_AUTH_EMULATOR_HOST']
    )
    netloc = format_emulator_netloc(hostname, port)
    status, payload = _http_json(
        'POST',
        (
            f'http://{netloc}/identitytoolkit.googleapis.com/v1/'
            f'accounts:signUp?key=fake-api-key'
        ),
        {
            'email': email,
            'password': 'synthetic-auth-password',
            'returnSecureToken': True,
        },
    )
    if status not in (200, 201) or not payload or not payload.get('idToken'):
        raise RuntimeError(f'Auth emulator sign-up failed for {email}: {status}')
    return {
        'uid': str(payload['localId']),
        'idToken': str(payload['idToken']),
        'email': email,
    }


def _seed_profile(storage: EmulatorFirestoreStorage, uid: str, email: str, role: str, status: str) -> None:
    storage.commit(
        [
            WriteOp(
                path=f'users/{uid}',
                data={
                    'displayName': role,
                    'email': email,
                    'role': role,
                    'status': status,
                },
                require_absent=True,
            )
        ]
    )


def _unsigned_jwt(payload: dict) -> str:
    def part(value: dict) -> str:
        raw = json.dumps(value, separators=(',', ':')).encode('utf-8')
        return base64.urlsafe_b64encode(raw).decode('ascii').rstrip('=')

    return part({'alg': 'none', 'typ': 'JWT'}) + '.' + part(payload) + '.'


def _forged_jwt() -> str:
    """Incomplete token for an account that was never created.

    A 401 here does not prove rejection of a well-formed token for an
    existing account.
    """
    return _unsigned_jwt({
        'aud': PROJECT,
        'sub': 'caretaker_forged',
        'user_id': 'caretaker_forged',
    })


def _existing_account_token(uid: str, **overrides) -> str:
    now = int(datetime.now(timezone.utc).timestamp())
    payload = {
        'aud': PROJECT,
        'iss': f'https://securetoken.google.com/{PROJECT}',
        'sub': uid,
        'user_id': uid,
        'iat': now,
        'exp': now + 3600,
        'firebase': {'sign_in_provider': 'password'},
    }
    payload.update(overrides)
    return _unsigned_jwt(payload)


def _accounts_lookup(token: str) -> tuple[int, dict | None]:
    auth = os.environ['FIREBASE_AUTH_EMULATOR_HOST']
    return _http_json(
        'POST',
        (
            f'http://{auth}/identitytoolkit.googleapis.com/v1/'
            'accounts:lookup?key=fake-api-key'
        ),
        {'idToken': token},
    )


def _update_profile(storage: EmulatorFirestoreStorage, uid: str, **fields) -> None:
    stored = storage.get(f'users/{uid}')
    if stored is None:
        raise RuntimeError(f'missing profile users/{uid}')
    data = dict(stored.data)
    data.update(fields)
    storage.commit(
        [WriteOp(path=f'users/{uid}', data=data, expected_version=stored.version)]
    )


def _delete_profile(storage: EmulatorFirestoreStorage, uid: str) -> None:
    status, payload = storage._request('DELETE', f'{storage._base}/users/{uid}')
    if status not in (200, 204):
        raise RuntimeError(f'profile delete failed: {status} {payload}')


class EmulatorBridgeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        _refuse_foreign_project()
        auth = os.environ.get('FIREBASE_AUTH_EMULATOR_HOST', '')
        firestore = os.environ.get('FIRESTORE_EMULATOR_HOST', '')
        if not auth or not firestore:
            raise RuntimeError(
                'FIREBASE_AUTH_EMULATOR_HOST and FIRESTORE_EMULATOR_HOST are '
                'required. Do not default to a saved demo stack.'
            )
        _require_isolated_emulator(auth, AUTH_HOST, 'Auth emulator')
        _require_isolated_emulator(firestore, FIRESTORE_HOST, 'Firestore emulator')
        cls.caretaker = _sign_up('push-bridge-caretaker@example.com')
        cls.other = _sign_up('push-bridge-other@example.com')
        cls.patient = _sign_up('push-bridge-patient@example.com')
        cls.inactive = _sign_up('push-bridge-inactive@example.com')
        cls.missing = _sign_up('push-bridge-missing@example.com')
        started = launch_dedicated_registration_bridge(
            project_id=PROJECT,
            auth_emulator_host=auth,
            firestore_emulator_host=firestore,
            bind_port=0,
        )
        cls.server = started.server
        cls._thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls._thread.start()
        cls.storage = started.bridge.storage
        _seed_profile(
            cls.storage, cls.caretaker['uid'], cls.caretaker['email'], 'caretaker', 'active'
        )
        _seed_profile(
            cls.storage, cls.other['uid'], cls.other['email'], 'caretaker', 'active'
        )
        _seed_profile(
            cls.storage, cls.patient['uid'], cls.patient['email'], 'patient', 'active'
        )
        _seed_profile(
            cls.storage, cls.inactive['uid'], cls.inactive['email'], 'caretaker', 'inactive'
        )
        host, port = cls.server.server_address[:2]
        cls.base = f'http://{host}:{port}'

    @classmethod
    def tearDownClass(cls):
        server = getattr(cls, 'server', None)
        if server is not None:
            server.shutdown()
            server.server_close()

    def _post(self, path: str, token: str, body: dict) -> tuple[int, dict]:
        status, payload = _http_json(
            'POST',
            self.base + path,
            body,
            headers={
                'Content-Type': 'application/json',
                'Authorization': f'Bearer {token}',
            },
        )
        self.assertIsInstance(payload, dict)
        text = json.dumps(payload)
        self.assertNotIn(token, text)
        self.assertNotIn('registrationToken', payload)
        self.assertNotIn('Authorization', text)
        return status, payload

    def _registration_body(self, user: dict[str, str], **overrides) -> dict:
        body = {
            'projectId': PROJECT,
            'androidAppId': APP,
            'installationId': 'inst_bridge',
            'registrationToken': TOKEN_A,
            'ownerUid': user['uid'],
        }
        body.update(overrides)
        return body

    def test_http_emulator_registration_contract(self):
        """One ordered HTTP contract against the dedicated Auth and Firestore emulators.

        The incomplete forged token only proves that a nonexistent account is
        unauthenticated. Later adversarial cases call accounts:lookup directly
        and require it to resolve the existing caretaker before the bridge 401.
        Those 401s prove the service does not authorize a lookup hit whose
        audience, issuer, expiry, or identity disagrees. They do not prove
        cryptographic authenticity.
        """
        attempts = self.storage.commit_attempts
        status, forged = self._post(
            '/v1/device-registrations:upsert',
            _forged_jwt(),
            self._registration_body(self.caretaker),
        )
        self.assertEqual(status, 401)
        self.assertEqual(forged, {'error': 'unauthenticated'})
        status, garbage = self._post(
            '/v1/device-registrations:upsert',
            'not-an-emulator-token',
            self._registration_body(self.caretaker),
        )
        self.assertEqual(status, 401)
        self.assertEqual(self.storage.commit_attempts, attempts)
        self._assert_lookup_hit_still_unauthenticated(
            _existing_account_token(self.caretaker['uid'], aud='demo-efrps-records'),
            self.caretaker['uid'],
        )
        self._assert_lookup_hit_still_unauthenticated(
            _existing_account_token(
                self.caretaker['uid'],
                iss='https://securetoken.google.com/other-project',
            ),
            self.caretaker['uid'],
        )
        expired_at = int(datetime.now(timezone.utc).timestamp()) - 60
        self._assert_lookup_hit_still_unauthenticated(
            _existing_account_token(self.caretaker['uid'], exp=expired_at),
            self.caretaker['uid'],
        )
        self._assert_lookup_hit_still_unauthenticated(
            _existing_account_token(
                self.caretaker['uid'],
                sub=self.other['uid'],
                user_id=self.caretaker['uid'],
            ),
            self.caretaker['uid'],
        )

        status, mismatch = self._post(
            '/v1/device-registrations:upsert',
            self.caretaker['idToken'],
            self._registration_body(self.caretaker, ownerUid=self.other['uid']),
        )
        self.assertEqual(status, 403)
        self.assertEqual(mismatch['error'], 'uid_mismatch')

        for user, code in (
            (self.patient, 'profile_ineligible'),
            (self.inactive, 'profile_ineligible'),
            (self.missing, 'profile_ineligible'),
        ):
            denied_status, denied = self._post(
                '/v1/device-registrations:upsert',
                user['idToken'],
                self._registration_body(user, installationId=f"inst_{user['uid'][:8]}"),
            )
            self.assertEqual(denied_status, 403, denied)
            self.assertEqual(denied['error'], code)

        status, created = self._post(
            '/v1/device-registrations:upsert',
            self.caretaker['idToken'],
            self._registration_body(self.caretaker),
        )
        self.assertEqual(status, 200, created)
        self.assertEqual(created['bindingGeneration'], 1)
        self.assertEqual(created['ownerUid'], self.caretaker['uid'])
        self.assertTrue(created['active'])
        path = device_registration_path(self.caretaker['uid'], created['registrationDocId'])
        stored = self.storage.get(path)
        assert stored is not None
        self.assertEqual(stored.data['registrationToken'], TOKEN_A)

        status, retry = self._post(
            '/v1/device-registrations:upsert',
            self.caretaker['idToken'],
            self._registration_body(self.caretaker),
        )
        self.assertEqual(status, 200, retry)
        self.assertEqual(retry['bindingGeneration'], 1)

        status, conflict = self._post(
            '/v1/device-registrations:upsert',
            self.other['idToken'],
            self._registration_body(
                self.other,
                installationId='inst_other',
                registrationToken=TOKEN_A,
            ),
        )
        self.assertEqual(status, 409, conflict)
        self.assertEqual(conflict['error'], 'ownership_conflict')
        self.assertTrue(self.storage.get(path).data['active'])
        ownership = self.storage.get(
            token_ownership_path(
                project_id=PROJECT, fingerprint=token_fingerprint(TOKEN_A)
            )
        )
        assert ownership is not None
        self.assertEqual(ownership.data['ownerUid'], self.caretaker['uid'])

        status, cross_install = self._post(
            '/v1/device-registrations:upsert',
            self.caretaker['idToken'],
            self._registration_body(
                self.caretaker,
                installationId='inst_bridge_other',
            ),
        )
        self.assertEqual(status, 409, cross_install)
        self.assertEqual(cross_install['error'], 'ownership_conflict')

        before_reg = self.storage.get(path).data
        fingerprint_a2 = token_fingerprint(TOKEN_A2)

        def collide(_ops):
            self.storage.fail_before_commit = None
            current = self.storage.get(path)
            assert current is not None
            data = dict(current.data)
            data['updatedAt'] = '2026-10-16T19:00:00.000000Z'
            self.storage.commit(
                [
                    WriteOp(
                        path=path,
                        data=data,
                        expected_version=current.version,
                    )
                ]
            )

        self.storage.fail_before_commit = collide
        status, raced = self._post(
            '/v1/device-registrations:upsert',
            self.caretaker['idToken'],
            self._registration_body(
                self.caretaker, registrationToken=TOKEN_A2
            ),
        )
        self.assertEqual(status, 409, raced)
        self.assertEqual(raced['error'], 'conflict')
        after = self.storage.get(path)
        assert after is not None
        self.assertEqual(after.data['registrationToken'], before_reg['registrationToken'])
        self.assertEqual(after.data['bindingGeneration'], before_reg['bindingGeneration'])
        self.assertTrue(after.data['active'])
        self.assertEqual(after.data['ownerUid'], self.caretaker['uid'])
        self.assertIsNone(
            self.storage.get(
                token_ownership_path(project_id=PROJECT, fingerprint=fingerprint_a2)
            )
        )
        owner_after = self.storage.get(
            token_ownership_path(
                project_id=PROJECT, fingerprint=token_fingerprint(TOKEN_A)
            )
        )
        assert owner_after is not None
        self.assertEqual(owner_after.data['ownerUid'], self.caretaker['uid'])
        self.assertEqual(owner_after.data['bindingGeneration'], 1)

        status, rotated = self._post(
            '/v1/device-registrations:upsert',
            self.caretaker['idToken'],
            self._registration_body(
                self.caretaker, registrationToken=TOKEN_A2
            ),
        )
        self.assertEqual(status, 200, rotated)
        self.assertEqual(rotated['bindingGeneration'], 2)

        status, stale = self._post(
            '/v1/device-registrations:deactivate',
            self.caretaker['idToken'],
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_bridge',
                'bindingGeneration': 1,
                'ownerUid': self.caretaker['uid'],
            },
        )
        self.assertEqual(status, 200, stale)
        self.assertFalse(stale['deactivated'])
        self.assertEqual(stale['outcome'], 'generation_mismatch')
        self.assertEqual(self.storage.get(path).data['bindingGeneration'], 2)
        self.assertTrue(self.storage.get(path).data['active'])

        status, foreign = self._post(
            '/v1/device-registrations:deactivate',
            self.other['idToken'],
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_bridge',
                'bindingGeneration': 2,
                'ownerUid': self.other['uid'],
            },
        )
        self.assertEqual(status, 200, foreign)
        self.assertEqual(foreign['outcome'], 'not_found')
        self.assertTrue(self.storage.get(path).data['active'])

        status, deactivated = self._post(
            '/v1/device-registrations:deactivate',
            self.caretaker['idToken'],
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_bridge',
                'bindingGeneration': 2,
            },
        )
        self.assertEqual(status, 200, deactivated)
        self.assertTrue(deactivated['deactivated'])
        self.assertEqual(deactivated['outcome'], 'deactivated')
        self.assertFalse(self.storage.get(path).data['active'])
        self.assertNotIn(TOKEN_A2, json.dumps(deactivated))
        self._profile_transition_cleanup()

    def _assert_lookup_hit_still_unauthenticated(self, token: str, uid: str) -> None:
        """Proves emulator lookup resolved uid and the bridge still wrote nothing.

        The direct lookup 200 is the emulator accepting this unsigned token for
        an existing account. The following bridge 401 is the service refusing
        that lookup hit. It is not a signature check.
        """
        looked_up, lookup_body = _accounts_lookup(token)
        self.assertEqual(looked_up, 200, lookup_body)
        assert isinstance(lookup_body, dict)
        users = lookup_body.get('users')
        self.assertIsInstance(users, list)
        self.assertEqual(users[0].get('localId'), uid)
        attempts = self.storage.commit_attempts
        status, denied = self._post(
            '/v1/device-registrations:upsert',
            token,
            self._registration_body(self.caretaker),
        )
        self.assertEqual(status, 401, denied)
        self.assertEqual(denied, {'error': 'unauthenticated'})
        self.assertEqual(self.storage.commit_attempts, attempts)

    def _profile_transition_cleanup(self) -> None:
        """Proves HTTP cleanup after inactivity, role change, and profile removal.

        Each registration is created while the caretaker profile is active.
        Unauthenticated, foreign, and stale requests leave it active. Exact
        generation cleanup does not release token ownership.
        """
        created = {}
        for installation_id, token in (
            ('inst_cleanup', 'synthetic-fcm-token-bridge-cleanup'),
            ('inst_role', 'synthetic-fcm-token-bridge-role'),
            ('inst_removed', 'synthetic-fcm-token-bridge-removed'),
        ):
            status, body = self._post(
                '/v1/device-registrations:upsert',
                self.caretaker['idToken'],
                self._registration_body(
                    self.caretaker,
                    installationId=installation_id,
                    registrationToken=token,
                ),
            )
            self.assertEqual(status, 200, body)
            self.assertEqual(body['bindingGeneration'], 1)
            created[installation_id] = body
        cleanup_path = device_registration_path(
            self.caretaker['uid'], created['inst_cleanup']['registrationDocId']
        )
        role_path = device_registration_path(
            self.caretaker['uid'], created['inst_role']['registrationDocId']
        )
        removed_path = device_registration_path(
            self.caretaker['uid'], created['inst_removed']['registrationDocId']
        )

        status, unauthenticated = _http_json(
            'POST',
            self.base + '/v1/device-registrations:deactivate',
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_cleanup',
                'bindingGeneration': 1,
            },
            headers={'Content-Type': 'application/json'},
        )
        self.assertEqual(status, 401, unauthenticated)
        self.assertTrue(self.storage.get(cleanup_path).data['active'])

        status, foreign = self._post(
            '/v1/device-registrations:deactivate',
            self.other['idToken'],
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_cleanup',
                'bindingGeneration': 1,
                'ownerUid': self.other['uid'],
            },
        )
        self.assertEqual(status, 200, foreign)
        self.assertEqual(foreign['outcome'], 'not_found')
        self.assertTrue(self.storage.get(cleanup_path).data['active'])

        _update_profile(self.storage, self.caretaker['uid'], status='inactive')
        status, denied_upsert = self._post(
            '/v1/device-registrations:upsert',
            self.caretaker['idToken'],
            self._registration_body(
                self.caretaker,
                installationId='inst_after_inactive',
                registrationToken='synthetic-fcm-token-bridge-after-inactive',
            ),
        )
        self.assertEqual(status, 403, denied_upsert)
        self.assertEqual(denied_upsert['error'], 'profile_ineligible')
        status, stale = self._post(
            '/v1/device-registrations:deactivate',
            self.caretaker['idToken'],
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_cleanup',
                'bindingGeneration': 2,
            },
        )
        self.assertEqual(status, 200, stale)
        self.assertEqual(stale['outcome'], 'generation_mismatch')
        self.assertTrue(self.storage.get(cleanup_path).data['active'])
        status, cleaned = self._post(
            '/v1/device-registrations:deactivate',
            self.caretaker['idToken'],
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_cleanup',
                'bindingGeneration': 1,
            },
        )
        self.assertEqual(status, 200, cleaned)
        self.assertEqual(cleaned['outcome'], 'deactivated')
        self.assertFalse(self.storage.get(cleanup_path).data['active'])
        self._assert_ownership_retained(
            'synthetic-fcm-token-bridge-cleanup', 'inst_cleanup'
        )

        _update_profile(
            self.storage, self.caretaker['uid'], role='patient', status='active'
        )
        status, role_cleaned = self._post(
            '/v1/device-registrations:deactivate',
            self.caretaker['idToken'],
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_role',
                'bindingGeneration': 1,
            },
        )
        self.assertEqual(status, 200, role_cleaned)
        self.assertEqual(role_cleaned['outcome'], 'deactivated')
        self.assertFalse(self.storage.get(role_path).data['active'])
        self._assert_ownership_retained(
            'synthetic-fcm-token-bridge-role', 'inst_role'
        )

        _delete_profile(self.storage, self.caretaker['uid'])
        self.assertIsNone(self.storage.get(f"users/{self.caretaker['uid']}"))
        status, removed = self._post(
            '/v1/device-registrations:deactivate',
            self.caretaker['idToken'],
            {
                'projectId': PROJECT,
                'androidAppId': APP,
                'installationId': 'inst_removed',
                'bindingGeneration': 1,
            },
        )
        self.assertEqual(status, 200, removed)
        self.assertEqual(removed['outcome'], 'deactivated')
        self.assertFalse(self.storage.get(removed_path).data['active'])
        self._assert_ownership_retained(
            'synthetic-fcm-token-bridge-removed', 'inst_removed'
        )

    def _assert_ownership_retained(self, token: str, installation_id: str) -> None:
        ownership = self.storage.get(
            token_ownership_path(
                project_id=PROJECT, fingerprint=token_fingerprint(token)
            )
        )
        assert ownership is not None
        self.assertEqual(ownership.data['ownerUid'], self.caretaker['uid'])
        self.assertEqual(ownership.data['installationId'], installation_id)
        status, conflict = self._post(
            '/v1/device-registrations:upsert',
            self.other['idToken'],
            self._registration_body(
                self.other,
                installationId='inst_other_claim',
                registrationToken=token,
            ),
        )
        self.assertEqual(status, 409, conflict)
        self.assertEqual(conflict['error'], 'ownership_conflict')


if __name__ == '__main__':
    result = unittest.main(exit=False)
    sys.exit(0 if result.result.wasSuccessful() else 1)
