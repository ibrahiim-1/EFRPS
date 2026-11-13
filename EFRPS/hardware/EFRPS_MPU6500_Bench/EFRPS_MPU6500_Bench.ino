// Human-readable stationary bench diagnostic, NOT the model's 200 Hz stream.
// Chip axes only: no body-frame mapping, calibration, inference or networking.
#include <Wire.h>
#include <math.h>

constexpr uint8_t IMU = 0x68;

bool readRegisters(uint8_t reg, uint8_t *out, uint8_t count) {
  Wire.beginTransmission(IMU);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(IMU, count) != count) {
    while (Wire.available()) Wire.read();
    return false;
  }
  for (uint8_t i = 0; i < count; ++i) out[i] = Wire.read();
  return true;
}

bool configureRegister(uint8_t reg, uint8_t value) {
  Wire.beginTransmission(IMU);
  Wire.write(reg);
  Wire.write(value);
  if (Wire.endTransmission() != 0) return false;
  delay(10);
  uint8_t actual = 0;
  return readRegisters(reg, &actual, 1) && actual == value;
}

void stopWithError(const char *message) {
  while (true) {
    Serial.println(message);
    delay(2000);
  }
}

// Decode explicitly instead of depending on unsigned-to-signed narrowing.
int32_t signedWord(const uint8_t *p) {
  int32_t value = (int32_t(p[0]) << 8) | p[1];
  return value >= 32768 ? value - 65536 : value;
}

void setup() {
  Serial.begin(115200);
  delay(2000);
  if (!Wire.begin(4, 5, 100000)) stopWithError("ERROR: I2C start failed");
  Wire.setTimeOut(100);

  uint8_t identity = 0;
  if (!readRegisters(0x75, &identity, 1)) stopWithError("ERROR: identity read failed");
  Serial.printf("WHO_AM_I = 0x%02X\n", identity);
  if (identity != 0x70) stopWithError("ERROR: this sketch requires identity 0x70");

  // Wake, enable all six axes, disable inherited low-power/FIFO/master state.
  if (!configureRegister(0x6B, 0x01) ||
      !configureRegister(0x6C, 0x00) ||
      !configureRegister(0x6A, 0x00) ||
      !configureRegister(0x23, 0x00) ||
      !configureRegister(0x38, 0x00) ||
      !configureRegister(0x1A, 0x03) ||
      !configureRegister(0x1B, 0x08) ||  // +/-500 deg/s; 65.5 LSB/(deg/s).
      !configureRegister(0x1C, 0x08) ||  // +/-4 g; 8192 LSB/g.
      !configureRegister(0x1D, 0x03) ||
      !configureRegister(0x19, 0x09)) {
    stopWithError("ERROR: configuration write/readback failed");
  }
  delay(200);
  Serial.println("EFRPS bench only: chip axes, acc=g, gyro=deg/s, uncalibrated");
  Serial.println("Keep the sensor still. Output approximately twice per second.");
}

void loop() {
  uint8_t b[14];
  if (!readRegisters(0x3B, b, sizeof(b))) {
    Serial.println("ERROR: sample read failed (no replacement sample)");
    delay(500);
    return;
  }
  // Bytes 6 and 7 are temperature, not a gyroscope axis.
  const float ax = signedWord(b) / 8192.0f;
  const float ay = signedWord(b + 2) / 8192.0f;
  const float az = signedWord(b + 4) / 8192.0f;
  const float gx = signedWord(b + 8) / 65.5f;
  const float gy = signedWord(b + 10) / 65.5f;
  const float gz = signedWord(b + 12) / 65.5f;
  const float magnitude = sqrtf(ax * ax + ay * ay + az * az);
  Serial.printf("acc_g X=%.3f Y=%.3f Z=%.3f | total_g=%.3f | gyro_dps X=%.2f Y=%.2f Z=%.2f\n",
                ax, ay, az, magnitude, gx, gy, gz);
  delay(500);
}
