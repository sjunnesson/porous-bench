// Courier has two dead ends a bad stretch of Wi-Fi can leave a board in until someone reboots it. After
// 10 failed reconnects (~10 min) it stops trying ("manual reboot required"), and when Wi-Fi drops during
// a reconnect it opens its setup portal and waits there with no timeout. Seen on the S3-Touch-LCD-2:
// joined to a distant access point at -93 dBm, every relay connect timed out and it went offline until a
// reboot. The app keeps running meanwhile, so the first is kicked back into reconnecting in place; the
// portal, only when the board was online earlier this boot (a first setup keeps it), is left by
// rebooting, which brings the saved app back. The same file on every board (tests/board-timing.test.ts).
// It's meant for one file: main.cpp.
#pragma once
#include <Arduino.h>
#include <Resident.h>

namespace KeepConnecting {

// Call it in loop(), after the sandbox's own.
inline void loop(Resident::Sandbox& sandbox) {
  static Courier::State last = Courier::State::Booting;
  static uint32_t since = 0;
  static bool wasOnline = false;
  Courier::State state = sandbox.courier().getState();
  if (state != last) {
    last = state;
    since = millis();
  }
  if (state == Courier::State::Connected) wasOnline = true;
  uint32_t stuck = millis() - since;
  if (state == Courier::State::ConnectionFailed && stuck >= 60000) {
    Serial.println("[net] Courier gave up; reconnecting again");
    sandbox.courier().reconnect();
  } else if (state == Courier::State::WifiConfiguring && wasOnline && stuck >= 180000) {
    Serial.println("[net] Wi-Fi lost into the setup portal; rebooting");
    delay(100);
    ESP.restart();
  }
}

}  // namespace KeepConnecting
