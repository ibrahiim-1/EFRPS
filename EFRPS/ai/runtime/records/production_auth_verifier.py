"""Production Firebase Auth identity for project ``efrps-development-35b58``.

This is not the emulator registration bridge and it is not wired to
registration, Firestore, or FCM. Identity is returned only after
``firebase_admin.auth.verify_id_token(..., check_revoked=True)``.

Decoded claims, ``accounts:lookup`` by itself, token prefixes, and dot counts
are not authentication. A verified account is not an active caretaker profile
and is not proof that the caller possesses an FCM registration token or an
installation id. Cleanup after profile removal remains a later registration
decision for an already authenticated owner; this module does not make it.

The FCM sender credential is not read and is not granted Auth permissions
here. ``check_revoked=True`` needs a separate credential that can read Auth
users. This module does not create that credential or change IAM.
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from typing import Any

from firebase_admin import auth, exceptions as firebase_exceptions
from firebase_admin._auth_utils import TenantIdMismatchError

from .validation import require_safe_patient_id
from .errors import PublicationValidationError

PRODUCTION_AUTH_PROJECT_ID = 'efrps-development-35b58'
PRODUCTION_AUTH_APP_NAME = 'efrps-development-auth'
PRODUCTION_AUTH_HTTP_TIMEOUT_SECONDS = 10
_ISSUER = f'https://securetoken.google.com/{PRODUCTION_AUTH_PROJECT_ID}'
_EMULATOR_HOST_ENV = 'FIREBASE_AUTH_EMULATOR_HOST'
_MESSAGING_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging'
_MAX_TOKEN_CHARS = 8192

_FAILURE_CODES = frozenset({
    'emulator_rejected',
    'project_rejected',
    'credential_unavailable',
    'credential_rejected',
    'unauthenticated',
    'expired',
    'revoked',
    'user_disabled',
    'user_not_found',
    'tenant_rejected',
    'certificate_unavailable',
    'revocation_unavailable',
})


class ProductionAuthRejected(Exception):
    """Authentication failed. The message is an allowlisted code."""

    def __init__(self, code: str) -> None:
        if code not in _FAILURE_CODES:
            code = 'unauthenticated'
        self.code = code
        super().__init__(code)


@dataclass(frozen=True)
class VerifiedFirebaseIdentity:
    """Account uid from a verified production ID token.

    This is not a caretaker role, not a profile status, and not possession of
    a device token or installation id.
    """

    uid: str


@dataclass(frozen=True)
class VerifiedDirectoryIdentity(VerifiedFirebaseIdentity):
    """Opt-in directory projection of the account email from a verified token.

    This is not mailbox ownership verification, a role, or arbitrary claims.
    Ordinary verify() continues to return only the UID.
    """

    email: str | None = None
    email_verified: bool = False


def _emulator_configured() -> bool:
    return bool(str(os.environ.get(_EMULATOR_HOST_ENV) or '').strip())


def _reject_emulator_configuration() -> None:
    if _emulator_configured():
        raise ProductionAuthRejected('emulator_rejected')


def _credential_project_id(credential: Any) -> str | None:
    project_id = getattr(credential, 'project_id', None)
    if isinstance(project_id, str) and project_id.strip():
        return project_id.strip()
    return None


def _rejects_fcm_only_credential(credential: Any) -> bool:
    scopes = getattr(credential, 'scopes', None)
    if not scopes:
        return False
    try:
        names = {str(scope) for scope in scopes}
    except TypeError:
        return False
    return bool(names) and names <= {_MESSAGING_SCOPE}


class ProductionFirebaseIdTokenVerifier:
    """Verify one production ID token with the Admin SDK.

    Construction rejects an Auth emulator environment and any project other
    than :data:`PRODUCTION_AUTH_PROJECT_ID` before ``initialize_app``. The
    environment variable is not cleared, and verification does not fall back
    to the emulator bridge.

    Each SDK HTTP attempt uses ``httpTimeout`` of
    :data:`PRODUCTION_AUTH_HTTP_TIMEOUT_SECONDS`. Certificate fetch has no
    extra retry in this module. The Admin SDK's user lookup, used only after
    signature verification because ``check_revoked=True``, still applies that
    SDK's own connect/read retry and up to four retries for HTTP 500 and 503.
    """

    def __init__(self, credential: Any) -> None:
        _reject_emulator_configuration()
        self._reject_credential(credential)
        self._app = self._bind_app(credential)

    @property
    def app(self) -> Any:
        return self._app

    def verify(self, id_token: str) -> VerifiedFirebaseIdentity:
        return _identity_from_verified_claims(self._verify_claims(id_token))

    def verify_directory(self, id_token: str) -> VerifiedDirectoryIdentity:
        claims = self._verify_claims(id_token)
        identity = _identity_from_verified_claims(claims)
        email = claims.get('email')
        if (not isinstance(email, str) or not 0 < len(email) <= 254 or email != email.strip()
                or any(char.isspace() or ord(char) < 32 for char in email)):
            email = None
        return VerifiedDirectoryIdentity(
            uid=identity.uid, email=email, email_verified=claims.get('email_verified') is True,
        )

    def _verify_claims(self, id_token: str):
        _reject_emulator_configuration()
        if (
            not isinstance(id_token, str)
            or not id_token
            or len(id_token) > _MAX_TOKEN_CHARS
            or any(char in id_token for char in '\r\n\x00 ')
        ):
            raise ProductionAuthRejected('unauthenticated')
        try:
            claims = auth.verify_id_token(
                id_token,
                app=self._app,
                check_revoked=True,
                clock_skew_seconds=0,
            )
        except ProductionAuthRejected:
            raise
        except auth.ExpiredIdTokenError:
            raise ProductionAuthRejected('expired') from None
        except auth.RevokedIdTokenError:
            raise ProductionAuthRejected('revoked') from None
        except auth.UserDisabledError:
            raise ProductionAuthRejected('user_disabled') from None
        except auth.UserNotFoundError:
            raise ProductionAuthRejected('user_not_found') from None
        except TenantIdMismatchError:
            raise ProductionAuthRejected('tenant_rejected') from None
        except auth.CertificateFetchError:
            raise ProductionAuthRejected('certificate_unavailable') from None
        except auth.InvalidIdTokenError:
            raise ProductionAuthRejected('unauthenticated') from None
        except firebase_exceptions.PermissionDeniedError:
            raise ProductionAuthRejected('credential_rejected') from None
        except firebase_exceptions.FirebaseError:
            raise ProductionAuthRejected('revocation_unavailable') from None
        except ValueError:
            raise ProductionAuthRejected('unauthenticated') from None
        return claims

    def _reject_credential(self, credential: Any) -> None:
        if credential is None or isinstance(credential, (str, bytes, os.PathLike)):
            raise ProductionAuthRejected('credential_unavailable')
        project_id = _credential_project_id(credential)
        if project_id is not None and project_id != PRODUCTION_AUTH_PROJECT_ID:
            raise ProductionAuthRejected('project_rejected')
        if _rejects_fcm_only_credential(credential):
            raise ProductionAuthRejected('credential_rejected')

    def _bind_app(self, credential: Any) -> Any:
        import firebase_admin

        try:
            existing = firebase_admin.get_app(PRODUCTION_AUTH_APP_NAME)
        except ValueError:
            existing = None
        if existing is not None:
            if existing.project_id != PRODUCTION_AUTH_PROJECT_ID:
                raise ProductionAuthRejected('project_rejected')
            return existing
        return firebase_admin.initialize_app(
            credential,
            {
                'projectId': PRODUCTION_AUTH_PROJECT_ID,
                'httpTimeout': PRODUCTION_AUTH_HTTP_TIMEOUT_SECONDS,
            },
            name=PRODUCTION_AUTH_APP_NAME,
        )


def _identity_from_verified_claims(claims: Any) -> VerifiedFirebaseIdentity:
    if not isinstance(claims, dict):
        raise ProductionAuthRejected('unauthenticated')
    if claims.get('aud') != PRODUCTION_AUTH_PROJECT_ID:
        raise ProductionAuthRejected('unauthenticated')
    if claims.get('iss') != _ISSUER:
        raise ProductionAuthRejected('unauthenticated')
    uid = claims.get('uid')
    subject = claims.get('sub')
    if not isinstance(uid, str) or uid != subject:
        raise ProductionAuthRejected('unauthenticated')
    user_id = claims.get('user_id')
    if user_id is not None and user_id != uid:
        raise ProductionAuthRejected('unauthenticated')
    firebase = claims.get('firebase')
    if firebase is not None:
        if not isinstance(firebase, dict):
            raise ProductionAuthRejected('unauthenticated')
        tenant = firebase.get('tenant')
        if tenant not in (None, ''):
            raise ProductionAuthRejected('tenant_rejected')
    try:
        safe_uid = require_safe_patient_id(uid)
    except PublicationValidationError:
        raise ProductionAuthRejected('unauthenticated') from None
    return VerifiedFirebaseIdentity(uid=safe_uid)
