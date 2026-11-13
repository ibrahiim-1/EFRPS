// Bounded chip-frame bench acquisition only. No calibration is written to the IMU.
#include <Wire.h>
#include <esp_timer.h>

constexpr uint8_t IMU = 0x68;
constexpr unsigned ROWS = 2400;
const char *META = "#EFRPS_MPU6500_USB_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500";
const char *HEADER = "seq,t_us,chip_acc_x_g,chip_acc_y_g,chip_acc_z_g,chip_gyro_x_rad_s,chip_gyro_y_rad_s,chip_gyro_z_rad_s";
bool busReady = false;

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

bool configureSensor() {
  uint8_t identity = 0;
  if (!busReady || !readRegisters(0x75, &identity, 1) || identity != 0x70) return false;
  // DLPF enabled, 1 kHz base / (4 + 1) = requested 200 Hz.
  // This is configuration, not evidence of measured timing; host checks timestamps.
  return configureRegister(0x6B, 0x01) && configureRegister(0x6C, 0x00) &&
         configureRegister(0x6A, 0x00) && configureRegister(0x23, 0x00) &&
         configureRegister(0x37, 0x00) && configureRegister(0x38, 0x01) &&
         configureRegister(0x1A, 0x03) && configureRegister(0x1B, 0x08) &&
         configureRegister(0x1C, 0x08) && configureRegister(0x1D, 0x03) &&
         configureRegister(0x19, 0x04);
}

int32_t signedWord(const uint8_t *p) {
  int32_t value = (int32_t(p[0]) << 8) | p[1];
  return value >= 32768 ? value - 65536 : value;
}

void capture() {
  if (!configureSensor()) {
    Serial.println("#ERROR identity_or_configuration");
    return;
  }
  delay(200);
  Serial.println(META);
  Serial.println(HEADER);
  Serial.flush();
  uint8_t status = 0;
  // Clear a prior data-ready indication before the first measured sample.
  if (!readRegisters(0x3A, &status, 1)) {
    Serial.println("#ERROR status_read");
    return;
  }
  int64_t lastSample = esp_timer_get_time();
  const int64_t captureDeadline = lastSample + 20000000;
  for (unsigned seq = 0; seq < ROWS;) {
    // A momentary HWCDC connection-status flag must not silently discard a
    // live capture. Check writes below; host requires all rows AND #DONE.
    if (esp_timer_get_time() > captureDeadline) {
      Serial.println("#ERROR acquisition_deadline");
      return;
    }
    if (!readRegisters(0x3A, &status, 1)) {
      Serial.println("#ERROR status_read");
      return;
    }
    if (!(status & 0x01)) {
      if (esp_timer_get_time() - lastSample > 50000) {
        Serial.println("#ERROR data_ready_timeout");
        return;
      }
      delay(1);
      continue;
    }
    uint8_t b[14];
    // Timestamp the actual host-side acquisition start, never seq * 5000.
    const int64_t acquiredUs = esp_timer_get_time();
    if (!readRegisters(0x3B, b, sizeof(b))) {
      Serial.println("#ERROR sample_read");
      return;
    }
    lastSample = acquiredUs;
    constexpr float DPS_TO_RAD_S = 0.017453292519943295f;
    char line[192];
    const int count = snprintf(line, sizeof(line), "%u,%lld,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n",
      seq, (long long)acquiredUs,
      signedWord(b) / 8192.0f, signedWord(b + 2) / 8192.0f, signedWord(b + 4) / 8192.0f,
      signedWord(b + 8) / 65.5f * DPS_TO_RAD_S,
      signedWord(b + 10) / 65.5f * DPS_TO_RAD_S,
      signedWord(b + 12) / 65.5f * DPS_TO_RAD_S);
    if (count <= 0 || count >= (int)sizeof(line) ||
        Serial.write((const uint8_t *)line, count) != (size_t)count) {
      Serial.println("#ERROR serial_write");
      return;
    }
    ++seq;
  }
  Serial.println("#DONE samples=2400");
}

void setup() {
  Serial.begin(460800);
  busReady = Wire.begin(4, 5, 400000);
  Wire.setTimeOut(20);
}

void loop() {
  static char command[16];
  static uint8_t used = 0;
  static bool overflow = false;
  while (Serial.available()) {
    const char c = Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      command[used] = '\0';
      if (!overflow && strcmp(command, "CAPTURE") == 0) capture();
      else Serial.println("#ERROR unknown_command");
      used = 0;
      overflow = false;
    } else if (used < sizeof(command) - 1) {
      command[used++] = c;
    } else {
      overflow = true;
    }
  }
  delay(1);
}
