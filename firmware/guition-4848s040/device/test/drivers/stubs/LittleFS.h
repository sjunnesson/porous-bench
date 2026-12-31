// The board's file system as AppStore.h sees it. Opening a file to write empties it there and then
// (esp_littlefs syncs after opening), what is written is there once the file is closed, and a file that
// ran out of room stays as it was when it was opened; close() says nothing. A rename happens whole.
#pragma once
#include <Arduino.h>
#include <map>
#include <memory>

struct PowerCut {};

struct Flash {
  std::map<std::string, std::string> files;
  size_t room = 1 << 20;
  int cutBefore = 0, steps = 0;  // the power goes just before this change to the flash (0: it stays)
  void change() { if (++steps == cutBefore) throw PowerCut(); }
};
extern Flash flash;

struct File {
  std::string path, buffer;
  bool open_ = false, writes = false;
  size_t at = 0;
  explicit operator bool() const { return open_; }
  size_t write(const uint8_t* p, size_t n) { return buffer.append((const char*)p, n), n; }
  size_t size() const { return flash.files[path].size(); }
  size_t readBytes(char* to, size_t n) {
    const std::string& all = flash.files[path];
    n = min(n, all.size() - at);
    memcpy(to, all.data() + at, n);
    return at += n, n;
  }
  String readString() {
    String s;
    char c;
    while (readBytes(&c, 1)) s.concat(&c, 1);
    return s;
  }
  void close() {
    if (!open_) return;
    open_ = false;
    if (!writes) return;
    size_t others = 0;
    for (auto& f : flash.files) if (f.first != path) others += f.second.size();
    if (others + buffer.size() > flash.room) return;
    flash.change();
    flash.files[path] = buffer;
  }
};

struct LittleFSStub {
  bool begin(bool) { return true; }
  bool exists(const char* p) { return flash.files.count(p); }
  File open(const char* p, const char* mode) {
    File f;
    f.path = p, f.writes = *mode == 'w';
    if (f.writes) flash.change(), flash.files[p] = "";
    f.open_ = exists(p);
    return f;
  }
  bool rename(const char* a, const char* b) {
    if (!exists(a)) return false;
    flash.change();
    flash.files[b] = flash.files[a], flash.files.erase(a);
    return true;
  }
  bool remove(const char* p) {
    if (!exists(p)) return false;
    flash.change();
    return flash.files.erase(p);
  }
};
inline LittleFSStub LittleFS;
