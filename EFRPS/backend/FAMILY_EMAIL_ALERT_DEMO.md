# Family email alert demo

## Real test email from a confirmed BLE event — 2026-11-21

The BLE worker accepts `--live-family-email` for the controlled defense
rehearsal. It uses the existing Gmail sender and one-attempt delivery logic
for a newly prepared BLE run. Caretaker push stays fake and Hospital routing
stays local. The reviewed mount policy explicitly permits this test inbox
option. It still checks the same pinned mount, calibration, capture evidence,
BLE address, and sample quality. There is no change to the Android APK.

The operator specifies one inbox they control at worker startup. The signed-in
Patient's enabled, saved **Family email contact** must match that inbox when a
confirmed fall is released. The provider is called only after the contact,
confirmed incident and one-attempt checks. A worker restart cannot inherit
the original worker's authorization to send. A prior fake run keeps its delivery
mode. Gmail credentials stay in the worker's memory after hidden input.

Eight focused checks passed, including one integrated BLE rehearsal with
the frozen fall model, mocked GATT and SMTP, and one fake caretaker push.
The test matched the email to the confirmed incident and exercised refusal
for a different inbox and for a restarted worker. The operator's physical
mount evidence also passed `--check-setup` with no radio or backend access.

### Physical BLE rehearsal — 2026-11-21

- **Operator report:** **I am okay** cleared the fall prompt and monitoring
  stayed ready. The test inbox received no new email for that dismissal.
  At a later prompt, **Call for emergency** produced an email in the test
  Gmail inbox.
- **Read-only emulator verification:** The BLE run had a dismissal recorded
  after it became ready, then reached `released` with a published incident.
  The family email claim was present and the automatic email attempt recorded
  `status=accepted`, `delivery=live`. The Caretaker push attempt recorded
  `status=accepted`, `delivery=fake`.

This completes the controlled family email rehearsal. The inbox result is
operator-reported. Matching the Incident ID inside the message was not
recorded. The next milestone is real Caretaker push to an approved, linked
test phone, with device receipt verified against the released incident.

### Operator rehearsal

