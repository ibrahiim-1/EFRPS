"""Production Auth verifier checks.

Cryptographic tests call firebase_admin.auth.verify_id_token and supply a
local certificate response. Mocked tests replace that SDK call and only
check our error mapping. Neither test contacts Google or loads a real key.

Run from ``EFRPS/``:

  python -m ai.verification.verify_production_auth_verifier
"""

from __future__ import annotations

import base64
import json
import os
import sys
import time
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

import firebase_admin
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID
from firebase_admin import _token_gen, _user_mgt
from google.auth.credentials import Credentials

from ai.runtime.records.production_auth_verifier import (
    PRODUCTION_AUTH_APP_NAME,
    PRODUCTION_AUTH_HTTP_TIMEOUT_SECONDS,
    PRODUCTION_AUTH_PROJECT_ID,
    ProductionAuthRejected,
    ProductionFirebaseIdTokenVerifier,
    VerifiedFirebaseIdentity,
)
from ai.runtime.records.push_registration_bridge import (
    DEDICATED_AUTH_EMULATOR,
    DEDICATED_FIRESTORE_EMULATOR,
    DEDICATED_PROJECT_ID,
)

_ISSUER = f'https://securetoken.google.com/{PRODUCTION_AUTH_PROJECT_ID}'
_UID = 'caretakerUid1'
_EMAIL = 'person-SECRET@example.com'
_OTHER_PROJECT = 'other-project-SECRET'
_MESSAGING_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging'


class _ExplicitCredential(Credentials):
    """Non-refreshing credential. It is not a service-account file."""

    def __init__(self, project_id: str | None = None, scopes=None) -> None:
        super().__init__()
        self.token = 'test-only-access-token'
        self.expiry = datetime.now(timezone.utc) + timedelta(hours=1)
        self.project_id = project_id
        self.scopes = scopes
        self.refresh_calls = 0

    def refresh(self, request) -> None:
        self.refresh_calls += 1
        raise AssertionError('credential refresh')


class _CertResponse:
    def __init__(self, status: int, data: bytes) -> None:
        self.status = status
        self.data = data


class _CertificateRequest:
    def __init__(self, body: bytes, status: int = 200) -> None:
        self.body = body
        self.status = status
        self.urls: list[str] = []

    def __call__(self, url, method='GET', body=None, headers=None, timeout=None, **kwargs):
        self.urls.append(url)
        if url != _token_gen.ID_TOKEN_CERT_URI:
            raise AssertionError('certificate request left the pinned URL')
        return _CertResponse(self.status, self.body)


def _pem_certificate(key) -> str:
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, 'local-test')])
    now = datetime.now(timezone.utc)
    certificate = (
        x509.CertificateBuilder()
        .subject_name(name)
        .issuer_name(name)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - timedelta(minutes=1))
        .not_valid_after(now + timedelta(days=1))
        .sign(key, hashes.SHA256())
    )
    return certificate.public_bytes(serialization.Encoding.PEM).decode('ascii')


def _private_pem(key) -> bytes:
    return key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    )


def _claims(**overrides) -> dict:
    now = int(time.time())
    payload = {
        'iss': _ISSUER,
        'aud': PRODUCTION_AUTH_PROJECT_ID,
        'sub': _UID,
        'uid': _UID,
        'user_id': _UID,
        'iat': now,
        'exp': now + 3600,
        'auth_time': now,
        'firebase': {'sign_in_provider': 'password'},
    }
    payload.update(overrides)
    return payload


def _sign(key, claims: dict, *, kid: str = 'local-key') -> str:
    import jwt

    token = jwt.encode(claims, _private_pem(key), algorithm='RS256', headers={'kid': kid})
    if isinstance(token, bytes):
        return token.decode('ascii')
    return token


def _unsigned(claims: dict) -> str:
    header = base64.urlsafe_b64encode(b'{"alg":"none"}').decode('ascii').rstrip('=')
    body = base64.urlsafe_b64encode(
        json.dumps(claims).encode('utf-8')
    ).decode('ascii').rstrip('=')
    return f'{header}.{body}.'


def _delete_app() -> None:
    try:
        firebase_admin.delete_app(firebase_admin.get_app(PRODUCTION_AUTH_APP_NAME))
    except ValueError:
        return


