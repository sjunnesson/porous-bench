# Resident on the Waveshare ESP32-S3-Touch-LCD-2

Firmware that puts the Waveshare ESP32-S3-Touch-LCD-2 on Resident's relay, so porous.systems Bench
can mirror apps onto it. One PlatformIO project per stage of Resident's start-building guide, each
buildable on its own; Resident is pinned by commit (0.14.0, `89ba835`; stage 3 on Bench's fork at `8f5aa1f`, 0.16.0 plus the tick interval, the event drain, and `lgfx`'s `pushImage` and clip rectangle), so nothing needs cloning.

```
device-no-resident/       stage 1: chip info, a test card, I2C scan, touch crosshair
device-minimal-resident/  stage 2: Wi-Fi portal, WebSocket to the relay, status and device ID
device/                   stage 3: the drivers; DEVICE-SKILL.md and check apps in device-apps/
```

Build and flash a stage with `pio run -t upload` in its folder. The board shows up as a USB
Serial/JTAG port (`/dev/cu.usbmodem…`); if it doesn't, hold BOOT while pressing RST.

Stage 3's first build compiles ESP-IDF to rebuild the Arduino core with its own settings (about
four minutes; see "Speed and memory"). It rebuilds the libraries inside the shared `~/.platformio`
framework package, so building another board's project afterwards reinstalls the prebuilt ones, and
the next build here compiles its own again. Build one project at a time.

## What stage 3 gives apps

`screen` (M5Stick verbs), `lgfx` (LovyanGFX-style), `lvgl` (LVGL 9 via luavgl), `button` (BOOT:
`tap` / `hold`), `touchscreen` (CST816D: `read()`, `touch_*` events), `imu` (QMI8658), `screens`
(`"main"`: 240×320, 16-bit, dark, brightness). Lua and LVGL live in the 8 MB PSRAM. Bench's board
entry (`waveshare-esp32-s3-touch-lcd-2`: screen, lgfx, lvgl, 8192 KB) names the chip's PSRAM: with
an app running, ~5.2 MB of it stays free (the firmware's own code takes 2.75 MB since 2026-11-06)
and ~105 KB of internal RAM with LVGL in use (see "Speed and memory").

**Arduino core 3.3.12** (ESP-IDF 5.5, pioarduino's platform `55.03.312`, pinned) since 2026-11-01,
as the C6 builds, so the two no longer reinstall each other's packages in `~/.platformio`; it was
espressif32@6.12.0 (core 2.0.17, the last 2.x, IDF 4.4). It took the backlight's PWM calls
(`ledcAttach(pin, …)`, `ledcWrite(pin, …)`), Courier's WebSocket client as a library
(`esp_websocket_client`, out of the prebuilt IDF since 5), `lib_ignore = SD` (Adafruit's ST7789
library brings the registry's AVR SD, which deep LDF built for LVGL's disabled SD driver), and
`../../core3.py`: Resident's library fixes from the C6, `-O2` per file, LVGL's comparator left a
warning under GCC 14, and LVGL's `property_name_compare` declared `int` (IDF 5 made `int32_t` a
`long` on the S3, so its `int32_t` declaration no longer matched its `int` definition). Measured
against 2.0.17: the flame 29 fps (28), LVGL's 48 px box 62-64 fps at 0.8 ms a push (65.6, 0.8), a
full-frame push 25.1 ms (23.4), static RAM 65,928 → 70,820 bytes, flash 2.54 → 2.78 MB; touch,
the IMU, BOOT taps and holds and the backlight all checked with `driver-check.lua`.

`lgfx` also has `pushImage`, plain (RGB565) or through a palette with a transparent index, and
`setClipRect` / `clearClipRect` (Resident's fork at `8f5aa1f`, branch `bench-v0.16.0`; since
2026-11-01, as on the Guition 4848S040). The canvas writes both kinds of image straight into its
buffer, marking the tiles they cover, and clips everything drawn into it, `screen` included, until
the app clears the clip or the next app starts. The palette is made native once and kept until it
changes (1.5 KB of static RAM, as on the Guition). Flash 2,539,245 → 2,541,849 bytes, static RAM
64,376 → 65,928. Flashed and checked on the board 2026-11-01 with `device-apps/image-check.lua`
(the same app in Bench draws the same): a plain block whole and one half off the edge, a palette
sprite's transparent hole and out-of-palette corners showing the stripes under them, and fills,
lines, a circle, text, `screen.fill_rect` and an image all cut to the clip. A 240×20 push takes
0.22 ms (~44 KB a millisecond into the frame; a whole screen ~3.5 ms), before the flip. And an app
that leaves a clip set no longer cuts the next app's black start: after one that filled white and
left a 40×40 clip, the next app's first flip was all black.

Brought up and tested on hardware 2026-10-12: device type `s3-lcd2`, firmware `s3-lcd2-0.1`.

## What bring-up taught

- **Staying online:** joined to a distant access point at -93 dBm (the near one reads -77 to -82),
  every relay connect timed out, and Courier gave up after 10 attempts until a reboot. Courier has
  two such dead ends (giving up, and a setup portal with no timeout when Wi-Fi drops mid-reconnect);
  `KeepConnecting.h` (every board has it since 2026-12-24) reconnects out of the first and reboots out of the second when
  the board was online earlier. The `[heartbeat]` line prints the signal, channel and access point:
  read it first when the board drops off. Opening the serial port resets the board.
- **Chip:** ESP32-S3 (QFN56) rev v0.2, 8 MB embedded octal PSRAM (`qio_opi`), 16 MB flash, on
  Arduino core 3.3.12 (2.0.17 until 2026-11-01). Native USB only: `ARDUINO_USB_MODE=1` and
  `ARDUINO_USB_CDC_ON_BOOT=1`, or Serial stays silent. `Serial.setTxTimeoutMs(0)`: plugged into a
  computer with no monitor open, a print would otherwise wait for room (up to 2 s on core 3.x).
- **Panel:** Adafruit's ST7789 driver at `init(240, 320)` sends SWRESET (the LCD's reset isn't wired,
  so the pin is -1) and INVON, with no RAM offset. Rotation 2 (MADCTL 0x00) is the panel's native
  scan: USB-C at the bottom. Colours, edges and orientation checked on a test card.