1. In **Patient monitoring → Family email contact**, save and enable a test
   address you control. Use an eligible dedicated Gmail sender with 2-Step
   Verification and a [Google App Password](https://support.google.com/accounts/answer/185833).
2. Stop the active Patient run, then stop the old CMD 4 worker with Ctrl+C.
   Keep the saved Firestore emulator and authenticated Patient backend running.
   In CMD 4 use the current reviewed mount and calibration:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
set "FIREBASE_AUTH_EMULATOR_HOST="
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -B -m ai.verification.ble_patient_session_worker --live-family-email --patient-uid "z85trbZrttQTJX1PVNjvM556r2m1" --address "14:63:93:93:D2:5E" --calibration "C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json" --mount-evidence "C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-ble-20261116-173307-5d50569b.ble.json" --use-saved-pair-code
```

3. Supply the controlled inbox and the dedicated sender in CMD. Enter its
   App Password at the hidden prompt. Expect
   `caretaker_push=fake family_email_delivery=live_test`.
4. Prepare and start a fresh BLE session. Use a controlled box prompt. First
   choose **I am okay** and check that no email was received. At a subsequent
   prompt choose **Call for emergency**. Use the run ID from the read-only
   session inspector to check the result in CMD 2 with Firestore host 8280:

```cmd
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -B -m ai.verification.shared_emergency_demo --inspect-auto --run PASTE_RUN_ID
```

5. Expect `email status=accepted delivery=live` and a fake push attempt.
   Open the inbox and match the message's Incident ID to the same app case.
   Inbox receipt is a separate check. An ambiguous SMTP result is recorded
   once and left for inspection.

This slice handles one opted-in family email for a fresh, completed emergency.
The worker checks the processor's trusted workflow against the stored fall, then
requires an active patient and an enabled primary email record at
`users/{patientId}/familyEmailContacts/primary`. The existing phone-only
emergency contacts remain unchanged. The local demo creates the email record
for a synthetic patient using the test address the operator supplies. This
does not require a caretaker relationship or an Android registration.

The worker uses a create-only record under `familyEmailAttempts` to reserve one
attempt per patient and fall. It rechecks the emergency and recipient after
reserving the attempt. A cancelled, interrupted or uncertain attempt stays
reserved for review. SMTP and storage cannot share a transaction, so a lost
response can leave acceptance unknown. The attempt record contains no email
address or message content. The test email has a generic subject and body.

## Local verification

Run from the application root. The first command exercises the real fall
processor with in-memory storage and a fake sender. The second runs five focused
checks covering the send and replay, recipient and emergency eligibility,
opt-out during reservation, transport uncertainty and mocked TLS SMTP.

```cmd
python -m ai.verification.family_email_demo --dry-run
python -m unittest ai.verification.verify_family_email_alerts
```

Both passed. The separate manual result is recorded below.

## Manual inbox test on Windows

1. Use a test Gmail sender with 2-Step Verification and an App Password,
   and pick a test inbox you control. Prepare both before creating the fixture
   so the five-minute send window is available. See
   [Google's App Password guide](https://support.google.com/accounts/answer/185833)
   and [Gmail's SMTP settings](https://developers.google.com/workspace/gmail/imap/imap-smtp).
   This uses the existing Firestore emulator and a Gmail mailbox without a
   Firebase billing change.
2. Keep the existing Firestore emulator on port 8280 running. In an interactive
   Windows CMD, run:

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
set "FIRESTORE_EMULATOR_HOST=127.0.0.1:8280"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.family_email_demo --prepare
```

3. Enter the test inbox address when prompted. The tool creates a fresh local
   synthetic incident through the real fall processor, then prints
   `local_emulator no_send` and a `run_id`.
4. Replace `PASTE_RUN_ID` and run the following once within five minutes. Enter
   the test sender address and paste its App Password at the hidden prompt.
   Keep the App Password out of command arguments, screenshots and chat.

```cmd
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.family_email_demo --send-one --run PASTE_RUN_ID
```

5. Check the test inbox for **EFRPS test: family emergency alert**. Record the
   `family_email=accepted` line separately from actual inbox receipt. For a
   refusal or uncertain send, retain the status and inspect before trying a
   new fixture.

## Manual result — 2026-11-06

- **Live emulator:** The operator's prepare output showed a synthetic fall
  fixture in local Firestore emulator storage with `no_send`.
- **Gmail SMTP:** The operator ran one explicit send using the dedicated demo
  mailbox. CMD returned `family_email=accepted no_automatic_retry`.
- **Inbox receipt:** The operator reported receiving the message in the test
  inbox and confirmed that the From address matched the dedicated sender.

This closes the manual inbox test for the controlled demo. Mailbox addresses,
credentials and the run ID are excluded from this checkpoint. This is a
documentation update that reuses the five offline checks and dry-run result.
Patient-side email setup and automatic dispatch from the normal app remain
separate work. The next presentation slice is the Hospital/Admin workflow,
starting with the existing role, assignment and incident access rules.

## Patient-owned contact settings — 2026-11-10

The presentation APK now provides **Patient monitoring → Family email
contact** for the signed-in Patient's primary address and explicit enabled
switch. It uses the same local contact document as the existing worker.
Server email/role/owner checks, revision-conditional atomic saves and reload
after stale/uncertain save protect against another editor being overwritten.
Contact editing sends no message and does not reset claims. No mailbox
ownership verification is added: use an inbox you control for demo checks.

Account-owned `--prepare-patient-monitoring` now takes its family destination
from saved settings, with no interactive inbox prompt and no contact overwrite
or automatic enabling. Missing/disabled contact leaves other channels running;
the email worker refuses before transport. An enabled address edited before an
unattempted fresh send is resolved from current saved data. Existing opt-out,
five-minute eligibility, one-attempt claim/recheck and no automatic retry
semantics remain. Older synthetic fixture modes retain their test inbox prompt.
Existing phone-only emergency contacts are unchanged.

Six new plus three affected Python fake checks passed; five selected mocked
Flutter checks passed across focused runs and scoped analysis is clean. The
fake processor integration delivered to the edited saved email with the same
incident ID and blocked replay. Opt-out preserved monitoring readiness/fall
release while preventing transport creation. No new live contact-save, login,
phone restart or inbox receipt was performed. Prior manual SMTP receipt above
is evidence for the earlier implementation, not this new settings UI.

The generated presentation debug APK is
`frontend/build/app/outputs/flutter-apk/app-presentation-demo-debug.apk`.
Final SHA-256:
`b039b5d6832c244e0747dc4f8e043c64b118cf4ace664ee6c34e3d296c0d9ea1`.
The APK is ignored, not staged.
Hardware stays paused. Existing services/emulator state and unrelated files
remain preserved; no credential read, provider send, installation or billing
change was performed by the agent.

When manual checks resume:

1. Keep emulator 8280 and the phone's 18275 mapping; restart only the identified
   existing `serve_authenticated_hospital --real-auth --all-runs` backend with
   its usual external key path. No extra server or port is needed for settings.
2. Install the new APK manually. In Patient, load/save a controlled inbox,
   enable family emails and reopen the screen/app to check persistence. Toggle
   OFF and save to check opt-out persistence; restore ON before a live test.
3. For a separately authorized fresh shared rehearsal, the normal account-owned
   prepare command now prints `family_recipient=saved_patient_contact
   no_inbox_prompt`. Keep the existing explicit automatic-worker startup and
   hidden Gmail credential entry. No new send command is introduced.
4. Compare the fresh incident across channels and record provider acceptance
   separately from inbox/phone receipt. Do not retry a reserved/uncertain send
   or reuse an expired run just to test an edited contact.

These are future manual steps, not completed results. The next planned work is
app-managed Patient–Caretaker linking in the presentation monitoring flow.