class _BoundaryTests(unittest.TestCase):
    def tearDown(self) -> None:
        os.environ.pop('FIREBASE_AUTH_EMULATOR_HOST', None)
        _delete_app()

    def test_emulator_environment_rejects_before_sdk(self) -> None:
        os.environ['FIREBASE_AUTH_EMULATOR_HOST'] = '127.0.0.1:9260'
        credential = _ExplicitCredential(project_id=PRODUCTION_AUTH_PROJECT_ID)
        with patch('firebase_admin.initialize_app', side_effect=AssertionError('sdk')):
            with patch(
                'ai.runtime.records.production_auth_verifier.auth.verify_id_token',
                side_effect=AssertionError('verify'),
            ):
                with self.assertRaises(ProductionAuthRejected) as caught:
                    ProductionFirebaseIdTokenVerifier(credential)
        self.assertEqual(caught.exception.code, 'emulator_rejected')
        self.assertEqual(credential.refresh_calls, 0)
        self.assertNotIn('127.0.0.1', str(caught.exception))

    def test_wrong_credential_project_rejects_before_sdk(self) -> None:
        credential = _ExplicitCredential(project_id='demo-efrps-accounts')
        with patch('firebase_admin.initialize_app', side_effect=AssertionError('sdk')):
            with self.assertRaises(ProductionAuthRejected) as caught:
                ProductionFirebaseIdTokenVerifier(credential)
        self.assertEqual(caught.exception.code, 'project_rejected')
        self.assertEqual(credential.refresh_calls, 0)
        self.assertNotIn('demo-efrps-accounts', str(caught.exception))

    def test_fcm_only_scope_and_path_are_rejected_before_sdk(self) -> None:
        messaging = _ExplicitCredential(
            project_id=PRODUCTION_AUTH_PROJECT_ID,
            scopes=[_MESSAGING_SCOPE],
        )
        with patch('firebase_admin.initialize_app', side_effect=AssertionError('sdk')):
            with self.assertRaises(ProductionAuthRejected) as caught:
                ProductionFirebaseIdTokenVerifier(messaging)
        self.assertEqual(caught.exception.code, 'credential_rejected')
        with patch('firebase_admin.initialize_app', side_effect=AssertionError('sdk')):
            with self.assertRaises(ProductionAuthRejected) as caught:
                ProductionFirebaseIdTokenVerifier(Path('missing-secret.json'))
        self.assertEqual(caught.exception.code, 'credential_unavailable')

    def test_explicit_credential_ignores_application_default_path(self) -> None:
        os.environ['GOOGLE_APPLICATION_CREDENTIALS'] = r'C:\missing\efrps-fcm.json'
        self.addCleanup(os.environ.pop, 'GOOGLE_APPLICATION_CREDENTIALS', None)
        credential = _ExplicitCredential(project_id=PRODUCTION_AUTH_PROJECT_ID)
        verifier = ProductionFirebaseIdTokenVerifier(credential)
        self.assertIs(verifier.app.credential.get_credential(), credential)
        self.assertEqual(
            verifier.app.options.get('projectId'),
            PRODUCTION_AUTH_PROJECT_ID,
        )
        self.assertEqual(
            verifier.app.options.get('httpTimeout'),
            PRODUCTION_AUTH_HTTP_TIMEOUT_SECONDS,
        )
        self.assertEqual(credential.refresh_calls, 0)

    def test_emulator_set_after_init_does_not_verify(self) -> None:
        credential = _ExplicitCredential(project_id=PRODUCTION_AUTH_PROJECT_ID)
        verifier = ProductionFirebaseIdTokenVerifier(credential)
        os.environ['FIREBASE_AUTH_EMULATOR_HOST'] = '127.0.0.1:9260'
        with patch(
            'ai.runtime.records.production_auth_verifier.auth.verify_id_token',
            side_effect=AssertionError('verify'),
        ):
            with self.assertRaises(ProductionAuthRejected) as caught:
                verifier.verify('header.payload.signature')
        self.assertEqual(caught.exception.code, 'emulator_rejected')
        self.assertEqual(credential.refresh_calls, 0)

    def test_demo_bridge_destinations_stay_unchanged(self) -> None:
        self.assertEqual(DEDICATED_PROJECT_ID, 'demo-efrps-accounts')
        self.assertEqual(DEDICATED_AUTH_EMULATOR, '127.0.0.1:9260')
        self.assertEqual(DEDICATED_FIRESTORE_EMULATOR, '127.0.0.1:8260')


