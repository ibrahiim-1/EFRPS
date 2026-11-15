// Freestanding exports for testing the real firmware header, no radio/Arduino.
#include "../../hardware/EFRPS_MPU6500_WiFi/WiFiTxQueue.h"
static WiFiTxQueue queue;
static char input[256];
extern "C" {
void reset() { queue.reset(); }
char *input_buffer() { return input; }
int push(unsigned size, unsigned now) { return size <= sizeof(input) && queue.append(input, size, now); }
int due(unsigned now, int drain) { return queue.due(now, drain != 0); }
const char *data() { return queue.data(); }
unsigned size() { return queue.size(); }
int consume(unsigned n, unsigned now) { return queue.consume(n, now); }
void wait(unsigned now) { queue.wait(now); }
int expired(unsigned now) { return queue.expired(now); }
unsigned pending() { return queue.pending(); }
unsigned high_water() { return queue.highWater(); }
unsigned waits() { return queue.waits(); }
unsigned longest_stall() { return (unsigned)queue.longestStallUs(); }
unsigned capacity() { return WiFiTxQueue::CAPACITY; }
}
