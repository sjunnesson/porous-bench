// As much of Arduino as Adafruit GFX and Lcd.cpp use, for the test on a Mac (../run.sh).
#pragma once
#include <math.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <algorithm>
#include <string>
using std::max;
using std::min;
#define constrain(v, lo, hi) ((v) < (lo) ? (lo) : (v) > (hi) ? (hi) : (v))
#define radians(deg) ((deg) * 0.017453292519943295)
#define PROGMEM
#define F(s) (s)
typedef bool boolean;
typedef uint8_t byte;
class __FlashStringHelper;
struct String : std::string {
  using std::string::string;
};
uint32_t millis();
uint32_t micros();
inline void delay(uint32_t) {}
inline void yield() {}
#include "Print.h"
struct SerialStub {
  void printf(const char*, ...) {}
  void println(const char* = "") {}
};
extern SerialStub Serial;