class MockedSdkResultTests(unittest.TestCase):
    """These tests replace verify_id_token. They do not check a signature."""

    def setUp(self) -> None:
        os.environ.pop('FIREBASE_AUTH_EMULATOR_HOST', None)
        self.credential = _ExplicitCredential(project_id=PRODUCTION_AUTH_PROJECT_ID)
        self.verifier = ProductionFirebaseIdTokenVerifier(self.credential)

    def tearDown(self) -> None:
        os.environ.pop('FIREBASE_AUTH_EMULATOR_HOST', None)
        _delete_app()

    def _verify(self, effect):
        with patch(
            'ai.runtime.records.production_auth_verifier.auth.verify_id_token',
            side_effect=effect,
        ) as verify:
            try:
                return self.verifier.verify('not-a-checked-signature'), verify
            except ProductionAuthRejected:
                raise

    def test_verified_uid_drops_personal_claims(self) -> None:
        seen = {}

        def verify(token, app=None, check_revoked=False, clock_skew_seconds=0):
            seen['check_revoked'] = check_revoked
            seen['clock_skew_seconds'] = clock_skew_seconds
            seen['app_name'] = app.name
            return _claims(email=_EMAIL, name='Caretaker Secret')

        identity, _verify = self._verify(verify)
        self.assertIsInstance(identity, VerifiedFirebaseIdentity)
        self.assertEqual(identity.uid, _UID)
        self.assertEqual(list(identity.__dataclass_fields__), ['uid'])
        self.assertEqual(seen['check_revoked'], True)
        self.assertEqual(seen['clock_skew_seconds'], 0)
        self.assertEqual(seen['app_name'], PRODUCTION_AUTH_APP_NAME)
        self.assertNotIn(_EMAIL, str(identity))
        self.assertNotIn('Caretaker', str(identity))

    def test_sdk_failures_are_sanitized(self) -> None:
        secret = f'{_EMAIL} {_OTHER_PROJECT} header.payload.signature'
        cases = [
            (firebase_admin.auth.ExpiredIdTokenError(secret, ValueError(secret)), 'expired'),
            (firebase_admin.auth.RevokedIdTokenError(secret), 'revoked'),
            (firebase_admin.auth.UserDisabledError(secret), 'user_disabled'),
            (firebase_admin.auth.UserNotFoundError(secret), 'user_not_found'),
            (firebase_admin.auth.InvalidIdTokenError(secret), 'unauthenticated'),
            (
                firebase_admin.auth.CertificateFetchError(secret, ValueError(secret)),
                'certificate_unavailable',
            ),
        ]
        for error, code in cases:
            with self.subTest(code=code):
                with self.assertRaises(ProductionAuthRejected) as caught:
                    self._verify(error)
                self.assertEqual(caught.exception.code, code)
                rendered = str(caught.exception)
                self.assertNotIn(_EMAIL, rendered)
                self.assertNotIn(_OTHER_PROJECT, rendered)
                self.assertNotIn('header.payload', rendered)

    def test_tenant_claim_from_sdk_is_rejected(self) -> None:
        with self.assertRaises(ProductionAuthRejected) as caught:
            self._verify(
                lambda *args, **kwargs: _claims(
                    firebase={'sign_in_provider': 'password', 'tenant': 'tenant-SECRET'}
                )
            )
        self.assertEqual(caught.exception.code, 'tenant_rejected')
        self.assertNotIn('tenant-SECRET', str(caught.exception))
        self.assertNotIn(_EMAIL, str(caught.exception))


