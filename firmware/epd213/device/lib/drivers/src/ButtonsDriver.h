// `button`: up to two keys, index 0 (key A) and 1 (key B). Gestures arrive in
// on_event as on the M5Stick and Bench: `tap` { index, count } on a release
// before 500 ms (with the legacy `button` event alongside), `hold`
// { index, held = true } at 500 ms and { held = false } on release.
// button.press_count() is taps since the app loaded, both keys together.
//
// Key A is also Resident's system button: during the boot countdown a tap
// loads the saved app now, a long press forgets it Held through boot for
// 3 s, it opens the WiFi setup portal and keeps the saved network
// (Resident's SandboxConfig::wifiPortalHoldMs, on by default since 0.16.0).
// Where key A is BOOT, a strapping pin, press it just after reset, not
// through it (that starts the ROM's download mode): Resident asks a second
// or more after reset, once the board has waited for a monitor and lit its
// screen.
//
// Keys pull their pin to GND and get the internal pull-up. On the Waveshare
// driver board key A is IO12, which has no pull-up of its own (it's a boot
// strap that must read low at reset), so the pull-up goes on once we run.
#pragma once
#include <cstdint>
#include <ResidentLuaModule.h>
#include <ResidentSystemButton.h>

class ButtonsDriver : public Resident::SystemButton {
public:
  ButtonsDriver(int8_t pinA, int8_t pinB = -1) : _keys{{pinA}, {pinB}} {}

  const char* name() const override { return "button"; }
  void registerModule(Resident::LuaModule& m) override {
    m.method<ButtonsDriver, &ButtonsDriver::pressCount>("press_count");
  }
  void begin() override;
  void update() override;
  void onAppReset() override { _taps = 0; }

  bool pressed() override;  // key A, debounced, for the runtime, in setup() too

private:
  static constexpr uint32_t DEBOUNCE_MS = 30;
  static constexpr uint32_t HOLD_MS = 500;

  struct Key {
    int8_t pin = -1;
    bool raw = false;      // last raw reading (true = pressed)
    bool down = false;     // debounced
    bool held = false;     // hold already sent for this press
    uint32_t changedMs = 0;
    uint32_t downMs = 0;
  };

  void updateKey(Key& k, int index, uint32_t now);
  int pressCount(lua_State* L);

  Key _keys[2];
  int _taps = 0;
};
