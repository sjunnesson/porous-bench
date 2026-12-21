// Lcd's canvas (../../lib/drivers/src/Lcd.cpp, as the firmware compiles it) against a plain picture kept
// beside it: the same things drawn into both, in runs between flips that leave most of the picture alone,
// so that what a frame lacks has to come over from the newest by the tiles noted. After every flip the frame
// shown must be the picture, pixel for pixel, at each turn of the picture. run.sh builds it for a 480 panel
// (30 tiles across, a 32-bit mask) and a 720 one (45 tiles, a 64-bit mask).
#include "Lcd.h"
#include <vector>

SerialStub Serial;
static uint32_t s_ms = 0;
uint32_t millis() { return s_ms += 7; }  // time passes, so a wait for a free frame ends
uint32_t micros() { return millis() * 1000; }

namespace RgbPanel {
static uint16_t* s_frame[3];
static const uint16_t *s_shown, *s_scanned;
static uint32_t s_latches = 0;
static int s_rot = 0;
bool begin(int) { return true; }
int frames(uint16_t** out, int max) {
  for (int i = 0; i < 3 && i < max; i++) {
    if (!s_frame[i]) s_frame[i] = (uint16_t*)calloc(WIDTH * HEIGHT, 2);
    out[i] = s_frame[i];
  }
  s_shown = s_scanned = s_frame[0];
  return 3;
}
void show(const uint16_t* f) { s_shown = f; }
bool inUse(const uint16_t* f) { return f == s_shown || f == s_scanned; }
uint32_t latches() { return s_latches; }
bool setRotation(int d) { return s_rot = d, true; }
int rotation() { return s_rot; }
void setBacklight(float) {}
float backlight() { return 1; }
static void scan() { s_scanned = s_shown, s_latches++; }  // a vertical sync: the frame named is the one read
}  // namespace RgbPanel

static const int W = Lcd::WIDTH, H = Lcd::HEIGHT;
static uint32_t s_seed = 12345;
static int rnd(int n) { return (int)((s_seed = s_seed * 1664525u + 1013904223u) >> 8) % n; }

static std::vector<uint16_t> picture;
static void set(int x, int y, uint16_t c) {
  if (x >= 0 && x < W && y >= 0 && y < H) picture[y * W + x] = c;
}
static void rect(int x, int y, int w, int h, uint16_t c) {
  for (int j = y; j < y + h; j++)
    for (int i = x; i < x + w; i++) set(i, j, c);
}

static int run(int rotation) {
  for (auto& f : RgbPanel::s_frame)
    if (f) memset(f, 0, W * H * 2);
  picture.assign(W * H, 0);
  Lcd::Canvas c;
  if (!c.begin(rotation)) return printf("no frames\n"), 1;
  int flips = 0;
  for (int round = 0; round < 400; round++) {
    for (int n = 1 + rnd(6); n > 0; n--) {
      uint16_t colour = (uint16_t)rnd(65536);
      int x = rnd(W + 40) - 20, y = rnd(H + 40) - 20;
      switch (rnd(8)) {
        case 0: {  // a rectangle, often small, sometimes over most of the picture
          int w = 1 + rnd(rnd(4) ? 60 : W), h = 1 + rnd(rnd(4) ? 60 : H);
          c.fillRect(x, y, w, h, colour);
          rect(x, y, w, h, colour);
          break;
        }
        case 1:
          for (int k = 0; k < 20; k++) {
            int px = rnd(W), py = rnd(H);
            c.drawPixel(px, py, colour);
            set(px, py, colour);
          }
          break;
        case 2: {  // along the far edges, where the last tiles are
          c.fillRect(W - 5, y, 5, 40, colour);
          rect(W - 5, y, 5, 40, colour);
          c.fillRect(x, H - 3, 50, 3, colour);
          rect(x, H - 3, 50, 3, colour);
          break;
        }
        case 3: {
          int w = 1 + rnd(W);
          c.drawFastHLine(x, y, w, colour);
          rect(x, y, w, 1, colour);
          break;
        }
        case 4: {
          int h = 1 + rnd(H);
          c.drawFastVLine(x, y, h, colour);
          rect(x, y, 1, h, colour);
          break;
        }
        case 5: {  // an image, big-endian as lgfx and LVGL hand them over
          int w = 1 + rnd(90), h = 1 + rnd(90);
          std::vector<uint8_t> be(w * h * 2);
          for (int i = 0; i < w * h; i++) {
            uint16_t p = (uint16_t)rnd(65536);
            be[i * 2] = p >> 8, be[i * 2 + 1] = (uint8_t)p;
            set(x + i % w, y + i / w, p);
          }
          c.pushBE(x, y, w, h, be.data());
          break;
        }
        case 6: {  // a diagonal: Bresenham here and there must agree, so it's drawn end to end both ways
          int x1 = rnd(W), y1 = rnd(H), x0 = rnd(W), y0 = rnd(H);
          c.drawLine(x0, y0, x1, y1, colour);
          if (x0 == x1 || y0 == y1) rect(min(x0, x1), min(y0, y1), abs(x1 - x0) + 1, abs(y1 - y0) + 1, colour);
          else {
            int dx = abs(x1 - x0), sx = x0 < x1 ? 1 : -1, dy = -abs(y1 - y0), sy = y0 < y1 ? 1 : -1, err = dx + dy;
            for (int px = x0, py = y0;;) {
              set(px, py, colour);
              if (px == x1 && py == y1) break;
              int e2 = 2 * err;
              if (e2 >= dy) err += dy, px += sx;
              if (e2 <= dx) err += dx, py += sy;
            }
          }
          break;
        }
        case 7:
          if (rnd(10) == 0) c.fillScreen(colour), rect(0, 0, W, H, colour);
          break;
      }
    }
    if (!c.flip()) continue;
    flips++;
    RgbPanel::show(c.newest());
    if (rnd(3)) RgbPanel::scan();  // not every flip gets a scan of its own: frames stay in use for longer
    const uint16_t* f = c.newest();
    for (int y = 0; y < H; y++) {
      for (int x = 0; x < W; x++) {
        int fx = x, fy = y;
        if (rotation == 90) fx = H - 1 - y, fy = x;
        else if (rotation == 180) fx = W - 1 - x, fy = H - 1 - y;
        else if (rotation == 270) fx = y, fy = W - 1 - x;
        if (f[fy * W + fx] != picture[y * W + x]) {
          printf("FAILED: %d x %d turned %d, flip %d: picture (%d, %d) is %04x in the frame, %04x drawn\n", W, H, rotation,
                 flips, x, y, f[fy * W + fx], picture[y * W + x]);
          return 1;
        }
      }
    }
  }
  printf("canvas %d x %d (%d-bit rows of tiles) turned %d: %d flips, each the picture drawn\n", W, H,
         (int)sizeof(Lcd::Canvas::Mask) * 8, rotation, flips);
  return 0;
}

int main() {
  int failed = 0;
  for (int rotation : {0, 90, 180, 270}) failed += run(rotation);
  return failed;
}
