// The I2C bus with a GT911 on it, which answers once it has started.
#pragma once
#include <Arduino.h>
struct WireStub {
  bool awake = false;
  uint8_t status = 0, point[4] = {};
  int asked = 0;  // how often the bus was used
  void begin(int, int, int) {}
  void setTimeOut(int) {}
  void beginTransmission(uint8_t) { n = 0; }
  void write(uint8_t b) { if (n < 3) sent[n++] = b; }
  int endTransmission(bool = true) {
    asked++;
    if (!awake) return 2;
    reg = sent[0] << 8 | sent[1], at = 0;
    if (n == 3 && reg == 0x814E) status = sent[2];
    return 0;
  }
  int requestFrom(uint8_t, uint8_t count) { return awake ? count : 0; }
  int read() {
    const int r = reg + at++;
    if (r >= 0x8140 && r < 0x8144) return "911"[r - 0x8140];
    if (r == 0x814E) return status;
    return r >= 0x8150 && r < 0x8154 ? point[r - 0x8150] : 0;
  }
private:
  uint8_t sent[3] = {};
  int n = 0, reg = 0, at = 0;
};
inline WireStub Wire;
