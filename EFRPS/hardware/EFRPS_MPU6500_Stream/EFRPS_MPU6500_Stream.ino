// Continuous chip-frame bench stream. No model, radio or calibration fitting.
#include <Wire.h>
#include <esp_timer.h>

constexpr uint8_t IMU = 0x68;
const char *HEADER = "seq,t_us,chip_acc_x_g,chip_acc_y_g,chip_acc_z_g,chip_gyro_x_rad_s,chip_gyro_y_rad_s,chip_gyro_z_rad_s";
bool busReady = false, streaming = false;
// Arduino's loop watchdog is optional; preserve its feeding while a session
// stays inside loop(). Idle/USB tasks still run during delay(1) below.
extern bool loopTaskWDTEnabled;
char session[33] = "";
uint64_t sequence = 0;
int64_t lastSample = 0, lastHeartbeat = 0;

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
  // Bench ranges unchanged: +/-4 g, +/-500 deg/s; 1 kHz/(4+1)=200 Hz.
  return configureRegister(0x6B, 0x01) && configureRegister(0x6C, 0x00) &&
         configureRegister(0x6A, 0x00) && configureRegister(0x23, 0x00) &&
         configureRegister(0x37, 0x00) && configureRegister(0x38, 0x01) &&
         configureRegister(0x1A, 0x03) && configureRegister(0x1B, 0x08) &&
         configureRegister(0x1C, 0x08) && configureRegister(0x1D, 0x03) &&
         configureRegister(0x19, 0x04);
}

void abortStream(const char *reason) {
  streaming = false;
  Serial.printf("#ERROR %s session=%s samples=%llu\n", reason, session, (unsigned long long)sequence);
}

bool validSession(const char *value) {
  if (strlen(value) != 32) return false;
  for (unsigned i = 0; i < 32; ++i) {
    if (!((value[i] >= '0' && value[i] <= '9') || (value[i] >= 'a' && value[i] <= 'f'))) return false;
  }
  return true;
}

void command(const char *line) {
  if (strncmp(line, "START ", 6) == 0 && validSession(line + 6)) {
    if (streaming) { Serial.println("#ERROR stream_already_active"); return; }
    strcpy(session, line + 6);
    sequence = 0;
    if (!configureSensor()) { abortStream("identity_or_configuration"); return; }
    delay(200);
    Serial.printf("#EFRPS_MPU6500_STREAM_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500 session=%s\n", session);
    Serial.println(HEADER);
    uint8_t ignored = 0;
    if (!readRegisters(0x3A, &ignored, 1)) { abortStream("status_read"); return; }
    lastHeartbeat = lastSample = esp_timer_get_time();
    streaming = true;
  } else if (strncmp(line, "PING ", 5) == 0 && streaming && strcmp(line + 5, session) == 0) {
    lastHeartbeat = esp_timer_get_time();
  } else if (strncmp(line, "STOP ", 5) == 0 && streaming && strcmp(line + 5, session) == 0) {
    streaming = false;
    Serial.printf("#STOPPED session=%s samples=%llu\n", session, (unsigned long long)sequence);
  } else {
    Serial.println("#ERROR invalid_command_or_session");
  }
}

int32_t signedWord(const uint8_t *p) {
  int32_t value = (int32_t(p[0]) << 8) | p[1];
  return value >= 32768 ? value - 65536 : value;
}

void sampleIfReady() {
  if (!streaming) return;
  const int64_t now = esp_timer_get_time();
  if (now - lastHeartbeat > 3000000) { abortStream("host_heartbeat_timeout"); return; }
  uint8_t status = 0;
  if (!readRegisters(0x3A, &status, 1)) { abortStream("status_read"); return; }
  if (!(status & 1)) {
    if (now - lastSample > 50000) abortStream("data_ready_timeout");
    return;
  }
  uint8_t b[14];
  const int64_t acquired = esp_timer_get_time();
  if (!readRegisters(0x3B, b, sizeof(b))) { abortStream("sample_read"); return; }
  lastSample = acquired;
  constexpr float RAD = 0.017453292519943295f;
  char line[192];
  const int count = snprintf(line, sizeof(line), "%llu,%lld,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n",
    (unsigned long long)sequence, (long long)acquired,
    signedWord(b) / 8192.0f, signedWord(b + 2) / 8192.0f, signedWord(b + 4) / 8192.0f,
    signedWord(b + 8) / 65.5f * RAD, signedWord(b + 10) / 65.5f * RAD, signedWord(b + 12) / 65.5f * RAD);
  if (count <= 0 || count >= (int)sizeof(line) || Serial.write((const uint8_t *)line, count) != (size_t)count) {
    abortStream("serial_write"); return;
  }
  ++sequence;
}

void setup() {
  Serial.begin(460800);
  busReady = Wire.begin(4, 5, 400000);
  Wire.setTimeOut(20);
}

void loop() {
  static char input[64];
  static uint8_t used = 0;
  static bool overflow = false;
  // ESP32-C3 core 3.3.12 inserts vTaskDelay(5) every ~2 s BETWEEN loop()
  // calls. Keep an active session inside this loop, while still yielding
  // every pass. Do not disable the scheduler/watchdogs or fabricate timestamps.
  do {
    // Process commands between samples; duplicate START cannot reset a session.
    while (Serial.available()) {
      const char c = Serial.read();
      if (c == '\r') continue;
      if (c == '\n') {
        input[used] = '\0';
        if (overflow) abortStream("command_overflow"); else command(input);
        used = 0; overflow = false;
      } else if (used < sizeof(input) - 1) input[used++] = c;
      else overflow = true;
    }
    sampleIfReady();
    if (loopTaskWDTEnabled) feedLoopWDT();
    delay(1);
  } while (streaming);
}
