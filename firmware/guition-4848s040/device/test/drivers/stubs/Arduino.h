// As much of Arduino as the drivers under test use (../run.sh).
#pragma once
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <algorithm>
#include <string>
using std::max;
using std::min;
#define constrain(v, lo, hi) ((v) < (lo) ? (lo) : (v) > (hi) ? (hi) : (v))
#define RTC_NOINIT_ATTR
extern int allocations;  // how often a String asked for memory
struct String {
  std::string s;
  String() {}
  String(const char* c) : s(c) {}
  bool reserve(size_t n) {
    if (n > s.capacity()) allocations++, s.reserve(n);
    return true;
  }
  bool concat(const char* c, size_t n) {
    reserve(s.size() + n);
    s.append(c, n);
    return true;
  }
  size_t length() const { return s.size(); }
  int indexOf(char c, int from) const { return (int)s.find(c, from); }
  String substring(int a, int b) const { return s.substr(a, b - a).c_str(); }
  String substring(int a) const { return s.substr(a).c_str(); }
  bool startsWith(const char* c) const { return s.rfind(c, 0) == 0; }
};
uint32_t millis();
struct SerialStub {
  template <class... A> void printf(const char*, A...) {}
};
inline SerialStub Serial;
