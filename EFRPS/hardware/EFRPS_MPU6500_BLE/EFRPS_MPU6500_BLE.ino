// Trusted-proximity BLE PREVIEW only. Per-device NVS code; no Wi-Fi/model/cloud.
#include <Wire.h>
#include <Preferences.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLE2902.h>
#include <esp_timer.h>
#include <esp_random.h>
#include <atomic>
#include "BlePacket.h"
#include "BleSendPolicy.h"
#include "BlePairing.h"
#if !defined(CONFIG_NIMBLE_ENABLED)
#error This preview uses the installed ESP32-C3 NimBLE stack.
#endif
#include <host/ble_gatt.h>
#include <host/ble_hs_mbuf.h>
#include <host/ble_gap.h>

const char *SERVICE = "b25b1000-079e-48b2-927f-8a0e12735c01";
const char *INFO = "b25b1001-079e-48b2-927f-8a0e12735c01";
const char *CONTROL = "b25b1002-079e-48b2-927f-8a0e12735c01";
const char *DATA = "b25b1003-079e-48b2-927f-8a0e12735c01";
const char *STATE = "b25b1004-079e-48b2-927f-8a0e12735c01";
const char *META = "EFRPS_BLE_V1 who=0x70 chip raw_i16 acc_lsb_g=8192 gyro_lsb_dps=65.5 rate=200 range_g=4 range_dps=500 packet=20 le t_us=u32";
constexpr uint8_t IMU = 0x68;
struct Command { uint8_t bytes[17]; };
QueueHandle_t samplesQueue, commandsQueue;
BLECharacteristic *dataChar;
BLEServer *server;
TaskHandle_t senderTask;
bool busReady, authorized = false, used = false;
uint8_t pairCode[16], session[16] = {}, publicState[22] = {};
uint8_t state = 0;
portMUX_TYPE stateMux = portMUX_INITIALIZER_UNLOCKED;
std::atomic<bool> connected(false), lost(false), startRequest(false), stopRequest(true), acquiring(false);
std::atomic<bool> configured(false);
std::atomic<uint8_t> failure(0);
std::atomic<uint32_t> count(0), heartbeat(0), highWater(0);
std::atomic<uint32_t> notifyStatus(0), notifyCode(0);
std::atomic<bool> sending(false), requestParameters(false), subscribed(false);
BleSendPolicy sendPolicy;
bool pairingReady = false;

void printPairCode() {
  Serial.print("PAIR_CODE "); for (uint8_t b : pairCode) Serial.printf("%02x", b); Serial.println();
}
void pairingSerial() {
  // Explicit local USB provisioning only, never while connected/acquiring.
  static char line[20]; static unsigned used = 0; static bool overflow = false;
  for (unsigned budget = 0; budget < 32 && Serial.available(); ++budget) {
    const char c = Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      line[used] = '\0';
      if (!overflow && !connected && !acquiring && !startRequest) {
        if (strcmp(line, "SHOW_PAIR") == 0) printPairCode();
        else if (strcmp(line, "ROTATE_PAIR") == 0) {
          Preferences store;
          if (bleLoadPairing(store, pairCode, esp_fill_random, true)) {
            Serial.println("BLE_PAIRING rotated laptop_resave_required"); printPairCode();
          } else {
            pairingReady = false; BLEDevice::getAdvertising()->stop();
            Serial.println("BLE_PAIRING_FAILED storage reboot_required");
          }
        } else if (used) Serial.println("BLE_PAIRING_COMMAND_REFUSED");
      } else if (used) Serial.println("BLE_PAIRING_COMMAND_REFUSED busy_or_invalid");
      used = 0; overflow = false;
    } else if (used < sizeof(line)-1) line[used++] = c;
    else overflow = true;
  }
}

