// Resident's own store: the app of a firmware from before AppStore.h.
#pragma once
#include <ResidentPersistentStore.h>
extern std::string nvs;
namespace Resident {
struct NvsPersistentStore : PersistentStore {
  bool begin() override { return true; }
  bool save(const char* s, size_t n) override { return nvs.assign(s, n), true; }
  String load() override { return nvs.c_str(); }
  void clear() override { nvs.clear(); }
};
}  // namespace Resident
