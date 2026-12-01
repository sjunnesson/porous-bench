#include "ButtonsDriver.h"
#include <Arduino.h>

extern "C" {
  #include "lua/lua.h"
  #include "lua/lualib.h"
  #include "lua/lauxlib.h"
}

void ButtonsDriver::begin() {
  uint32_t now = millis();
  for (int i = 0; i < 2; i++) {
    Key& k = _keys[i];
    if (k.pin < 0) continue;
    pinMode(k.pin, INPUT_PULLUP);
    delayMicroseconds(100);  // a pin with no pull-up of its own (epd213's IO12) rises first
    // A key held since before boot is down from the start, not 30 ms after
    // the first update(): Resident's setup() asks pressed() a few
    // milliseconds from now whether it's held for the WiFi portal.
    k.raw = k.down = digitalRead(k.pin) == LOW;
    k.changedMs = k.downMs = now;
    Serial.printf("[button] %d on GPIO %d%s\n", i, k.pin, k.down ? ", held" : "");
  }
}

// Resident reads key A in setup() too, waiting on it through the boot hold
// for the WiFi portal, before the loop has called update() once, so pressed()
// moves key A's debounce on itself rather than return the level update() last
// left. A change it sees sends its tap or hold as update() would have.
bool ButtonsDriver::pressed() {
  if (_keys[0].pin < 0) return false;
  updateKey(_keys[0], 0, millis());
  return _keys[0].down;
}

void ButtonsDriver::update() {
  uint32_t now = millis();
  for (int i = 0; i < 2; i++) {
    if (_keys[i].pin >= 0) updateKey(_keys[i], i, now);
  }
}

void ButtonsDriver::updateKey(Key& k, int index, uint32_t now) {
  bool raw = digitalRead(k.pin) == LOW;
  if (raw != k.raw) { k.raw = raw; k.changedMs = now; }

  if (k.raw != k.down && now - k.changedMs >= DEBOUNCE_MS) {
    k.down = k.raw;
    if (k.down) {
      k.downMs = now;
      k.held = false;
    } else if (k.held) {
      Resident::EventField f[] = {
        {"index", Resident::EventField::INT, {.i = index}},
        {"held", Resident::EventField::BOOL, {.b = false}},
      };
      sendEvent("hold", f, 2);
    } else {
      _taps++;
      Resident::EventField f[] = {
        {"index", Resident::EventField::INT, {.i = index}},
        {"count", Resident::EventField::INT, {.i = _taps}},
      };
      sendEvent("tap", f, 2);
      sendEvent("button", f, 2);  // legacy name, alongside tap
    }
  }

  if (k.down && !k.held && now - k.downMs >= HOLD_MS) {
    k.held = true;
    Resident::EventField f[] = {
      {"index", Resident::EventField::INT, {.i = index}},
      {"held", Resident::EventField::BOOL, {.b = true}},
    };
    sendEvent("hold", f, 2);
  }
}

int ButtonsDriver::pressCount(lua_State* L) {
  lua_pushinteger(L, _taps);
  return 1;
}
