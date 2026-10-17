# FCM HTTP v1 single-device test (Python)

One manual send from this PC to one Android device token. This is not the
caretaker push worker and not a campaign. An `accepted` result alone is not
phone-delivery proof.

Project: `efrps-development-35b58`  
Endpoint: `https://fcm.googleapis.com/v1/projects/efrps-development-35b58/messages:send`  
Title: `EFRPS test`  
Body: `Notification delivery test only.`  
Android TTL: `60s` (the FCM default of four weeks is not used)

FCM `accepted` means the HTTP v1 API accepted the message. It does not mean
the phone showed it. An `uncertain` result is not retried.

## What one attempt actually bounds

Credential acquisition and the FCM POST share one monotonic budget: 10
seconds for the token, then whatever remains of a further 15 seconds for the
POST and its response bytes. The FCM POST is not started after that combined
deadline. A token that arrives too late is `credential_late` and is not sent.

The OAuth POST goes only to `https://oauth2.googleapis.com/token`. A service
account whose `token_uri` is anything else is rejected before refresh,
including one constructed directly. google-auth still signs the assertion.
The token helper is called with retries disabled, so a retryable token
response (500, 503, 408, 429, or `internal_failure`) is not posted again.
OAuth and FCM responses are capped at 16384 bytes. Redirects are refused
without reading their bodies. Connections and responses are closed on every
path.

A deadline closes this process's socket and stops further local reads. It
does not cancel work Google or FCM may already have accepted. That is why a
timeout after the FCM request was written stays `uncertain` and is not
retried automatically. A timeout before that write is transient and did not
start FCM.

A credential failure is `kind=malformed` with `detail=<stage>:<code>`.
The stage is one of `metadata`, `key_loading`, `signing`, `connectivity`,
`oauth_response`, `deadline`, or `token_validation`. An OAuth code is an
HTTP status and an allowlisted error name, such as
`http_400_invalid_grant`. The detail does not include the response body,
error description, assertion, private key, or access token. An opaque
access token may contain dots, including a `ya29.c.` token. A JWT whose
header starts with `eyJ` is still rejected as an ID token.

## Credential prerequisites

Do not create a key, change IAM, enable APIs, or change billing as part of
running the dry-run. A real send needs a service-account JSON that already
exists outside this repo.

- Google Cloud project `efrps-development-35b58` on Spark / free.
- The Firebase Cloud Messaging API is what the phone tests already used from
  the Firebase Console. The service account needs permission to create a
  message (`cloudmessaging.messages.create`). A Firebase Auth ID token, an
  emulator ID token, or a legacy server key is not a sender credential.
  An opaque OAuth access token may contain dots. Only a JWT-shaped token,
  whose header starts with `eyJ`, is rejected as an ID token.
- Save the JSON outside the repository. Do not commit it, paste it into chat,
  or point `GOOGLE_APPLICATION_CREDENTIALS` at a file inside the repo.
- `google-auth` must be importable. This environment already has it. Do not
  upgrade it for this test.
- Scope used by the sender: `https://www.googleapis.com/auth/firebase.messaging`.

If the dry-run prints `credentials=absent`, no service-account file is
configured. That does not block the dry-run. `--send-one` refuses to prompt
or send until a ready file is configured.

## Windows CMD

Dry-run. No token prompt, no credential refresh, and no network:

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
python -m ai.runtime.records.fcm_http_v1
```

Real one-device send. The token is typed at a hidden prompt, not passed as an
argument:

```bat
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
python -m ai.runtime.records.fcm_http_v1 --send-one --credentials C:\path\outside\repo\efrps-development-fcm.json
```

`--credentials` may be omitted when `GOOGLE_APPLICATION_CREDENTIALS` already
points at that outside file. Do not put the device token in the command, in
a committed file, or in a log. A console is required. The command performs
one attempt. If the result is `uncertain_no_retry`, do not run it again
unless you have decided a duplicate notification is acceptable.

Exit `0` is a dry-run, or FCM accepted the message. Exit `2` is uncertain.
Any other failure exits `1`. None of those codes prove the phone displayed
the notification.

## User-reported phone check (2026-10-18)

**USER-REPORTED** on a physical Android phone. This is not an automated test
and not the earlier credential-only diagnostic:

- The manual `--send-one` command returned accepted.
- A new generic test notification appeared on the phone.
- Tapping it opened the delivery-test app and recorded the message.

Caretaker registration, push-worker integration, automatic emergency
dispatch, cold-start delivery, and force-stop delivery were not part of
this check and are not claimed.
