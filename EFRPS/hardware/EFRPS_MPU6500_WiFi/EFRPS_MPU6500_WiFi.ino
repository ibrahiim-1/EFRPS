// LAN TCP PREVIEW. No inference, cloud, body mapping or calibration fitting.
// Provision SSID/PASS over USB at runtime; never put credentials in this file.
#include <Wire.h>
#include <WiFi.h>
#include <Network.h>
#include <esp_timer.h>
#include <esp_random.h>
#include <sys/socket.h>
#include <errno.h>

constexpr uint8_t IMU = 0x68;
constexpr uint16_t PORT = 18765;
const char *HEADER = "seq,t_us,chip_acc_x_g,chip_acc_y_g,chip_acc_z_g,chip_gyro_x_rad_s,chip_gyro_y_rad_s,chip_gyro_z_rad_s\n";
NetworkServer server(PORT);
NetworkClient client;
extern bool loopTaskWDTEnabled;
bool busReady = false, streaming = false, stopping = false, serving = false, joining = false;
char ssid[33] = "", password[65] = "", pairCode[33] = "", session[33] = "";
uint64_t sequence = 0;
int64_t lastSample = 0, lastHeartbeat = 0, acceptedAt = 0, lastDrain = 0, joinAt = 0;
// Bounded backlog only. Never block sensor acquisition on a TCP send.
uint8_t output[8192];
size_t head = 0, pending = 0;
char networkInput[112];
size_t networkUsed = 0;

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
  Wire.write(reg); Wire.write(value);
  if (Wire.endTransmission() != 0) return false;
  delay(10);
  uint8_t actual = 0;
  return readRegisters(reg, &actual, 1) && actual == value;
}

bool configureSensor() {
  uint8_t identity = 0;
  if (!busReady || !readRegisters(0x75, &identity, 1) || identity != 0x70) return false;
  // Same bench ranges/filter as USB: +/-4 g, +/-500 dps, data-ready 200 Hz.
  return configureRegister(0x6B, 0x01) && configureRegister(0x6C, 0x00) &&
         configureRegister(0x6A, 0x00) && configureRegister(0x23, 0x00) &&
         configureRegister(0x37, 0x00) && configureRegister(0x38, 0x01) &&
         configureRegister(0x1A, 0x03) && configureRegister(0x1B, 0x08) &&
         configureRegister(0x1C, 0x08) && configureRegister(0x1D, 0x03) &&
         configureRegister(0x19, 0x04);
}

void closeLink() {
  streaming = stopping = false;
  client.stop();
  head = pending = networkUsed = 0;
  session[0] = 0;
}

void abortStream(const char *reason) {
  Serial.printf("WIFI_STREAM_ABORT %s\n", reason);  // No credentials/commands.
  if (client.connected()) {
    char error[96];
    int n = snprintf(error, sizeof(error), "#ERROR %s\n", reason);
    if (n > 0 && n < (int)sizeof(error)) send(client.fd(), error, n, MSG_DONTWAIT);
  }
  closeLink();  // Never claim successful STOP after loss/backpressure.
}

bool queueText(const char *text) {
  size_t size = strlen(text);
  if (size > sizeof(output) - pending) { abortStream("bounded_queue_full"); return false; }
  if (pending == 0) lastDrain = esp_timer_get_time();
  for (size_t i = 0; i < size; ++i) output[(head + pending + i) % sizeof(output)] = text[i];
  pending += size;
  return true;
}

bool hex32(const char *value) {
  if (strlen(value) != 32) return false;
  for (unsigned i = 0; i < 32; ++i)
    if (!((value[i] >= '0' && value[i] <= '9') || (value[i] >= 'a' && value[i] <= 'f'))) return false;
  return true;
}

void networkCommand(char *line) {
  if (strncmp(line, "START ", 6) == 0 && strlen(line) == 71 && line[38] == ' ') {
    line[38] = 0;
    if (streaming || stopping || session[0] || !hex32(line + 6) || !hex32(line + 39) || strcmp(line + 39, pairCode) != 0) {
      abortStream("start_refused"); return;
    }
    strcpy(session, line + 6);
    sequence = 0;
    if (!configureSensor()) { abortStream("identity_or_configuration"); return; }
    delay(200);
    char metadata[224];
    snprintf(metadata, sizeof(metadata), "#EFRPS_MPU6500_WIFI_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500 session=%s\n", session);
    if (!queueText(metadata) || !queueText(HEADER)) return;
    uint8_t ignored = 0;
    if (!readRegisters(0x3A, &ignored, 1)) { abortStream("status_read"); return; }
    lastHeartbeat = lastSample = esp_timer_get_time();
    streaming = true;
  } else if (strncmp(line, "PING ", 5) == 0 && streaming && strcmp(line + 5, session) == 0) {
    lastHeartbeat = esp_timer_get_time();
  } else if (strncmp(line, "STOP ", 5) == 0 && streaming && strcmp(line + 5, session) == 0) {
    streaming = false;
    char marker[112];
    snprintf(marker, sizeof(marker), "#STOPPED session=%s samples=%llu\n", session, (unsigned long long)sequence);
    if (queueText(marker)) stopping = true;
  } else abortStream("invalid_command_or_session");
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
  const int64_t acquired = esp_timer_get_time();  // Actual acquisition, NOT seq*5000 or arrival time.
  if (!readRegisters(0x3B, b, sizeof(b))) { abortStream("sample_read"); return; }
  lastSample = acquired;
  constexpr float RAD = 0.017453292519943295f;
  char line[192];
  int n = snprintf(line, sizeof(line), "%llu,%lld,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n",
    (unsigned long long)sequence, (long long)acquired,
    signedWord(b) / 8192.0f, signedWord(b + 2) / 8192.0f, signedWord(b + 4) / 8192.0f,
    signedWord(b + 8) / 65.5f * RAD, signedWord(b + 10) / 65.5f * RAD, signedWord(b + 12) / 65.5f * RAD);
  if (n <= 0 || n >= (int)sizeof(line)) { abortStream("sample_encoding"); return; }
  if (queueText(line)) ++sequence;
}

