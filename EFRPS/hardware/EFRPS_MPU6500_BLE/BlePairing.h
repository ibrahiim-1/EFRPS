#pragma once
// Production NVS policy, templated so the same code runs with a synthetic store.
// Missing key creates once. Corrupt/failed storage refuses, never silently rotates.
template <typename Store, typename Fill>
bool bleLoadPairing(Store &store, unsigned char *code, Fill fill, bool rotate = false) {
  if (!store.begin("efrps-ble", false)) return false;
  bool ok = true;
  const bool writing = rotate || !store.isKey("pair-v1");
  if (writing) {
    fill(code, 16);
    ok = store.putBytes("pair-v1", code, 16) == 16;
  }
  unsigned char saved[16] = {};
  ok = ok && store.getBytesLength("pair-v1") == 16 && store.getBytes("pair-v1", saved, 16) == 16;
  if (ok && writing) {
    for (unsigned i = 0; i < 16; ++i) if (saved[i] != code[i]) ok = false;
  }
  if (ok) for (unsigned i = 0; i < 16; ++i) code[i] = saved[i];
  else for (unsigned i = 0; i < 16; ++i) code[i] = 0;
  store.end();
  return ok;
}
