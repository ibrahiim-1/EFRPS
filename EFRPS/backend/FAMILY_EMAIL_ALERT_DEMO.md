# Family email alert demo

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

Both passed. No live emulator or inbox result has been recorded.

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

The live test is explicitly initiated by the operator. It uses synthetic data,
the local emulator and one Gmail SMTP send. Patient-side email setup, automatic
dispatch from the normal app, and a live inbox receipt remain separate checks.
