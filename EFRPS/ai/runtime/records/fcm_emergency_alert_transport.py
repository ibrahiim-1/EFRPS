"""Explicit bridge from the trusted emergency worker to one-device FCM.

No credentials are loaded and no worker is started on import/construction.
The caller supplies storage, an explicit policy, token provider and HTTP
poster. Use the existing worker, not arbitrary notification/token input.
FCM acceptance is not device receipt, viewing or emergency assistance.
"""

from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path
from typing import Callable

from .caretaker_emergency_alert_push import (
    PLAN_STATUS_OPEN, TARGET_CLAIMED, TRANSPORT_MALFORMED, TRANSPORT_TRANSIENT,
    FakeTransportResult, PushDispatchPolicy, PushSendRequest, PushSweepSummary,
    _registration_matches_locked_target,
    build_generic_notification_content, locked_relationship_still_authorizes,
    parse_operational_utc, push_dispatch_path, push_target_path,
    require_push_dispatch_policy, run_push_dispatch_sweep, validate_push_dispatch_plan_document,
    validate_push_target_document, verify_matching_stored_alert,
)
from .errors import PublicationValidationError
from .fall_response import SystemUtcClock, WorkflowClock
from .fcm_http_v1 import (
    FCM_CREDENTIAL_TIMEOUT_SECONDS, FCM_HTTP_TIMEOUT_SECONDS, FCM_MAX_TTL_SECONDS,
    FCM_PROJECT_ID, FCM_SEND_ENDPOINT,
    AccessTokenProvider, FcmHttpPoster, FcmHttpV1Transport, FcmPostDeclined,
    assert_fcm_target, build_fcm_message_body,
)
from .storage import RecordStorage


