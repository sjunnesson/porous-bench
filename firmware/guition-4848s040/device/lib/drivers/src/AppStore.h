// Where Resident keeps the last app for the next boot: a file on the 12 MB
// LittleFS partition instead of an NVS blob.
//
// A flash write stops the cache, and with it the PSRAM the panel is scanned
// from: the picture glitches while it writes. On this board it comes back by
// itself, in place, so nothing needs doing after a save (stage 1's FLASH test,
// 2026-10-26: seven 256 KB writes of up to 2.5 s, the border intact after each).
//
// Resident saves an app that loaded cleanly so a reboot brings it back, by
// default into NVS. The NVS partition is 20 KB and also holds Wi-Fi and the
// `store` module: on the S3-Touch-LCD-2 a 17 KB app failed to save
// ("persist_too_big", silent) and a reboot brought back an older, smaller one.
// Here the app goes to /app.lua from the start; the `store` module's data
// stays in NVS.
//
// Resident doesn't call begin() on a store the board supplies: main.cpp does,
// before sandbox.setup().
#pragma once
#include <LittleFS.h>
#include <ResidentNvsStore.h>
#include "BootGuard.h"

class AppStore : public Resident::NvsPersistentStore {
public:
  bool begin() override {
    bool nvs = NvsPersistentStore::begin();
    _fs = LittleFS.begin(true);  // the "spiffs" partition, formatted the first time
    Serial.printf("[store] apps saved to %s\n", _fs ? "LittleFS" : "NVS (LittleFS didn't mount)");
    return nvs;
  }

  // The new app is written to a file beside the old one and takes its place whole: written over it, a
  // power cut or a full flash halfway left neither.
  bool save(const char* source, size_t len) override {
    if (!_fs) return NvsPersistentStore::save(source, len);
    File f = LittleFS.open(NEXT, "w");
    bool ok = f && f.write((const uint8_t*)source, len) == len;
    f.close();  // writes the last of it, and doesn't say how that went:
    f = LittleFS.open(NEXT, "r");
    ok = ok && f && f.size() == len;
    f.close();
    ok = ok && LittleFS.rename(NEXT, PATH);
    if (ok) NvsPersistentStore::clear();  // an older copy in NVS would only confuse a fallback
    else LittleFS.remove(NEXT);
    Serial.printf("[store] app %s: %u bytes\n", ok ? "saved" : "NOT saved, the one before is kept", (unsigned)len);
    return ok;
  }

  String load() override {
    if (BootGuard::holding()) return String();  // it keeps crashing the board: BootGuard.h
    if (_fs && LittleFS.exists(PATH)) {
      File f = LittleFS.open(PATH, "r");
      String s = whole(f);
      f.close();
      Serial.printf("[store] app loaded: %u bytes\n", (unsigned)s.length());
      return s;
    }
    return NvsPersistentStore::load();  // saved before this firmware
  }

  void clear() override {
    if (_fs) LittleFS.remove(PATH), LittleFS.remove(NEXT);  // NEXT: left by a power cut during a save
    NvsPersistentStore::clear();
  }

private:
  static constexpr const char* PATH = "/app.lua";
  static constexpr const char* NEXT = "/app.new";

  // A file in one go, or nothing. Its own readString goes a byte at a time, and asks for more memory every
  // 16 of them.
  static String whole(File& f) {
    String s;
    const size_t len = f.size();
    if (!s.reserve(len)) return s;
    char part[256];
    while (s.length() < len) {
      const size_t got = f.readBytes(part, min(sizeof(part), len - s.length()));
      if (!got || !s.concat(part, got)) return String();
    }
    return s;
  }

  bool _fs = false;
};
