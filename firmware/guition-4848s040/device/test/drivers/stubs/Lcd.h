// The canvas as a list of the squares filled in it.
#pragma once
#include <Arduino.h>
#include <ResidentRenderTargets.h>
#include <vector>

struct GFXcanvas16 {
  struct Square { int x, y, w, h; };
  std::vector<Square> filled;
  void fillRect(int x, int y, int w, int h, uint16_t) { filled.push_back({x, y, w, h}); }
  void fillScreen(uint16_t) { filled.clear(); }
  template <class... A> void drawRect(A...) {}
  template <class... A> void drawLine(A...) {}
  template <class... A> void drawTriangle(A...) {}
  template <class... A> void fillTriangle(A...) {}
  template <class... A> void fillRoundRect(A...) {}
  template <class... A> void drawFastHLine(A...) {}
  template <class... A> void drawPixel(A...) {}
  template <class... A> void setCursor(A...) {}
  void setTextSize(int) {}
  void setTextColor(int) {}
  void setTextWrap(bool) {}
  void print(const char*) {}
  void print(const String&) {}
};

namespace Lcd {
constexpr int WIDTH = 480, HEIGHT = 480;
struct Canvas : GFXcanvas16 { void clearClip() {} };
inline Canvas picture;
inline GFXcanvas16* canvas = &picture;
struct Panel : Resident::PanelTarget {
  int32_t width() const override { return WIDTH; }
  int32_t height() const override { return HEIGHT; }
  void blit(int32_t, int32_t, int32_t, int32_t, const uint16_t*) override {}
};
inline Panel panel;
inline uint16_t rgb565(int r, int g, int b) { return (r >> 3) << 11 | (g >> 2) << 5 | b >> 3; }
inline void present() {}
inline void presentDirty() {}
inline void setBrightness(float) {}
inline float brightness() { return 1; }
}  // namespace Lcd

namespace RgbPanel {
inline void toImage(int&, int&) {}
}
