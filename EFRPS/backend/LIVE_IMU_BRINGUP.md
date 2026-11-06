# Live IMU bring-up

Use this bench check before connecting the sensor to inference. The board
or its adapter must emit the six channels in the locked body frame: +X
toward the patient's right, +Y down, and +Z forward at the waist or lower
back. Convert sensor chip axes and units upstream. Keep that mapping fixed
for all bench poses and for the final mount.

## Capture format

Save a UTF-8 CSV with this exact header and one row per acquired sample:

```csv
seq,t_us,acc_x_g,acc_y_g,acc_z_g,gyro_x_rad_s,gyro_y_rad_s,gyro_z_rad_s
0,2500000,0.01,-1.00,0.02,0.01,0.00,-0.01
```

- `seq` increases by one for every acquisition.
- `t_us` is the board's monotonic acquisition clock in microseconds. Do not
  substitute USB arrival time, wall time or a generated sequence-based clock.
  Record a fresh file after a board reset or timestamp rollover.
- Acceleration is in `g` and includes the gravity response at rest. Gyro is in
  `rad/s`. Target 200 samples per second. Verify the board/firmware's
  configured transport before opening a port.

For USB serial, connect the board, identify the COM port that appears in
Device Manager and confirm the baud rate from the firmware. Close any serial
monitor holding the port. If the firmware emits the CSV header at the
beginning of a stream, the optional Windows capture script waits for it and
captures for five seconds. Start the firmware stream after the script says
it is waiting for the header. Pick a fresh output filename for each capture.

```cmd
cd /d "D:\BAHRIA\SEMESTER #07\Project - 1\EFRPS"
powershell -NoProfile -File "ai\verification\capture_imu_serial.ps1" -Port ACTUAL_COM_PORT -Baud ACTUAL_BAUD -OutputPath "%TEMP%\efrps-imu-y-down.csv"
```

If the board uses a different transport or emits a different format, save its
original output and adapt it using the actual firmware's mapping and units.
The checker also accepts CSV exported by a serial monitor or other capture
tool. At 200 Hz, verify that the chosen serial baud can carry the full CSV
row and framing overhead for each sample.

## Check the capture

Start with the wearable's normal upright orientation, with +Y pointing at
the floor. Hold it still throughout the first capture.

```cmd
"C:\Users\muham\AppData\Local\Programs\Python\Python311\python.exe" -m ai.verification.check_imu_capture "%TEMP%\efrps-imu-y-down.csv" --pose y-down
```

Check `timing_ok: true`, `physical_ok: true`, zero sequence errors, and a
mean close to `[0, -1, 0]`. Timing comes from device timestamps. The bench
check requires at least two seconds, a rate within 5% of 200 Hz, contiguous
sequence numbers, and every interval inside the contract's 2.5–7.5 ms normal
range. These are bring-up gates, separate from the runtime's gap repair.
Run with no pose or turn to check timing alone.

Repeat the stationary capture for `x-up`, `x-down`, `y-up`, `y-down`,
`z-up`, and `z-down`. For `x-up`, the mapped +X arrow points at the ceiling;
for `x-down`, it points at the floor. Apply the same convention on Y and Z.
The checker looks for approximately +1 or −1 g on the chosen axis, little
acceleration on the other axes, and near-zero gyro. These captures test axis
order, sign and acceleration scale.

For gyro, make one slow positive 90° turn about each mapped axis in three
separate captures. Hold still for the first second, point the right thumb
along the positive axis and turn in the direction the fingers curl. Finish
within the capture and hold still again. Run the checker with
`--turn x-positive`, `--turn y-positive`, or `--turn z-positive` instead of
`--pose`. The chosen axis should integrate near +1.57 radians, and the
other axes should integrate near zero.

## Evidence and next step

Three focused tests passed on synthetic captures. They cover static axes,
gyro signs and units, invalid data, timing and dropped sequence numbers.
The CSV command also passed a synthetic 200 Hz upright smoke check. The
optional PowerShell capture script passed syntax validation.
Physical measurements are pending. Capture and check the upright pose
first, then the other poses and turns. Use the device's measured results to
verify the mapping before wiring samples into the existing fall pipeline.
This check does not calibrate the unresolved UCI mapping.
