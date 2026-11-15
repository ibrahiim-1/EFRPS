// Execute the actual firmware packet encoder/send policy with synthetic 200 Hz
// acquisition and a bounded FIFO. No Arduino, BLE stack, radio or allocation.
#include "../../hardware/EFRPS_MPU6500_BLE/BleSendPolicy.h"
#include "../../hardware/EFRPS_MPU6500_BLE/BlePacket.h"
static BlePacket queue[128];
static unsigned char wire[1001 * 20];
static BleSendPolicy policy;
static unsigned head, queued, produced, sent, high, ended;
extern "C" {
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
