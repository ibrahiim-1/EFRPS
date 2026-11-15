#pragma once
// Exact 20-byte little-endian payload: seq u32, actual acquisition microseconds
// modulo 2^32, then six signed i16 registers. Temperature register is excluded.
struct BlePacket { unsigned char bytes[20]; };
inline void blePut32(unsigned char *out, unsigned long value) {
  for (unsigned i = 0; i < 4; ++i) out[i] = (value >> (i * 8)) & 255;
}
inline void bleEncode(BlePacket &out, unsigned long seq, unsigned long timestamp, const unsigned char *raw) {
  blePut32(out.bytes, seq); blePut32(out.bytes + 4, timestamp);
  for (unsigned i = 0; i < 6; ++i) {
    unsigned source = i < 3 ? 2 * i : 2 * i + 2;
    out.bytes[8 + 2 * i] = raw[source + 1]; out.bytes[9 + 2 * i] = raw[source];
  }
}