- **The frame:** `screen`, `lgfx`, LVGL and the status text share one 240×320 RGB565 canvas (150 KB,
  in PSRAM). Adafruit's driver pushed a full frame in ~25 ms, blocking; stage 3 uses ESP-IDF's
  pushes only what changed instead (see "Speed" below).
- **Backlight:** GPIO1, PWM at 10 kHz, 10-bit, as Waveshare runs it; dark until driven.
- **I2C (SDA 48, SCL 47, 400 kHz):** touch at 0x15, IMU at 0x6B, and an unlisted device at 0x7E
  that nothing here uses.
- **Touch (CST816D, chip ID 0xB6):** polled every 10 ms, INT and RST unused. Its coordinates are the
  picture's: a crosshair drawn at the reported point sits under the finger.
- **IMU (QMI8658):** reads the first samples as zeros right after it's turned on (wait ~80 ms). Its
  axes don't line up with the screen's: face-up it reads z = -1 g, the right edge tipped down reads
  chip -y and the bottom edge chip +x, so x and y swap as well as change sign. A first fix that only
  flipped signs looked right for diagonal tilts and was wrong; `device-apps/imu-check.lua` walks
  through each tilt and a turn and logs what the IMU saw, which settled it. Bench's frame (x right,
  y down the screen, z out of it) is mirror-image to the chip's, so the gyro gets its own mapping
  (`ImuDriver.cpp`): gx is the rate the bottom edge tips down, gy minus the rate the right edge does
  (as Bench's `imu.ts`), gz positive turning counter-clockwise seen from above. The gyro drifts a few
  °/s at rest (-4 on one axis): the driver averages half a second at boot and subtracts it, so keep
  the board still while it starts. Lying on a desk it reads ~0.06 g of tilt, so a tilt-ball app's
  ball drifts slowly to an edge where Bench's would sit still.
- **LVGL timers outlived their app.** Resident keeps one Lua state for as long as the board runs, and
  on 0.10.2 an app reset deleted the old app's objects but not its `lvgl.Timer`s. Mirroring the
  flame a second time left the first one's 30 fps timer calling into deleted objects ("expect lua
  lvgl object, got null", which luavgl draws as a box on the screen, not on serial) and holding its
  memory. We reported it (inanimate-tech/resident#61) and ran our own timer reaper until Resident
  0.12.0 fixed it: app reset now calls `luavgl_app_reset` from Inanimate's luavgl fork, which frees
  the old app's timers, anims, top-layer objects and styles. 0.12.0 needs that fork at `b982422` or
  later, or the board won't link. Checked here on 2026-10-21 with the issue's probes: a timer stops
  when the next app loads, even one from an app that failed to load; the top layer comes back
  empty; an anim with no `exec_cb` fails its load ("anim has no exec_cb") where the old luavgl
  aborted the board. Bench runs each app in a fresh Lua state, so the browser never showed it.
- **Saved apps outgrew NVS.** Resident keeps the last app that loaded cleanly, for the next boot, as
  an NVS blob by default. NVS here is 20 KB and also holds Wi-Fi and the `store` module, so a 17.6 KB
  app failed to save (`persist_too_big`, nothing on screen) and a reboot brought back an older,
  smaller one. `AppStore.h` keeps the app as `/app.lua` on the 12 MB LittleFS partition instead
  (formatted on first boot, Wi-Fi untouched), logging `[store] app saved/loaded: N bytes`. A new app is
  written beside the old one and takes its place whole.
- **Battery:** GPIO5 (ADC1 channel 4) through a divider; stage 1 shows the pin's millivolts, and
  there's no driver for it.
- **Wi-Fi:** the factory firmware left a saved network (`WSTEST`); WiFiManager tried it for 20 s, then
  opened the `Resident S3-lcd2 <id>` portal.
- **Device ID:** `b4df8785` (from the MAC, 28:84:85:87:DF:B4).

## Speed: the flame from 3.4 to 29 fps

Mirroring `bench-apps/flame.lua` (then 34 LVGL ovals, gradients, shadows and a translucent glow) ran
at 3.4 fps here against 30 on Bench. Measured over serial with a frame counter in the app and the
firmware's `[perf]` line (pushes a second, rows a push, push time, loop time):

| Change | fps |
|---|---|
| Start: 34 ovals, shadows, 6-oval glow; every LVGL frame pushed the whole 150 KB canvas | 3.4 |
| App: integer colour blends, fewer ovals, colours sent only when they change, no shadows | 5.5 |
| Firmware: LVGL's draw buffer in internal RAM (80 rows, was 32 in PSRAM); each flush pushes only its rectangle | 6.7 |
| App: glow and room follow the steady light, not each flicker | 10.9 |
| Firmware: `-O2` instead of `-Os` | 12.5 |
| Firmware: LVGL circle cache 32, style cache on | 12.9 |
| App: the glow opaque, its see-through look worked out in advance | 18.9, but 16 ovals looked lumpy; 25 smooth ones: 12 |
| App: drawn row by row with lgfx (the C6 flame's renderer), driven by an `lvgl.Timer` | 20 |
| Firmware: lgfx/screen flips push only the rows drawn; app: redraws only rows near the flame | 23 |
| App: per row, repaints only where the flame was last frame and isn't now | **28** (~30 ms a frame) |

What it taught:
- **An LVGL `:set` costs 0.2-0.65 ms here** (four properties ~0.43 ms), mostly style refresh and
  invalidation, so 25 moving ovals are ~25 ms of Lua before anything is drawn.
- **LVGL repaints everything under whatever changed.** Three big translucent glow ovals under the
  flame cost ~20 ms a frame even when they didn't move; opaque ones with the blend precomputed cost
  ~1 ms. A full-screen gradient background costs little; translucency is the expensive part.
- **Two LVGL draw threads (`LV_USE_OS` FreeRTOS, `LV_DRAW_SW_DRAW_UNIT_CNT 2`) gained nothing**, so
  they're off.
- **For many moving shapes, lgfx rows beat LVGL objects**: no per-object cost, and with the canvas
  remembering what was drawn, a flip pushes only that.
- **A flip pushes the 16×16 tiles drawn on, not rows; lines go straight into the canvas** (since
  2026-10-26, from the Guition's firmware). Each run of drawn tiles along a band of 16 rows goes to
  the panel through its own address window, all in one SPI transaction, where the band of rows
  from the topmost drawn to the bottommost used to go out whole. Lines and pixels no longer go
  through Adafruit GFX's two virtual calls a pixel. Measured here: Koi Pond's flips from 14.1 ms
  (192 rows, 60% of the frame) to 5.4 ms (22%), its frame from 34-35 ms to the 33 ms tick; a 40 px
  diagonal from 24 us to 12, a 30 px circle from 60 to 30; a full-screen flip unchanged at 23.4
  ms. The `[perf]` line gives the share of the frame a push instead of rows.
- **Rectangles fill row by row** (since 2026-10-27, as on the C6). Adafruit GFX fills a rectangle
  a column at a time, each column through two virtual calls and its own tile marking, so wide,
  short ones cost most. Measured here: a 60×2 span from 43 us to 10 (2×60: 13 to 12), a 70×4 row
  54 to 14, a 60×40 block 133 to 57, a 70×16 rounded box 90 to 43, 200×200 2.96 ms to 1.86, the
  whole 240×320 7.4 ms to 4.5, as fast as `fillScreen` (writing the canvas in PSRAM is the limit).
- An app gets LVGL's 30 fps timer by binding LVGL first and lgfx last (the last bind owns the
  screen; Resident and Bench keep running LVGL timers).
- **A DMA push in the background (ESP-IDF esp_lcd) left the screen black** on this panel, though
  the transfers completed; it measured a full flip at ~15 ms against Adafruit's 25. Pushing only
  what changed mattered more: with the flame's ~160 rows a frame, the blocking Adafruit push keeps
  28 fps too. The esp_lcd attempt is not in the tree; its likely gap is the panel init (esp_lcd's
  ST7789 sequence, not Adafruit's), worth a test at 40 MHz before trying again.
- **LVGL refreshes every 15 ms, and fonts aren't compressed** (since 2026-10-23, `lv_conf.h`).
  `LV_DEF_REFR_PERIOD` was 33, which held LVGL to 30 frames a second however fast it drew. Resident
  runs LVGL's timers at most every 5 ms (`lv_timer_handler_run_in_period(5)`), so the period should
  be a multiple of 5: 16 only came due at 20 ms (50 fps), 15 gives up to ~66. `LV_USE_FONT_COMPRESSED` is off, so no glyph is decompressed as it's drawn; the
  one compressed built-in font, `MONTSERRAT_28_COMPRESSED`, is off with it (plain `MONTSERRAT_28`
  stays). Flash 2,564,069 → 2,537,625 bytes. Measured on the board, with two LVGL apps whose
  timer moves something every millisecond: a 48 px box crossing the screen went from 28.6 to 65.6
  fps (0.8 ms a push), and the whole screen changing colour each frame from 27.8 to 31.1 fps, where
  the 20 ms push of 320 rows is now the limit. `lvgl-check.lua` loads and runs as before.
- **`on_tick` every 33 ms, not 100** (since 2026-10-23): `SandboxConfig::tickIntervalMs = 33`, a
  field on Bench's Resident fork (`sjunnesson/resident`, branch `bench-v0.16.0`) until
  inanimate-tech/resident takes it. Measured on the C6-LCD-1.47 (a 65 ms flame went from 10 to 15
  fps); not yet on this board. Bench's profile for the display ticks at 33 too (`tickMs`).
- **Doubles are software on the S3** (its FPU is single precision), as on the C6: blend colours in
  integers, build tables once, precompute per-object constants.

## Speed and memory

What the Guition's firmware learned (its README says how each was found), applied here on
2026-11-06 where this board's profile agreed. The same apps before and after, in passes of LVGL's
timer a second for LVGL apps (capped at 66; the apps draw at most 33 frames a second) and frames a
second for the rest (the tick is 30). "Untuned" is Patterns as it was before it was rewritten for a
board.

| | 2026-11-05 | own heap | faster SPI | code in PSRAM | bigger instruction cache |
|---|---|---|---|---|---|
| Untuned Orbits | 16.4 | 29.7 | 28.7 | 37.0 | 42.2 |
| Untuned Rings | 26.7 | 27.8 | 30.1 | 33.3 | 34.3 |
| Untuned Bars | 28.9 | 30.1 | 31.6 | 41.4 | 48.3 |
| Untuned Spinner | 34.0 | 34.5 | 37.3 | 42.8 | 44.7 |
| Little devil, hopping | 14.8 | 15.0 | 15.8 | 21.9 | 23.8 |
| `driver-check` (most of the screen every tick) | 27.2 | 27.2 | 30.3 | 30.3 | 30.3 |

Each column adds to the one before. Patterns as it is now was at 54-62 and is at 59-64. A whole
frame's flip takes 20.1 ms (it was ~24), and one LVGL `set` 95 us where it cost 220 (a new table
each call: 151, was 335).

Internal RAM free: 221 KB at boot (223), 163 KB once Resident is up, ~105 KB with an LVGL app
running, lowest 64 (it was 107-134, lowest 104: LVGL's pool is 32 KB of it, the instruction cache
16, and LVGL out of IRAM gives 16 back). In the profile build, which has 35 KB less (its serial
buffer), with an LVGL app at 66 KB free, Wi-Fi was dropped three times and the relay's connection
came back each time, once only after a second try.

As shipped, over the relay: Patterns 60-65 on every screen (worst frame 19 ms), untuned Orbits /
Rings / Bars / Spinner 41.6 / 34.2 / 47.7 / 45.4, Little devil 56 at rest and 24 hopping,
`driver-check`, Rainbow, Water Sim, Koi Pond and the logo at the tick's 30.

- **Profile first** (`Profiler.h`, `../prof.py`, built with
  `PLATFORMIO_BUILD_FLAGS=-DBENCH_PROFILE`): untuned Orbits had the app's core waiting on the system
  heap's lock 36% of the time and half of it in LVGL's allocations; `driver-check` had 68% in the
  Arduino core's SPI loop; Little devil 30% there and most of the rest in LVGL code read from flash.
- **LVGL's memory in pools of its own** (`LvglAlloc.c`, as the Guition's): 32 KB chunks of internal
  RAM with no lock, taken once an app uses LVGL and only above a floor of 48 KB free.
  `../../core3.py` compiles luavgl's `free` as `lv_free`, or `lvgl.Font()` corrupts the heap.
- **Pixels go out with the next 64 bytes made ready while the last are sent** (`sendPixels` in
  `Lcd.cpp`). The S3's SPI peripheral sends 64 bytes at a time, and the Arduino core makes each 64
  ready only once the last has gone: reading the canvas out of PSRAM and swapping bytes while the
  bus sits idle. The same registers in the same order, only sooner. LVGL's flush is copied into the
  canvas in the same wait. What's left of the gap, 2 us in 8.4, is the chip taking 20-odd register
  writes; only DMA would remove it, and the `esp_lcd` attempt at that showed a black screen (see
  "What bring-up taught").
- **A rebuilt core: code in PSRAM, a 32 KB instruction cache** (`custom_sdkconfig` in
  `platformio.ini`, ~4 minutes the first build, 2.75 MB of PSRAM and 16 KB of internal RAM). A 64 KB
  data cache, which the Guition needs for its panel's scan, gained nothing here and cost LVGL its
  pool: untuned Orbits fell from 42 to 28.
- **LVGL's hot code is no longer in IRAM**: with code in PSRAM it's worth 1-2% and cost 16 KB.
- **Checked by hash and by arithmetic, not by eye.** `Profiler.h`'s `h` prints a hash of the canvas
  after each flip: 16 drawing scenes and 9 LVGL scenes hash as they did. A self-test at boot of the
  profile build compares the words `sendPixels` hands the peripheral with the Arduino core's own
  arithmetic, for every length: none differ. Neither sees the glass.
- **From 2026-11-05, still here:** only the colour formats in use, TLS in PSRAM (`TlsInPsram.h`),
  a 16 KB loop stack (`[perf]` reports what's left), `BootGuard.h`, `LUAI_MAXCCALLS` 25 and
  `LV_INV_BUF_SIZE` 64.
- **After changing `lv_conf.h`, delete LVGL's objects** (`rm -rf .pio/build/s3-lcd2/lib*/lvgl`):
  PlatformIO doesn't see that it changed, and flashes the old LVGL.

## Home Assistant (optional)

With `device/src/HomeAssistantConfig.h` (gitignored; copy `HomeAssistantConfig.example.h`), every
`events.send` also goes as an HTTP POST to a Home Assistant webhook on the LAN, so an app can
switch lights with nothing in the cloud listening: the relay takes the board's events but passes
them to no one. The body is the event as the relay gets it (`{"channel":"app","type":"lamp",
"data":{"on":false,...},"from":"b4df8785",...}`), read in an automation as `trigger.json`. Use the
Pi's IP address (the board doesn't resolve `.local`), and keep the webhook ID out of git: it is the
only thing guarding the hook. The POST runs on its own task, so a slow or absent Home Assistant
never stalls the app. Without the file the firmware is unchanged.

An automation for La Linea (`bench-apps/la-linea.lua`, which sends `lamp` `{on, level}`):

```yaml
alias: La Linea switches the room
triggers:
  - trigger: webhook
    webhook_id: <the ID in HomeAssistantConfig.h>
    allowed_methods: [POST]
    local_only: true
conditions:
  - condition: template
    value_template: "{{ trigger.json.type == 'lamp' }}"
actions:
  - action: "light.turn_{{ 'on' if trigger.json.data.on else 'off' }}"
    target:
      area_id: <the room's area ID>
mode: queued
```

## Check apps (device/device-apps/)

- `driver-check.lua`: accel, gyro, temperature, touch and its events, BOOT taps and holds, the
  screen verbs, and a ball that rolls downhill; logs the accelerometer once a second.
- `lvgl-check.lua`: an LVGL arc following the x tilt, a sliding box, a label counting BOOT taps.
- `imu-check.lua`: a guided check (flat, right edge down, bottom edge down, a quarter turn left)
  that logs the accelerometer and the gyro's total turn for each step.
