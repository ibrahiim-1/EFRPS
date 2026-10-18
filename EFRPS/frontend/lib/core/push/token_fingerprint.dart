import 'dart:convert';
import 'dart:typed_data';

/// SHA-256 hex of a device token, matching the backend's
/// `hashlib.sha256(token.encode('utf-8')).hexdigest()`.
///
/// Implemented here so enrollment does not add a crypto package. The result is
/// a fingerprint, not a reversible copy of the token.
String tokenFingerprint(String token) {
  if (token.isEmpty) {
    throw ArgumentError.value(token, 'token', 'must be non-empty');
  }
  return sha256Hex(utf8.encode(token));
}

/// Lowercase hex SHA-256 of [bytes].
String sha256Hex(List<int> bytes) {
  final digest = _sha256(bytes);
  final buffer = StringBuffer();
  for (final byte in digest) {
    buffer.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

const List<int> _k = <int>[
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

int _rotr(int value, int bits) =>
    ((value >> bits) | (value << (32 - bits))) & 0xffffffff;

Uint8List _sha256(List<int> message) {
  final bitLength = message.length * 8;
  final withOne = message.length + 1;
  final remainder = (withOne + 8) % 64;
  final zeroPad = remainder == 0 ? 0 : 64 - remainder;
  final total = withOne + zeroPad + 8;
  final padded = Uint8List(total);
  padded.setRange(0, message.length, message);
  padded[message.length] = 0x80;
  final data = ByteData.sublistView(padded);
  data.setUint32(total - 8, (bitLength >> 32) & 0xffffffff);
  data.setUint32(total - 4, bitLength & 0xffffffff);

  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;
  final schedule = List<int>.filled(64, 0);

  for (var offset = 0; offset < total; offset += 64) {
    for (var i = 0; i < 16; i++) {
      schedule[i] = data.getUint32(offset + (i * 4));
    }
    for (var i = 16; i < 64; i++) {
      final s0 =
          _rotr(schedule[i - 15], 7) ^
          _rotr(schedule[i - 15], 18) ^
          (schedule[i - 15] >> 3);
      final s1 =
          _rotr(schedule[i - 2], 17) ^
          _rotr(schedule[i - 2], 19) ^
          (schedule[i - 2] >> 10);
      schedule[i] = (schedule[i - 16] + s0 + schedule[i - 7] + s1) & 0xffffffff;
    }

    var a = h0;
    var b = h1;
    var c = h2;
    var d = h3;
    var e = h4;
    var f = h5;
    var g = h6;
    var h = h7;
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e) & 0xffffffff & g);
      final temp1 = (h + s1 + ch + _k[i] + schedule[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
    h5 = (h5 + f) & 0xffffffff;
    h6 = (h6 + g) & 0xffffffff;
    h7 = (h7 + h) & 0xffffffff;
  }

  final out = Uint8List(32);
  final view = ByteData.sublistView(out);
  view.setUint32(0, h0);
  view.setUint32(4, h1);
  view.setUint32(8, h2);
  view.setUint32(12, h3);
  view.setUint32(16, h4);
  view.setUint32(20, h5);
  view.setUint32(24, h6);
  view.setUint32(28, h7);
  return out;
}
