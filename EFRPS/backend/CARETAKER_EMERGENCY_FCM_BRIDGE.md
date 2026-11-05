# Emergency worker to FCM bridge

The next controlled Android composition and opt-in synthetic phone-demo tools are
now prepared; see [AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md](AUTHENTICATED_EMERGENCY_ANDROID_DEMO.md).
This updates the earlier next boundary below. Physical emergency receipt/tap
verification remains pending; no real send is implied by preparation.

## Implemented checkpoint — 2026-11-05

`ai/runtime/records/fcm_emergency_alert_transport.py` connects the existing
trusted emergency push worker to the existing bounded FCM HTTP v1 sender.
It does not install an app, start a listener/worker, discover/read credentials,
or send on import/construction. Normal app and emulator entrypoints are unchanged.

`dispatch_fcm_emergency_alerts(...)` explicitly discovers completed created-alert
candidates from a local publication-journal directory and runs one worker sweep.
It supplies the same policy, claim owner and clock to worker and transport and
pins FCM project `efrps-development-35b58` and its existing send endpoint. The
caller must explicitly supply trusted storage, journal directory, policy, token
provider and HTTP poster. This is a callable integration boundary, not yet a
manual-send CLI or a scheduled worker. Destination selection remains the caller's
responsibility; no production storage adapter or authorization is added here.

## Send behavior

- Before OAuth, validate the persisted open plan, matching explicit policy and
  original expiry, claimed target, claim owner/generation, generic message
  content, live profiles/relationship, matching emergency alert, and exact locked
  registration token/generation/fingerprint/ownership. Never retarget a rotated
  binding or accept an arbitrary token/notification as a worker request.
- Repeat those checks after OAuth, including the same claim generation. Refuse
  a newly expired lease/alert, sign-out, ended link, disabled account, altered
  alert or changed registration before starting FCM. Pending unlink retains the
  existing relationship's eligibility under the existing access contract.
- Compute explicit Android TTL from the original alert expiry, floor to seconds
  and cap at the sender's existing maximum. Rebuild TTL after credential fetch;
  less than one remaining second does not start a send.
- Send generic notification title/body with only `pushDispatchId`, `linkId` and
  `fallDocumentId` in the data map. Never include patient narrative or credentials.
- Keep the worker's result handling: accepted targets are not resent; uncertain
  outcomes hold their lease, while a later policy-authorized retry can duplicate.
  Only definitive UNREGISTERED can deactivate the exact claimed generation.
  INVALID_ARGUMENT/configuration failures do not deactivate registrations.
- Preserve clinical journals and inbox alert documents. Dispatch is separate
  from fall resolution; push failure cannot undo the clinical result.

The shared `FcmHttpV1Transport.send_prepared` also recomputes its remaining HTTP
budget after the final authorization callback. Two regressions first reproduced
the old behavior: an exhausted callback budget still started HTTP, and a callback
leaving two seconds passed a stale 15-second timeout. Both pass with the fix.

Final checks and remote sends are not atomic. Revocation/expiry during an
in-flight send cannot cancel it. FCM accepted does not establish phone receipt,
display, viewing, acknowledgment, hospital response or help dispatched. Policies
remain explicit; test defaults are not approved production emergency policy.

## Focused verification

Automated/mocked: **57 distinct tests passed across focused runs**:

- New worker/FCM bridge: 22 tests, using in-memory storage, synthetic local
  publication journals/registration fixtures, fake OAuth and scripted HTTP.
- Affected FCM HTTP transport: 23 tests, including the two reproduced deadline
  regressions. Existing bounded-HTTP fixtures include local scripted servers.
- Affected enrollment challenge delivery: 12 scripted transport regressions,
  because it shares `send_prepared` and its final callback.

The initial journal test was blocked by the restricted test environment's atomic
file-replace permission; the host-permission run passed. An added skipped-alert
fixture initially violated the existing no-recipient-binding rule; the fixture
was corrected and its single test passed. These were test-environment/fixture
issues, not live service or application-state resets. After adding the explicit
composition, its journal-to-worker test passed again; after adding two more
eligibility cases, only those added/affected cases were run. No unchanged Flutter
suite or APK build was repeated.

Offline verification commands (from EFRPS):

```cmd
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m unittest ai.verification.verify_fcm_emergency_alert_transport ai.verification.verify_fcm_http_v1 ai.verification.verify_fcm_enrollment_challenge_delivery
```

The integration test discovers a synthetic journal, advances the real worker
through the new transport, validates the wire message, records scripted FCM
acceptance, then verifies a repeated sweep does not resend or change the journal
or inbox alert. Other cases cover expiry/lease loss during credential fetch,
unlink, account disablement, token rotation, sign-out, claim-generation fencing,
non-emergency exclusion, secret redaction, and generation-specific UNREGISTERED.

Live emulator, real Auth verification, real FCM sends, phone delivery and tap
navigation: **not performed for this bridge checkpoint**. The earlier manual
enrollment/cleanup/reopen evidence remains separate in
[AUTHENTICATED_ENROLLMENT_ANDROID_DEMO.md](AUTHENTICATED_ENROLLMENT_ANDROID_DEMO.md).
That proved enrollment challenge receipt, not this emergency delivery path.

## Next boundary and deadline scope

Next is one controlled Android emergency composition combining the existing
real-login enrollment with foreground emergency receipt, background notification
handling/tap authorization, and matching local incident reads. Prepare compatible
operator fixtures and a fresh authoritative fall-response alert on the chosen
isolated stack before a user-triggered manual send. The current 8280 registration
was verified inactive after cleanup. Do not send to it, reset ownership, copy
saved state between stacks, rewrite old alert timestamps, or weaken live role
checks to manufacture a demo. Keep old services/data and current installation
identity intact. A real message needs explicit manual opt-in, not an import.

User deadline: seven days for the presentation software flow, then seven days
for hardware/documentation/rehearsal. Hospital/Admin workflows and actual family
delivery are required. Family delivery is planned as email within a free-only
setup; it is not implemented by this bridge. Firebase Spark, existing billing
and IAM remain unchanged. This checkpoint starts no credential/account setup,
email, OAuth, FCM, deployment or phone operation.
