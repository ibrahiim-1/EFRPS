// Execute the actual firmware packet encoder/send policy with synthetic 200 Hz
// acquisition and a bounded FIFO. No Arduino, BLE stack, radio or allocation.
#include "../../hardware/EFRPS_MPU6500_BLE/BleSendPolicy.h"
#include "../../hardware/EFRPS_MPU6500_BLE/BlePacket.h"
#include "../../hardware/EFRPS_MPU6500_BLE/BlePairing.h"
// Synthetic NVS persists across Store instances, like separate cold boots.
struct PairMemory { unsigned char bytes[16]; unsigned length = 0, writes = 0; bool present = false; };
struct PairStore {
  PairMemory &memory; unsigned fail = 0;
  bool begin(const char *, bool) { return fail != 1; }
  bool isKey(const char *) { return memory.present; }
  unsigned putBytes(const char *, const unsigned char *value, unsigned n) {
    if (fail == 2) return 0;
    memory.present = true; memory.length = n; ++memory.writes;
    for (unsigned i=0;i<n;++i) memory.bytes[i] = value[i];
    return n;
  }
  unsigned getBytesLength(const char *) { return memory.length; }
  unsigned getBytes(const char *, unsigned char *value, unsigned n) {
    if (fail == 3) return 0;
    for (unsigned i=0;i<n;++i) value[i] = memory.bytes[i];
    return n;
  }
  void end() {}
};
static void fixtureFill(unsigned char *out, unsigned n) { for(unsigned i=0;i<n;++i) out[i]=0x11; }
static void rotatedFill(unsigned char *out, unsigned n) { for(unsigned i=0;i<n;++i) out[i]=0x22; }
static BlePacket queue[128];
static unsigned char wire[1001 * 20];
static BleSendPolicy policy;
static unsigned head, queued, produced, sent, high, ended;
extern "C" {
int pairing_policy() {
  PairMemory memory; unsigned char first[16]={}, rebooted[16]={};
  PairStore boot{memory};
  if (!bleLoadPairing(boot, first, fixtureFill) || memory.writes != 1) return 1;
  PairStore coldBoot{memory};
  if (!bleLoadPairing(coldBoot, rebooted, rotatedFill) || memory.writes != 1) return 2;
  for (unsigned i=0;i<16;++i) if(first[i]!=rebooted[i] || rebooted[i]!=0x11) return 3;
  memory.length=15;
  if (bleLoadPairing(coldBoot, rebooted, fixtureFill) || memory.writes != 1) return 4;
  memory.length=16;
  if (!bleLoadPairing(coldBoot, rebooted, rotatedFill, true) || memory.writes != 2) return 5;
  for (unsigned i=0;i<16;++i) if(rebooted[i]!=0x22) return 6;
  for(unsigned failure=1;failure<=3;++failure) {
    PairMemory empty; PairStore broken{empty, failure};
    if (bleLoadPairing(broken, rebooted, fixtureFill)) return 7+failure;
  }
  return 0;
}
int simulate(unsigned mode) {
  policy.reset(); head = queued = produced = sent = high = ended = 0;
  const unsigned char raw[14] = {0xe0,0, 0,0, 0x20,0, 0,0, 0xff,0xdf, 0,98, 0,65};
  for (unsigned now = 0; now <= 6000000; now += 1000) {
    ended = now;
    if (now <= 5000000 && now % 5000 == 0) {
      if (queued == 128) return 3;
      bleEncode(queue[(head + queued) % 128], produced, 0xfff0bdc0UL + now, raw);
      ++produced; ++queued; if (queued > high) high = queued;
    }
    for (unsigned budget = 0; budget < 4 && queued; ++budget) {
      if (policy.expired(now)) return 1;
      if (!policy.due(now)) break;
      int code = 0;
      if (mode && sent >= 271) {
        if (mode == 3) code = 7;
        else if (mode == 2 || now < 1655000) code = 6;
      }
      auto result = policy.result(code, now);
      if (result == BleSendPolicy::FATAL) return code == 6 ? 1 : 2;
      if (result == BleSendPolicy::RETRY) break;
      for (unsigned i = 0; i < 20; ++i) wire[sent * 20 + i] = queue[head].bytes[i];
      ++sent; head = (head + 1) % 128; --queued;
    }
    if (sent == 1001 && !queued) return 0;
  }
  return 4;
}
unsigned char *data() { return wire; }
unsigned count() { return sent; }
unsigned high_water() { return high; }
unsigned retry_count() { return policy.retries(); }
unsigned longest_us() { return unsigned(policy.longestUs()); }
unsigned ended_us() { return ended; }
}