bool readRegisters(uint8_t reg, uint8_t *out, uint8_t n) {
  Wire.beginTransmission(IMU); Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(IMU, n) != n) { while (Wire.available()) Wire.read(); return false; }
  for (uint8_t i = 0; i < n; ++i) out[i] = Wire.read();
  return true;
}
bool configureRegister(uint8_t reg, uint8_t value) {
  Wire.beginTransmission(IMU); Wire.write(reg); Wire.write(value);
  if (Wire.endTransmission() != 0) return false;
  vTaskDelay(pdMS_TO_TICKS(10)); uint8_t actual;
  return readRegisters(reg, &actual, 1) && actual == value;
}
bool configureSensor() {
  uint8_t who;
  if (!busReady || !readRegisters(0x75, &who, 1) || who != 0x70) return false;
  return configureRegister(0x6B, 1) && configureRegister(0x6C, 0) &&
    configureRegister(0x6A, 0) && configureRegister(0x23, 0) &&
    configureRegister(0x37, 0) && configureRegister(0x38, 1) &&
    configureRegister(0x1A, 3) && configureRegister(0x1B, 8) &&
    configureRegister(0x1C, 8) && configureRegister(0x1D, 3) && configureRegister(0x19, 4);
}
void publish(uint8_t next) {
  state = next;
  uint8_t value[22] = {state, failure.load()};
  blePut32(value + 2, count.load()); memcpy(value + 6, session, 16);
  portENTER_CRITICAL(&stateMux); memcpy(publicState, value, 22); portEXIT_CRITICAL(&stateMux);
}
// Acquisition owns Wire and the produced count. No BLE/Serial calls here.
void acquireTask(void *) {
  int64_t lastSample = 0;
  for (;;) {
    if (startRequest.exchange(false)) {
      acquiring = true;  // Also means configuration is in progress; no reset while true.
      if (!configureSensor()) failure = 1;
      vTaskDelay(pdMS_TO_TICKS(200));
      uint8_t ignored;
      if (!failure && !readRegisters(0x3A, &ignored, 1)) failure = 2;
      lastSample = esp_timer_get_time();
      configured = !failure;
    }
    if (acquiring) {
      if (!connected || stopRequest || failure) acquiring = false;
      else if (uint32_t(millis() - heartbeat.load()) > 3000) { failure = 6; acquiring = false; }
      else if (configured) {
        uint8_t ready, raw[14];
        if (!readRegisters(0x3A, &ready, 1)) failure = 2;
        else if (ready & 1) {
          const int64_t timestamp = esp_timer_get_time();
          if (!readRegisters(0x3B, raw, 14)) failure = 3;
          else {
            BlePacket packet;
            bleEncode(packet, count.load(), uint32_t(timestamp), raw);
            if (xQueueSend(samplesQueue, &packet, 0) != pdTRUE) failure = 4;
            else { ++count; uint32_t n = uxQueueMessagesWaiting(samplesQueue); if (n > highWater) highWater = n; }
            lastSample = timestamp;
          }
        } else if (esp_timer_get_time() - lastSample > 50000) failure = 7;
      }
    }
    vTaskDelay(1);
  }
}
class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer *) override { connected = true; requestParameters = true; }
  void onDisconnect(BLEServer *) override { connected = false; subscribed = false; stopRequest = true; lost = true; }
};
class ControlCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *characteristic) override {
    String value = characteristic->getValue(); Command command;
    if (value.length() != 17) failure = 8;
    else { memcpy(command.bytes, value.c_str(), 17); if (xQueueSend(commandsQueue, &command, 0) != pdTRUE) failure = 8; }
    characteristic->setValue(""); // Do not retain the access token in characteristic storage.
  }
};
class StateCallbacks : public BLECharacteristicCallbacks {
  void onRead(BLECharacteristic *characteristic) override {
    uint8_t value[22];
    portENTER_CRITICAL(&stateMux); memcpy(value, publicState, 22); portEXIT_CRITICAL(&stateMux);
    characteristic->setValue(value, 22);
  }
};
class DataCallbacks : public BLECharacteristicCallbacks {
  void onSubscribe(BLECharacteristic *, ble_gap_conn_desc *, uint16_t value) override {
    subscribed = (value & 1) != 0;
  }
  void onStatus(BLECharacteristic *, Status status, uint32_t code) override {
    if (status != SUCCESS_NOTIFY) {
      // Preserve first failure, numeric only. Never print from BLE callback.
      if (!failure) {
        notifyStatus = uint32_t(status); notifyCode = code;
        // NimBLE emits a notify-attempt event inside notify_custom as well as
        // returning its status. That return decides queue ownership/retry.
        // Any later asynchronous failure remains fatal; never blindly resend.
        if (!sending || xTaskGetCurrentTaskHandle() != senderTask) failure = 5;
      }
    }
  }
};
void setup() {
  Serial.begin(460800);
  senderTask = xTaskGetCurrentTaskHandle();
  busReady = Wire.begin(4, 5, 400000); Wire.setTimeOut(20);
  samplesQueue = xQueueCreate(128, sizeof(BlePacket));
  commandsQueue = xQueueCreate(4, sizeof(Command));
  if (!samplesQueue || !commandsQueue) { Serial.println("BLE_INIT_FAILED queue"); return; }
  BLEDevice::init("EFRPS-IMU"); BLEDevice::setMTU(23); // Each sample fits even the minimum ATT MTU.
  Preferences store;
  pairingReady = bleLoadPairing(store, pairCode, esp_fill_random);
  if (!pairingReady) { Serial.println("BLE_PAIRING_FAILED storage"); return; }
  server = BLEDevice::createServer(); server->setCallbacks(new ServerCallbacks());
  server->advertiseOnDisconnect(false); // Restart only after acquisition has stopped/queues cleared.
  BLEService *service = server->createService(BLEUUID(SERVICE), 20);
  auto info = service->createCharacteristic(INFO, BLECharacteristic::PROPERTY_READ); info->setValue(META);
  auto control = service->createCharacteristic(CONTROL, BLECharacteristic::PROPERTY_WRITE); control->setCallbacks(new ControlCallbacks());
  dataChar = service->createCharacteristic(DATA, BLECharacteristic::PROPERTY_NOTIFY);
  dataChar->addDescriptor(new BLE2902()); dataChar->setCallbacks(new DataCallbacks());
  auto status = service->createCharacteristic(STATE, BLECharacteristic::PROPERTY_READ); status->setCallbacks(new StateCallbacks());
  service->start(); publish(0);
  if (xTaskCreate(acquireTask, "imu_acquire", 4096, nullptr, 2, nullptr) != pdPASS) {
    Serial.println("BLE_INIT_FAILED task"); return;
  }
  auto advertising = BLEDevice::getAdvertising(); advertising->addServiceUUID(SERVICE);
  advertising->setScanResponse(true); advertising->setMinPreferred(6); advertising->setMaxPreferred(12);
  BLEDevice::startAdvertising();
  Serial.println("BLE_READY revision=4 name=EFRPS-IMU preview_only model_ready=False pairing=persistent");
  Serial.println("BLE_PAIRING stored usb_SHOW_PAIR_to_provision");
}
void loop() {
  if (!pairingReady || !server || !samplesQueue || !commandsQueue) { delay(100); return; }
  pairingSerial();
  if (lost && !acquiring && !startRequest) {
    lost = false; authorized = used = false; failure = 0; count = highWater = 0;
    notifyStatus = notifyCode = 0;
    sendPolicy.reset();
    xQueueReset(samplesQueue); xQueueReset(commandsQueue); memset(session, 0, 16); publish(0);
    BLEDevice::startAdvertising(); Serial.println("BLE_DISCONNECTED fresh_capture_required");
  }
  Command command;
  if (connected && !lost && requestParameters.exchange(false)) {
    // Request, never assume, 7.5..15 ms / zero peripheral latency. Central may refuse.
    bool requested = server->requestConnParams(server->getConnId(), 6, 12, 0, 400);
    Serial.printf("BLE_LINK_PARAMS requested=%u\n", requested);
  }
  if (connected && !lost && xQueueReceive(commandsQueue, &command, 0) == pdTRUE) {
    uint8_t op = command.bytes[0];
    if (op == 1 && !used && memcmp(command.bytes + 1, pairCode, 16) == 0) authorized = true;
    else if (op == 2 && authorized && !used && state == 0 && !acquiring) {
      used = true; authorized = false; memcpy(session, command.bytes + 1, 16);
      count = highWater = 0; failure = 0; notifyStatus = notifyCode = 0; xQueueReset(samplesQueue);
      sendPolicy.reset();
      ble_gap_conn_desc link;
      if (ble_gap_conn_find(server->getConnId(), &link) == 0)
        Serial.printf("BLE_LINK interval_ms=%.2f latency=%u mtu=%u\n", link.conn_itvl * 1.25,
          link.conn_latency, server->getPeerMTU(server->getConnId()));
      heartbeat = millis(); stopRequest = false; configured = false;
      acquiring = true; publish(1); startRequest = true;
    } else if ((op == 3 || op == 4) && used && memcmp(command.bytes + 1, session, 16) == 0 && (state == 1 || state == 2)) {
      if (op == 3) heartbeat = millis(); else { stopRequest = true; publish(3); }
    } else failure = 8;
    memset(&command, 0, sizeof(command));
  }
  if (failure && state != 5) {
    stopRequest = true; publish(5);
    Serial.printf("BLE_STREAM_ABORT code=%u samples=%lu queue_high_water=%lu notify_status=%lu notify_code=%lu retries=%u\n",
      failure.load(), (unsigned long)count.load(), (unsigned long)highWater.load(),
      (unsigned long)notifyStatus.load(), (unsigned long)notifyCode.load(), sendPolicy.retries());
  }
  if ((state == 1 || state == 2 || state == 3) && connected && !failure) {
    if (state == 1 && configured && !startRequest) publish(2);
    BlePacket packet;
    // Bounded work; acquisition runs independently even if the BLE stack is busy.
    for (unsigned budget = 0; budget < 4 && xQueuePeek(samplesQueue, &packet, 0) == pdTRUE; ++budget) {
      const uint64_t now = esp_timer_get_time();
      if (sendPolicy.expired(now)) { failure = 9; break; }
      if (!sendPolicy.due(now)) break;
      if (!subscribed) { failure = 5; break; }
      // Fresh mbuf on each attempt. NimBLE CONSUMES it on every result; never
      // free/reuse it after notify_custom, and never use NULL as custom payload.
      auto buffer = ble_hs_mbuf_from_flat(packet.bytes, sizeof(packet.bytes));
      sending = true;
      const int result = buffer ? ble_gatts_notify_custom(server->getConnId(), dataChar->getHandle(), buffer) : BLE_HS_ENOMEM;
      sending = false;
      const auto action = sendPolicy.result(result, esp_timer_get_time());
      if (result) { notifyStatus = uint32_t(BLECharacteristicCallbacks::ERROR_GATT); notifyCode = result; }
      if (action == BleSendPolicy::RETRY) break; // Keep queue head, acquisition continues.
      if (action == BleSendPolicy::FATAL) { failure = result == BLE_HS_ENOMEM ? 9 : 5; break; }
      xQueueReceive(samplesQueue, &packet, 0); // Only an accepted packet is removed.
      if (failure) break;
    }
    if (state == 3 && !failure && !acquiring && !startRequest && uxQueueMessagesWaiting(samplesQueue) == 0) {
      publish(4); Serial.printf("BLE_STOPPED samples=%lu queue_high_water=%lu retries=%u max_retry_stall_ms=%.3f\n",
        (unsigned long)count.load(), (unsigned long)highWater.load(), sendPolicy.retries(), sendPolicy.longestUs() / 1000.0);
    }
  }
  delay(1);
}
