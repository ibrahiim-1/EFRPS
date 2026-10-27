"""Local boundaries for the real-Auth enrollment demo. No import-time I/O."""

from __future__ import annotations

from typing import Any

from ai.runtime.records.errors import PublicationValidationError
from ai.runtime.records.storage import WriteOp
from ai.runtime.records.validation import require_safe_patient_id

HOST = '127.0.0.1'
PORT = 18272
FIRESTORE_HOST = '127.0.0.1:8280'
EMULATOR_PROJECT = 'demo-efrps-accounts'
_CODES = frozenset({
    'invalid_arguments', 'invalid_caretaker_uid', 'reserved_demo_uid',
    'external_credential_path_required', 'separate_credentials_required',
    'credential_unavailable', 'credential_project_rejected',
    'credential_endpoint_rejected', 'firestore_host_rejected',
    'auth_emulator_rejected', 'auth_app_already_initialized', 'port_occupied',
    'profile_missing', 'profile_ineligible', 'policy_required',
    'startup_failed', 'profile_setup_failed', 'inspection_failed',
    'inspection_owner_mismatch',
})


class AuthenticatedEnrollmentRefused(Exception):
    """An allowlisted code, never credentials or exception text."""

    def __init__(self, code: str) -> None:
        self.code = code if code in _CODES else 'startup_failed'
        super().__init__(self.code)


def parse_options(
    argv: list[str], *, switches: frozenset[str], values: frozenset[str],
) -> dict[str, str]:
    """Require exactly the named options, without echoing invalid input."""
    seen: set[str] = set()
    result: dict[str, str] = {}
    index = 0
    while index < len(argv):
        key = argv[index]
        if key in seen or key not in switches | values:
            raise AuthenticatedEnrollmentRefused('invalid_arguments')
        seen.add(key)
        index += 1
        if key in values:
            if index == len(argv) or not argv[index] or argv[index].startswith('-'):
                raise AuthenticatedEnrollmentRefused('invalid_arguments')
            result[key] = argv[index]
            index += 1
    if seen != switches | values:
        raise AuthenticatedEnrollmentRefused('invalid_arguments')
    return result


def require_caretaker_uid(uid: str) -> str:
    if not isinstance(uid, str) or uid != uid.strip():
        raise AuthenticatedEnrollmentRefused('invalid_caretaker_uid')
    try:
        checked = require_safe_patient_id(uid)
    except PublicationValidationError:
        raise AuthenticatedEnrollmentRefused('invalid_caretaker_uid') from None
    if checked == 'careDemoA':
        raise AuthenticatedEnrollmentRefused('reserved_demo_uid')
    return checked


def require_request_id(request: str) -> str:
    if not isinstance(request, str) or request != request.strip():
        raise AuthenticatedEnrollmentRefused('invalid_arguments')
    try:
        return require_safe_patient_id(request)
    except PublicationValidationError:
        raise AuthenticatedEnrollmentRefused('invalid_arguments') from None


def require_firestore_host(host: str) -> str:
    if host != FIRESTORE_HOST:
        raise AuthenticatedEnrollmentRefused('firestore_host_rejected')
    return host


def require_active_emulator_profile(storage: Any, uid: str) -> None:
    """Read-only startup check; handlers recheck eligibility at begin/confirm."""
    uid = require_caretaker_uid(uid)
    stored = storage.get(f'users/{uid}')
    if stored is None:
        raise AuthenticatedEnrollmentRefused('profile_missing')
    if stored.data.get('role') != 'caretaker' or stored.data.get('status') != 'active':
        raise AuthenticatedEnrollmentRefused('profile_ineligible')


def create_missing_emulator_profile(storage: Any, uid: str) -> str:
    """Operator-selected local fixture, not a production role assertion."""
    uid = require_caretaker_uid(uid)
    path = f'users/{uid}'
    if storage.get(path) is not None:
        require_active_emulator_profile(storage, uid)
        return 'left_existing'
    storage.commit([WriteOp(
        path=path,
        data={
            'role': 'caretaker', 'status': 'active',
            'displayName': 'Local authenticated enrollment fixture',
            'email': 'local-enrollment@example.invalid',
        },
        require_absent=True,
    )])
    return 'created_missing'
