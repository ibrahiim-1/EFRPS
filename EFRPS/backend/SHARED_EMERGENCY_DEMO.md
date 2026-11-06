# Shared emergency demo

The offline rehearsal prepares one synthetic **Call for Help** fall through
the real fall-response processor and uses the published incident in all
three paths:

- The caretaker dispatch worker builds an FCM request. A fake HTTP sender
  captures its `fallDocumentId`.
- The family email worker resolves the synthetic patient's enabled contact.
  A fake sender captures the composed email, including its incident ID.
- The Hospital/Admin workflow assigns the same incident to City Demo
  Hospital. City's view returns the incident ID and Riverside is denied.

The rehearsal compares the three IDs with the processor's fall document ID
and verifies the synthetic patient has one fall record. It uses in-memory
storage and temporary processor journals.

## Run from Windows CMD

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.shared_emergency_demo --dry-run
```

Expect four matching incident ID lines followed by
`shared_incident_ids=match other_hospital=denied`.

The command passed. The focused verification also passed one shared
integration test with network sockets disabled, plus five existing family
email checks and three existing Hospital/Admin checks. The latter use
in-memory data and include a loopback HTTP server. No live delivery,
shared Firestore run, or phone receipt was tested in this checkpoint.

Next, add a shared emulator preparation and controlled operator commands to
open the hospital view and explicitly send caretaker push and family email
for the same ready run. Reuse the existing Android builds where possible.
Record each live acceptance and actual device or inbox receipt separately.
