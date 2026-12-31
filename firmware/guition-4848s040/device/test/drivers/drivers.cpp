// The parts of the drivers that a Mac can say something about: a saved app outlives whatever stops the
// next one from being saved, a QR code is always one that holds its text, and a touch chip that starts
// late is found. The sources are the board's own (run.sh copies them beside the stand-ins in stubs/).
#include <LittleFS.h>
#include <ResidentLuaModule.h>
#include "AppStore.h"
#include "ScreenDriver.h"
#include "TouchDriver.h"
#include "Lcd.h"
#include <Wire.h>
extern "C" {
#include "lua/lauxlib.h"
}
#include <qrcode.h>
#include <map>
#include <string>
#include <vector>

int allocations = 0;
Flash flash;
std::string nvs;
static uint32_t now = 0;
uint32_t millis() { return now; }

static int bad = 0;
static void check(bool ok, const char* what) {
  printf("%s  %s\n", ok ? "ok " : "BAD", what);
  bad += !ok;
}

static std::string app(char c, size_t n) { return std::string(n, c); }

static void saving() {
  const std::string old = app('a', 20000), next = app('b', 30000);
  AppStore store;
  store.begin();

  flash = Flash(), nvs = "from before";
  check(store.load().s == "from before", "an app kept by an older firmware is loaded");
  check(store.save(old.c_str(), old.size()) && store.load().s == old && nvs.empty(), "an app is saved and loaded again, and the older copy goes");
  check(store.save(next.c_str(), next.size()) && store.load().s == next && flash.files.size() == 1, "the next one takes its place, and no other file is left");

  allocations = 0;
  store.load();
  check(allocations == 1, "loading asks for memory once");

  // The power goes before each change to the flash in turn: what comes back is one app or the other, whole.
  bool whole = true, both[2] = {};
  int cuts = 0;
  for (int k = 1;; k++) {
    flash = Flash();
    store.save(old.c_str(), old.size());
    flash.steps = 0, flash.cutBefore = k;
    try {
      store.save(next.c_str(), next.size());
      break;
    } catch (PowerCut) {
      cuts++;
    }
    flash.cutBefore = 0;
    const std::string got = store.load().s;
    whole = whole && (got == old || got == next);
    both[got == next] = true;
    // And the board goes on as if nothing had been: the app can be saved again, and forgotten.
    whole = whole && store.save(next.c_str(), next.size()) && store.load().s == next && flash.files.size() == 1;
  }
  printf("     the power cut before each of the %d changes to the flash\n", cuts);
  check(whole && cuts >= 3, "a power cut while an app is saved leaves an app, whole");

  flash = Flash(), flash.room = 40000;
  store.save(old.c_str(), old.size());
  check(!store.save(next.c_str(), next.size()) && store.load().s == old && flash.files.size() == 1, "no room for the next app: it says so, and the one before is still there");
  store.clear();
  check(store.load().s.empty() && flash.files.empty(), "a forgotten app is gone");
}

// The code screen.qr drew at (0, 0) with scale 1, as rows of '1' and '0', or "" for a Lua error.
static std::vector<std::string> drawn(lua_State* L, const std::string& text) {
  Lcd::canvas->filled.clear();
  lua_getglobal(L, "screen");
  lua_getfield(L, -1, "qr");
  lua_pushinteger(L, 0), lua_pushinteger(L, 0);
  lua_pushlstring(L, text.data(), text.size());
  lua_pushinteger(L, 1);
  const bool ok = lua_pcall(L, 4, 0, 0) == LUA_OK;
  lua_settop(L, 0);
  if (!ok) return {};
  int size = 0;
  for (auto& s : Lcd::canvas->filled) size = max(size, max(s.x, s.y) + 1);
  std::vector<std::string> rows(size, std::string(size, '0'));
  for (auto& s : Lcd::canvas->filled) rows[s.y][s.x] = '1';
  return rows;
}

static void codes(const char* out) {
  lua_State* L = luaL_newstate();
  ScreenDriver screen;
  lua_newtable(L);
  Resident::LuaModule m(L, &screen);
  screen.registerModule(m);
  lua_setglobal(L, "screen");
  FILE* f = out ? fopen(out, "w") : nullptr;
  // What each version holds, from the standard (ISO/IEC 18004), for bytes at level L.
  const std::map<int, int> holds = {{3, 53}, {4, 78}, {5, 106}, {6, 134}, {7, 154}, {8, 192}, {9, 230}, {10, 271}};
  bool smallest = true;
  for (int n = 1; n <= 271; n++) {
    std::string text;
    for (int i = 0; i < n; i++) text += "the quick brown fox jumps over a lazy dog, "[(n + i) % 43];
    int version = 3;
    while (holds.at(version) < n) version++;
    const std::vector<std::string> rows = drawn(L, text);
    smallest = smallest && (int)rows.size() == 17 + 4 * version;
    if (f) {
      fprintf(f, "%s\n%d\n", text.c_str(), (int)rows.size());
      for (auto& r : rows) fprintf(f, "%s\n", r.c_str());
    }
  }
  if (f) fclose(f);
  check(smallest, "1 to 271 bytes: each is drawn as the smallest code that holds it");
  check(drawn(L, app('x', 272)).empty(), "272 bytes are an error, not a code");
  lua_close(L);
}

struct Touch : TouchDriver {
  using TouchDriver::update;
};

static void touching() {
  Wire = WireStub();
  Touch touch;
  touch.begin();
  Wire.asked = 0;
  for (int i = 0; i < 3000; i++) now++, touch.update();
  check(Wire.asked >= 2 && Wire.asked <= 4, "a touch chip that doesn't answer is asked again every second, no more");
  Wire.awake = true;
  for (int i = 0; i < 1100; i++) now++, touch.update();
  Wire.status = 0x81, Wire.point[0] = 100, Wire.point[2] = 200;
  for (int i = 0; i < 20; i++) now++, touch.update();
  check(touch.pressed(), "once it answers, a finger is felt");
  Wire.status = 0x80;
  for (int i = 0; i < 20; i++) now++, touch.update();
  check(!touch.pressed(), "and its going");
}

int main(int, char** v) {
  saving();
  codes(v[1]);
  touching();
  printf(bad ? "%d BAD\n" : "all well\n", bad);
  return bad != 0;
}