class FcmEmergencyAlertTransport:
    """One attempt per worker invocation; worker policy owns later retries.

    Validates the current claim, exact locked registration/ownership, active
    relationship and matching stored alert before OAuth and again after it.
    The final check is not atomic with a remote send: revocation/expiry during
    an in-flight request cannot cancel it, and uncertain outcomes may duplicate
    on a later worker retry. Never extends the original alert deadline.
    """

    def __init__(
        self, *, storage: RecordStorage, project_id: str, endpoint: str,
        policy: PushDispatchPolicy, claim_owner_id: str,
        token_provider: AccessTokenProvider, http_post: FcmHttpPoster,
        clock: Callable[[], datetime] | None = None,
        monotonic: Callable[[], float] | None = None,
        credential_timeout_seconds: float = FCM_CREDENTIAL_TIMEOUT_SECONDS,
        http_timeout_seconds: float = FCM_HTTP_TIMEOUT_SECONDS,
    ) -> None:
        assert_fcm_target(project_id, endpoint)
        self._policy = require_push_dispatch_policy(policy)
        if not isinstance(claim_owner_id, str) or not claim_owner_id.strip():
            raise PublicationValidationError('claim_owner_id is required.')
        self._storage = storage
        self._project_id = project_id
        self._claim_owner_id = claim_owner_id
        self._clock = clock or (lambda: datetime.now(timezone.utc))
        self._transport = FcmHttpV1Transport(
            project_id=project_id, endpoint=endpoint, android_ttl='1s',
            token_provider=token_provider, http_post=http_post,
            clock=self._clock, monotonic=monotonic,
            credential_timeout_seconds=credential_timeout_seconds,
            http_timeout_seconds=http_timeout_seconds,
        )

    def send(self, request: PushSendRequest) -> FakeTransportResult:
        try:
            ttl, claim_generation = self._authorize(request)
        except PublicationValidationError:
            return FakeTransportResult(
                kind=TRANSPORT_MALFORMED, detail='emergency_binding_rejected',
            )
        except Exception:
            return FakeTransportResult(
                kind=TRANSPORT_TRANSIENT, detail='emergency_check_unavailable',
            )

        def before_post() -> bytes:
            try:
                remaining_ttl, _ = self._authorize(
                    request, expected_claim_generation=claim_generation,
                )
                return build_fcm_message_body(request, android_ttl=remaining_ttl)
            except Exception:
                # Never expose storage/credential exception contents.
                raise FcmPostDeclined() from None

        return self._transport.send_prepared(
            body=build_fcm_message_body(request, android_ttl=ttl),
            registration_token=request.registration_token,
            before_post=before_post,
        )

    def _authorize(
        self, request: PushSendRequest, *, expected_claim_generation: int | None = None,
    ) -> tuple[str, int]:
        if not isinstance(request, PushSendRequest):
            raise PublicationValidationError('Worker request required.')
        stored_plan = self._storage.get(push_dispatch_path(request.push_dispatch_id))
        if stored_plan is None:
            raise PublicationValidationError('Push plan missing.')
        plan = validate_push_dispatch_plan_document(
            stored_plan.data, project_id=self._project_id,
        )
        if (
            plan['pushDispatchId'] != request.push_dispatch_id
            or plan['status'] != PLAN_STATUS_OPEN
            or plan['policyLabel'] != self._policy.label
        ):
            raise PublicationValidationError('Push plan is not eligible.')
        created = parse_operational_utc(plan['alertCreatedAt'], field='alertCreatedAt')
        expires = parse_operational_utc(plan['expiresAt'], field='expiresAt')
        if expires != created + self._policy.ttl:
            raise PublicationValidationError('Push plan deadline mismatch.')
        stored_target = self._storage.get(push_target_path(
            request.push_dispatch_id, request.target_id,
        ))
        if stored_target is None:
            raise PublicationValidationError('Push target missing.')
        target = validate_push_target_document(
            stored_target.data, project_id=self._project_id, plan=plan,
        )
        generation = target['claimGeneration']
        if (
            target['targetId'] != request.target_id
            or target['status'] != TARGET_CLAIMED
            or target['claimOwnerId'] != self._claim_owner_id
            or target['uncertainPending'] is not False
            or (expected_claim_generation is not None
                and generation != expected_claim_generation)
        ):
            raise PublicationValidationError('Current worker claim required.')
        if not locked_relationship_still_authorizes(
            self._storage, patient_id=plan['patientId'],
            caretaker_id=plan['caretakerId'], link_id=plan['linkId'],
        ):
            raise PublicationValidationError('Relationship no longer authorizes.')
        verify_matching_stored_alert(
            self._storage, patient_id=plan['patientId'],
            fall_document_id=plan['fallDocumentId'], link_id=plan['linkId'],
            caretaker_id=plan['caretakerId'], alert_created_at=plan['alertCreatedAt'],
        )
        # Reuse the worker's exact generation/fingerprint/ownership check.
        registration = _registration_matches_locked_target(
            self._storage, project_id=self._project_id, target=target,
        )
        if (
            registration is None
            or type(request.binding_generation) is not int
            or request.binding_generation != registration.binding_generation
            or target['claimedBindingGeneration'] != registration.binding_generation
            or request.registration_token != registration.registration_token
            or request.content != build_generic_notification_content(
                push_dispatch_id=plan['pushDispatchId'], link_id=plan['linkId'],
                fall_document_id=plan['fallDocumentId'],
            )
        ):
            raise PublicationValidationError('Exact locked request required.')
        now = self._clock()
        if not isinstance(now, datetime) or now.tzinfo is None:
            raise PublicationValidationError('Aware UTC clock required.')
        remaining = (expires - now).total_seconds()
        lease_expires = parse_operational_utc(target['claimExpiresAt'], field='claimExpiresAt')
        if remaining < 1 or now >= lease_expires:
            raise PublicationValidationError('Push deadline or claim expired.')
        ttl = min(int(remaining), FCM_MAX_TTL_SECONDS)
        return f'{ttl}s', generation


def dispatch_fcm_emergency_alerts(
    *, storage: RecordStorage, state_dir: str | Path, policy: PushDispatchPolicy,
    claim_owner_id: str, token_provider: AccessTokenProvider, http_post: FcmHttpPoster,
    clock: WorkflowClock | None = None,
) -> PushSweepSummary:
    """Explicit one-sweep composition; discovers candidates from local journals.

    Uses one policy/claim owner/clock for worker and transport and pins the FCM
    development project/endpoint. No credential discovery or auto-start. Storage
    and journal destination selection remain the trusted caller's responsibility.
    Repeated invocations follow the explicit worker retry policy; uncertain
    sends can duplicate after lease expiry. Never call this as a clinical commit.
    """
    policy = require_push_dispatch_policy(policy)
    clock = clock if clock is not None else SystemUtcClock()
    transport = FcmEmergencyAlertTransport(
        storage=storage, project_id=FCM_PROJECT_ID, endpoint=FCM_SEND_ENDPOINT,
        policy=policy, claim_owner_id=claim_owner_id,
        token_provider=token_provider, http_post=http_post, clock=clock.now,
    )
    return run_push_dispatch_sweep(
        storage=storage, project_id=FCM_PROJECT_ID, state_dir=state_dir,
        policy=policy, claim_owner_id=claim_owner_id, clock=clock, transport=transport,
    )