class CryptographicSdkTests(unittest.TestCase):
    """Real Admin SDK signature checks against a local certificate response."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        cls.other_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        certificate = _pem_certificate(cls.key)
        cls.certificate_body = json.dumps({'local-key': certificate}).encode('utf-8')

    def setUp(self) -> None:
        os.environ.pop('FIREBASE_AUTH_EMULATOR_HOST', None)
        self.credential = _ExplicitCredential(project_id=PRODUCTION_AUTH_PROJECT_ID)
        self.verifier = ProductionFirebaseIdTokenVerifier(self.credential)
        self.certificates = _CertificateRequest(self.certificate_body)
        self.user_calls: list[str] = []
        client = firebase_admin.auth._get_client(self.verifier.app)
        client._token_verifier.request = self.certificates

        def get_user(uid):
            self.user_calls.append(uid)
            return _user_mgt.UserRecord({'localId': uid, 'disabled': False})

        client.get_user = get_user
        self.client = client

    def tearDown(self) -> None:
        os.environ.pop('FIREBASE_AUTH_EMULATOR_HOST', None)
        _delete_app()

    def test_signed_directory_projection_exposes_email_only_after_verification(self) -> None:
        identity = self.verifier.verify_directory(_sign(self.key, _claims(email=_EMAIL, name='Not a directory name'), kid='local-key'))
        self.assertEqual(identity.uid, _UID)
        self.assertEqual(identity.email, _EMAIL)
        self.assertFalse(hasattr(identity, 'name'))
        self.assertEqual(self.user_calls, [_UID])
        with self.assertRaises(ProductionAuthRejected):
            self.verifier.verify_directory(_sign(self.other_key, _claims(email=_EMAIL), kid='local-key'))

    def test_signed_token_returns_only_the_uid(self) -> None:
        identity = self.verifier.verify(_sign(self.key, _claims(email=_EMAIL)))
        self.assertEqual(identity.uid, _UID)
        self.assertEqual(self.certificates.urls, [_token_gen.ID_TOKEN_CERT_URI])
        self.assertEqual(self.user_calls, [_UID])
        self.assertEqual(self.credential.refresh_calls, 0)
        self.assertNotIn(_EMAIL, str(identity))

    def test_wrong_signature_audience_issuer_and_unsigned_fail(self) -> None:
        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.other_key, _claims(), kid='local-key'))
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertEqual(self.user_calls, [])
        self.assertNotIn('PRIVATE', str(caught.exception))

        self.certificates.urls.clear()
        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.key, _claims(aud=_OTHER_PROJECT)))
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertEqual(self.certificates.urls, [])
        self.assertNotIn(_OTHER_PROJECT, str(caught.exception))

        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.key, _claims(iss='https://securetoken.google.com/demo-efrps-accounts')))
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertNotIn('demo-efrps-accounts', str(caught.exception))

        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_unsigned(_claims()))
        self.assertEqual(caught.exception.code, 'unauthenticated')
        self.assertEqual(self.user_calls, [])

    def test_expired_token_is_expired(self) -> None:
        expired = _claims(exp=int(time.time()) - 30)
        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.key, expired))
        self.assertEqual(caught.exception.code, 'expired')
        self.assertEqual(self.user_calls, [])

    def test_injected_user_record_drives_sdk_revocation_checks(self) -> None:
        """Signature verification is real. The user record is not a live lookup."""

        def disabled(uid):
            self.user_calls.append(uid)
            return _user_mgt.UserRecord(
                {'localId': uid, 'disabled': True, 'email': _EMAIL}
            )

        self.client.get_user = disabled
        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.key, _claims()))
        self.assertEqual(caught.exception.code, 'user_disabled')
        self.assertNotIn(_EMAIL, str(caught.exception))

        def revoked(uid):
            self.user_calls.append(uid)
            return _user_mgt.UserRecord(
                {'localId': uid, 'disabled': False, 'validSince': int(time.time()) + 120}
            )

        self.client.get_user = revoked
        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.key, _claims()))
        self.assertEqual(caught.exception.code, 'revoked')

        def missing(uid):
            self.user_calls.append(uid)
            raise firebase_admin.auth.UserNotFoundError(f'missing {_EMAIL}')

        self.client.get_user = missing
        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.key, _claims()))
        self.assertEqual(caught.exception.code, 'user_not_found')
        self.assertNotIn(_EMAIL, str(caught.exception))

    def test_tenant_is_rejected_after_a_valid_signature(self) -> None:
        claims = _claims(firebase={'sign_in_provider': 'password', 'tenant': 'tenant-SECRET'})
        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.key, claims))
        self.assertEqual(caught.exception.code, 'tenant_rejected')
        self.assertNotIn('tenant-SECRET', str(caught.exception))
        self.assertEqual(self.certificates.urls, [_token_gen.ID_TOKEN_CERT_URI])

    def test_certificate_failure_is_sanitized(self) -> None:
        self.certificates.status = 500
        self.certificates.body = f'body {_EMAIL}'.encode('utf-8')
        with self.assertRaises(ProductionAuthRejected) as caught:
            self.verifier.verify(_sign(self.key, _claims()))
        self.assertEqual(caught.exception.code, 'certificate_unavailable')
        self.assertNotIn(_EMAIL, str(caught.exception))
        self.assertEqual(self.user_calls, [])
        self.assertEqual(self.certificates.urls, [_token_gen.ID_TOKEN_CERT_URI])


if __name__ == '__main__':
    unittest.main()
