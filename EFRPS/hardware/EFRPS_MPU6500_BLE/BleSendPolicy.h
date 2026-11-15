#pragma once
// Only a synchronously refused NimBLE ENOMEM (6) is retryable. The SAME queue
// head is retained until accepted. No resend of an already accepted packet.
class BleSendPolicy {
 public:
  enum Result { ACCEPTED, RETRY, FATAL };
  void reset() { blocked_ = false; first_ = next_ = longest_ = 0; retries_ = 0; }
  bool due(unsigned long long now) const { return !blocked_ || now >= next_; }
  bool expired(unsigned long long now) const { return blocked_ && now - first_ >= 500000; }
  Result result(int code, unsigned long long now) {
    if (blocked_ && now - first_ > longest_) longest_ = now - first_;
    if (!code) { blocked_ = false; return ACCEPTED; }
    if (code != 6) return FATAL;
    if (!blocked_) { blocked_ = true; first_ = now; }
    ++retries_; next_ = now + 5000;
    return expired(now) ? FATAL : RETRY;
  }
  unsigned retries() const { return retries_; }
  unsigned long long longestUs() const { return longest_; }
 private:
  bool blocked_ = false;
  unsigned retries_ = 0;
  unsigned long long first_ = 0, next_ = 0, longest_ = 0;
};