void flushNetwork() {
  if (!pending) return;
  size_t size = min(pending, sizeof(output) - head);
  size = min(size, size_t(1024));
  int sent = send(client.fd(), output + head, size, MSG_DONTWAIT);
  if (sent > 0) {
    head = (head + sent) % sizeof(output); pending -= sent;
    lastDrain = esp_timer_get_time();
  } else if (sent == 0 || (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) {
    abortStream("tcp_send_failed"); return;
  }
  if (pending && esp_timer_get_time() - lastDrain > 250000) { abortStream("tcp_backpressure"); return; }
  if (stopping && !pending) closeLink();  // FIN follows complete ordered STOP bytes.
}

void serialCommand(const char *line) {
  if (client.connected() || streaming || stopping || joining) { Serial.println("SETUP_BUSY"); return; }
  if (strncmp(line, "SSID ", 5) == 0 && strlen(line + 5) > 0 && strlen(line + 5) <= 32) {
    strcpy(ssid, line + 5); Serial.println("SSID_SET");
  } else if (strncmp(line, "PASS ", 5) == 0 && strlen(line + 5) >= 8 && strlen(line + 5) <= 63) {
    strcpy(password, line + 5); Serial.println("PASS_SET");
  } else if (strcmp(line, "CONNECT") == 0 && ssid[0] && password[0]) {
    if (serving) { server.end(); serving = false; }
    WiFi.disconnect();
    WiFi.begin(ssid, password);
    memset(ssid, 0, sizeof(ssid)); memset(password, 0, sizeof(password));
    joining = true; joinAt = esp_timer_get_time();
    Serial.println("WIFI_CONNECTING");
  } else Serial.println("SETUP_COMMAND_REFUSED");
}

void pollSetup() {
  static char input[112];
  static size_t used = 0;
  static bool overflow = false;
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      input[used] = 0;
      if (overflow) Serial.println("SETUP_COMMAND_TOO_LONG"); else serialCommand(input);
      memset(input, 0, sizeof(input)); used = 0; overflow = false;
    } else if (used < sizeof(input) - 1) input[used++] = c;
    else overflow = true;
  }
  if (joining && WiFi.status() == WL_CONNECTED) {
    joining = false; server.begin(); serving = true;
    Serial.printf("WIFI_READY ip=%s port=%u\n", WiFi.localIP().toString().c_str(), PORT);
    Serial.printf("PAIR_CODE %s\n", pairCode);  // Per-boot secret; never share screenshots of this line.
  } else if (joining && esp_timer_get_time() - joinAt > 20000000) {
    joining = false; WiFi.disconnect(); Serial.println("WIFI_CONNECT_FAILED reenter_SSID_and_PASS");
  }
  if (serving && WiFi.status() != WL_CONNECTED) {
    abortStream("wifi_lost"); server.end(); serving = false;
    Serial.println("WIFI_LOST explicit_CONNECT_required");
  }
}

void pollNetwork() {
  if (!serving) return;
  NetworkClient incoming = server.accept();
  if (incoming) {
    if (client.connected()) incoming.stop();
    else {
      closeLink(); client = incoming; client.setNoDelay(true);
      acceptedAt = esp_timer_get_time();
    }
  }
  if (!client.connected()) {
    if (streaming || stopping || session[0]) abortStream("host_disconnected");
    return;
  }
  if (!session[0] && esp_timer_get_time() - acceptedAt > 3000000) { abortStream("start_timeout"); return; }
  // Bound command work each pass so a peer cannot starve acquisition.
  for (unsigned budget = 0; budget < 112 && client.available(); ++budget) {
    char c = client.read();
    if (c == '\r') continue;
    if (c == '\n') {
      networkInput[networkUsed] = 0;
      networkCommand(networkInput);
      memset(networkInput, 0, sizeof(networkInput)); networkUsed = 0;
      if (!client.connected()) return;
    } else if (networkUsed < sizeof(networkInput) - 1) networkInput[networkUsed++] = c;
    else { abortStream("command_overflow"); return; }
  }
  sampleIfReady();
  if (client.connected()) flushNetwork();
}

void setup() {
  Serial.begin(460800);
  busReady = Wire.begin(4, 5, 400000); Wire.setTimeOut(20);
  WiFi.persistent(false); WiFi.mode(WIFI_STA); WiFi.setAutoReconnect(false);
  // Low-latency preview; evaluate battery consumption separately.
  WiFi.setSleep(false);
  uint8_t random[16]; esp_fill_random(random, sizeof(random));
  for (unsigned i = 0; i < sizeof(random); ++i) snprintf(pairCode + 2*i, 3, "%02x", random[i]);
}

void loop() {
  // Preserve the USB firmware's workaround for core 3.3.12's periodic loop delay.
  do {
    pollSetup(); pollNetwork();
    if (loopTaskWDTEnabled) feedLoopWDT();
    delay(1);
  } while (streaming || stopping);
}
