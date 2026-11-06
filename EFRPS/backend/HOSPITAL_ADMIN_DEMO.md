# Hospital / Admin workflow demo

The debug entry point `frontend/lib/main_hospital_admin_demo.dart` presents
hospital registration, Admin review and hospital response in one session.
It reuses the existing fictional actors and in-memory services. The new demo
incident starts unassigned. An administrator reviews a request, approves it,
then explicitly assigns the incident to that hospital. The assigned hospital
can open it, acknowledge it and record a response update.

Pending or rejected requests cannot receive the incident. A repeat assignment
to the same request preserves acknowledgement and response history. Assignment
to another request is refused once the incident has a hospital. The other
fictional hospital cannot read or respond to this assignment. The response UI
keeps acknowledgement, response history and notification delivery separate.

The focused Flutter run passed 18 checks across the new flow and the affected
registration and hospital preview tests. The new widget test drives the
standalone menu through approval, assignment, acknowledgement and update.
The service test covers the admin and approval gates, repeat assignment and
access from another fictional hospital. This is automated in-memory evidence.
Scoped Dart analysis passed.

## Manual rehearsal

The dedicated build command from `EFRPS/frontend` is
`flutter build apk --debug --no-pub -t lib/main_hospital_admin_demo.dart`.
The named APK is `frontend/build/app/outputs/flutter-apk/app-hospital-admin-demo-debug.apk`.
The local build passed. Offline inspection verified the debug flag, launcher,
application ID `com.example.efrps_mobile`, minimum SDK 24 and target SDK 36.
SHA-256 is `4d2a36bc44d14b8d1e2f157a003988b1f93a298702a7f8175294266420db3099`.
It uses the same Android package as the caretaker demos. Installing it with
`adb install -r` switches the installed build and keeps app data. The
separately named caretaker APK can be installed again to switch back.

1. Open **Hospital / Admin demo** and tap **Register a hospital**. Enter
   fictional details such as **City Demo Hospital**, **office@example.invalid**,
   **0211234567** and **Demo address, Karachi**. Submit and return to the menu.
2. Tap **Open Admin review**, open the pending request, tap **Approve request**,
   then **Assign demo incident**. Check **Assigned incident: DEMO-HOSP-201**.
   Use **Hospital requests**, then **Back to demo menu**.
3. Tap **Open Hospital dashboard**. The default Riverside hospital should show
   only its original sample assignments. In **Demo hospital**, select
   **City Demo Hospital** and open **DEMO-HOSP-201**.
4. Tap **Acknowledge incident**, then **Record response update**. Select
   **Preparing Response** and save. Check the acknowledgement and the
   response history. Notification delivery should still read
   **Delivery not recorded**.

## Manual result — 2026-11-06

The user reported installing the APK on their Android phone and completing
the full Hospital/Admin flow. They confirmed acknowledging
`DEMO-HOSP-201` and saving **Preparing Response**. This is user-reported
physical-device evidence for the local demo. The prior 18 automated checks,
scoped analysis and APK verification cover the same build.

State lasts for one app process. This rehearsal uses a synthetic incident
supplied by the Admin preview. The next integration step is a local emulator
flow that assigns a completed fall from the processor and stores the
acknowledgement and response so they survive restart. Verify that only the
assigned hospital can read and update the incident. Live Firebase
authorization remains outside this checkpoint.
