#pragma once

// Allocation-free transport policy shared by the sketch and host regression.
// No Arduino/socket dependency: tests execute this SAME C++ as WebAssembly.
class WiFiTxQueue {
 public:
  static constexpr unsigned CAPACITY = 8192;
  static constexpr unsigned BATCH_BYTES = 1024;
  static constexpr unsigned long long BATCH_US = 20000;
  static constexpr unsigned long long STALL_US = 500000;
  static constexpr unsigned long long RETRY_US = 5000;

  void reset() {
    head_ = count_ = high_ = waits_ = 0;
    first_ = progress_ = retry_ = longest_ = 0;
  }

  bool append(const char *data, unsigned size, unsigned long long now) {
    if (size > CAPACITY - count_) return false;
    if (!size) return true;
    if (!count_) { first_ = progress_ = now; retry_ = 0; }
    for (unsigned i = 0; i < size; ++i) bytes_[(head_ + count_ + i) % CAPACITY] = data[i];
    count_ += size;
    if (count_ > high_) high_ = count_;
    return true;
  }

  bool due(unsigned long long now, bool drain) const {
    return count_ && now >= retry_ &&
      (drain || count_ >= BATCH_BYTES || now - first_ >= BATCH_US);
  }

  const char *data() const { return bytes_ + head_; }
  unsigned size() const {
    unsigned n = count_ < CAPACITY - head_ ? count_ : CAPACITY - head_;
    return n < BATCH_BYTES ? n : BATCH_BYTES;
  }

  bool consume(unsigned n, unsigned long long now) {
    if (!n || n > size()) return false;
    observe(now);
    head_ = (head_ + n) % CAPACITY;
    count_ -= n;
    progress_ = now; retry_ = 0;
    return true;
  }

  void wait(unsigned long long now) {
    observe(now); ++waits_; retry_ = now + RETRY_US;
  }

  bool expired(unsigned long long now) {
    observe(now);
    return count_ && (now < progress_ || now - progress_ >= STALL_US);
  }

  unsigned pending() const { return count_; }
  unsigned highWater() const { return high_; }
  unsigned waits() const { return waits_; }
  unsigned long long longestStallUs() const { return longest_; }

 private:
  void observe(unsigned long long now) {
    if (count_ && now >= progress_ && now - progress_ > longest_) longest_ = now - progress_;
  }
  char bytes_[CAPACITY];
  unsigned head_ = 0, count_ = 0, high_ = 0, waits_ = 0;
  unsigned long long first_ = 0, progress_ = 0, retry_ = 0, longest_ = 0;
};
