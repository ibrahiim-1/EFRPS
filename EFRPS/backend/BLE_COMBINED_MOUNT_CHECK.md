# One combined BLE mount pose/turn capture

Operator guide, 2026-11-16. Uses the existing revision-3 firmware, fixed saved
gyro bias and proposed body map [+x,-y,-z]. No firmware/APK upload, emulator or
session worker needed. New optional --combined-mount-check mode forces 50 s.
Standalone preview defaults stay unchanged. This mode does NOT open the model
mount gate, approve wearing the device, fit calibration or send any alert.

## Preparation and CMD

Support the fixed housing by its plastic edges, away from exposed conductors;
keep fingers off boards/solder. Do not wear it or attempt a person fall. Leave
USB power/Serial Monitor open, allow cable slack and do not press RST during
capture. Begin like the supplied close-up: USB socket UP, component face TOWARD
YOU. "Right" below means your right while looking at that face. Keep the same
sensor fixing; no remounting during the capture.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.stream_mpu6500_ble --address "14:63:93:93:D2:5E" --calibration "C:\Users\muham\AppData\Local\EFRPS\imu-captures\mpu6500-20261113-103736-975c0e78.calibration.json" --combined-mount-check
```

Read the printed plan first, then enter the current private pairing code at the
hidden prompt (never share it). Acquisition and timed cues begin after connection.
Use live CMD cues, not a separate timer. Each turn has 5 seconds; move smoothly
through roughly 90 degrees and finish before HOLD. Holds last 4 seconds.

- 0 s UPRIGHT: USB up, component face toward you. Hold still.
- 4 s TURN X: tilt the TOP toward you, ending component face DOWN. Keep the
  housing above the table so components are not pressed against it.
- 9 s HOLD X: keep that final pose still.
- 13 s RETURN UPRIGHT: undo the tilt slowly, USB up/face toward you.
- 18 s HOLD UPRIGHT: still.
- 22 s TURN Y: keep USB pointing UP and bring the RIGHT EDGE toward you, like
  opening a door, through 90 degrees. No sideways tip.
- 27 s HOLD Y: still, USB remains up.
- 31 s RETURN UPRIGHT: undo the door turn, face toward you.
- 36 s HOLD UPRIGHT: still.
- 40 s TURN Z: while looking at the component face, turn CLOCKWISE 90 degrees;
  USB now points RIGHT. The face remains toward you.
- 45 s HOLD Z: still.
- 49 s finish movements: keep still until clean STOP/report at about 50 s.

## Analysis and boundary

Raw and fixed-bias body-preview CSVs and the .ble.json stay outside Git in the
existing local capture directory. Sequence, actual unwrapped device timestamps,
range and exact STOP checks remain active; partial files are retained on errors
and no automatic reconnect/resume occurs. Completed transport can remain
preview_completed even if combined_mount_check=refused; that distinction keeps
valid raw evidence without claiming a successful physical check. CLI exits
nonzero on a refused combined check.

Guide timing is based on actual first-sample acquisition time. Report records
device/host time at each emitted cue; late/missed cues refuse the combined check.
Each turn is checked separately inside this ONE capture, excluding return
movements. Start/end still windows use the existing pose RMS/gyro-rest check:
start y-down for all; X turn ends z-up, Y ends y-down, Z ends x-down. Rest windows
have 0.5 s settling margin. Integrated gyro uses actual device intervals and the
already fixed-bias corrected values directly, with NO new baseline estimate.
Intended positive body-axis angles must be 1.1..2.1 rad; other-axis totals must
stay within 0.45 rad. Static tolerance is the existing bench tolerance, not a
precision accelerometer calibration. Prompt bounds: <=0.25 s device overshoot,
<=0.4 s host/device cue drift. A refusal can mean an operator motion/timing error;
inspect per-turn results before changing hardware or mapping.

Expected: preview_completed, combined_mount_check=passed, three passed=True
turns, roughly 10000 samples at 200 Hz, no abnormal intervals/range samples,
bias_refit_on_movement=False, model_ready=False. Success is a bench orientation
check only. Verified physical mount policy, physical model-worker timing and
secure belt attachment remain separate work; no automatic gate change.

## Verification

Focused synthetic GATT/capture integration verification is recorded in the
milestone entry in BLE_IMU_SETUP.md.
Previous upright/photo, standalone BLE/reset and fake-model worker evidence
remain separate; no agent radio/device/credential/provider operations.

Physical result, 2026-11-16: operator capture
`mpu6500-ble-20261116-173307-5d50569b` passed all three turns/pose holds and cue
checks, 10030 samples at 200.05046641539843 Hz. Read-only raw/body/report
reanalysis reproduced the complete result with unchanged calibration/mapping
and exact STOP. Full evidence and remaining boundary are recorded in
BLE_IMU_SETUP.md. This bench pass does not change model_ready=False or open
the mount gate; verified policy and physical model-worker test remain pending.
