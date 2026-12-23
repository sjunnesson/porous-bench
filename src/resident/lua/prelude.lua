-- Bench's Resident sandbox. Runs once in a fresh Lua 5.4 state, with the full standard library,
-- BEFORE the app: it captures what it needs into locals, installs the Resident modules, then strips
-- the globals the device's sandbox doesn't have. The JS side (src/resident/host.ts) hands in `H`,
-- its bridge, and gets back the dispatch API.
--
-- Fidelity notes: argument checks mimic lauxlib (luaL_checkinteger etc.), including the method-call
-- argument numbering, so an app that would raise on the device raises here with the same message.

local H = __ss_host
local DT_SRC = __ss_datetime_src
local LV_SRC = __ss_lvgl_src
__ss_host, __ss_datetime_src, __ss_lvgl_src = nil, nil, nil

local sethook, getinfo = debug.sethook, debug.getinfo
local load, xpcall, error, type, tostring, tonumber, select, pairs, next =
      load, xpcall, error, type, tostring, tonumber, select, pairs, next
local mtype, tointeger, huge = math.type, math.tointeger, math.huge
local fmt, concat, unpack = string.format, table.concat, table.unpack
local setmetatable, rawget, rawlen = setmetatable, rawget, rawlen

-- ── lauxlib-style argument checks (error level 3 = the app's call site) ─────

local function tname(v, i, n)
  if v == nil and i > n then return "no value" end
  return type(v)
end

-- level 4 = argerr <- ck_* <- module function <- the app; pass 3 when called straight from a module function.
local function argerr(i, fname, msg, level)
  error(fmt("bad argument #%d to '%s' (%s)", i, fname, msg), level or 4)
end

-- As luaL_checkinteger: a string that reads as a number ("10") is that number.
local function ck_int(v, i, fname, n)
  local t = mtype(v)
  if t == "integer" then return v end
  local given = v
  if t == nil and type(v) == "string" then v = tonumber(v); t = mtype(v) end
  if t == "integer" then return v end
  if t == "float" then
    local k = tointeger(v)
    if k then return k end
    argerr(i, fname, "number has no integer representation")
  end
  argerr(i, fname, "number expected, got " .. tname(given, i, n))
end

local function ck_num(v, i, fname, n)
  if mtype(v) then return v end
  local x = type(v) == "string" and tonumber(v)
  if x then return x end
  argerr(i, fname, "number expected, got " .. tname(v, i, n))
end

local function ck_str(v, i, fname, n)
  local t = type(v)
  if t == "string" then return v end
  if t == "number" then return tostring(v) end
  argerr(i, fname, "string expected, got " .. tname(v, i, n))
end

-- spec letters: i = integer, n = number, s = string, I = optional integer, S = optional string,
-- t = (int) cast of a number (the m5stick driver's `(int)luaL_checknumber`).
-- `method` = colon-called, so argument numbers shift down by one as lauxlib does.
local function wrap(fname, spec, fn, method)
  local kinds = {}
  for k = 1, #spec do kinds[k] = spec:sub(k, k) end
  local nargs = #kinds
  return function(...)
    local a = { ... }
    local n = select("#", ...)
    local off = method and 1 or 0
    for k = 1, nargs do
      local idx = k + off
      local c, v = kinds[k], a[idx]
      if c == "i" then a[idx] = ck_int(v, k, fname, n - off)
      elseif c == "n" then a[idx] = ck_num(v, k, fname, n - off)
      elseif c == "s" then a[idx] = ck_str(v, k, fname, n - off)
      elseif c == "I" then if v ~= nil then a[idx] = ck_int(v, k, fname, n - off) end
      elseif c == "N" then if v ~= nil then a[idx] = ck_num(v, k, fname, n - off) end
      elseif c == "S" then if v ~= nil then a[idx] = ck_str(v, k, fname, n - off) end
      elseif c == "t" then
        local x = ck_num(v, k, fname, n - off)
        a[idx] = x >= 0 and math.floor(x) or -math.floor(-x)
      end
    end
    return fn(unpack(a, 1 + off, nargs + off))
  end
end

-- ── modules ────────────────────────────────────────────────────────────────

local function fn(name) return H[name] end

-- log
local function tostr(...)
  local n = select("#", ...)
  local parts = {}
  for i = 1, n do parts[i] = tostring((select(i, ...))) end
  return concat(parts, "\t")
end
log = {
  info = function(...) H.log("info", tostr(...)) end,
  warn = function(...) H.log("warn", tostr(...)) end,
  error = function(...) H.log("error", tostr(...)) end,
}
print = log.info

-- lgfx (LovyanGFX bindings, ResidentLgfxModule.h)
lgfx = {
  TL_DATUM = 0, TC_DATUM = 1, TR_DATUM = 2,
  ML_DATUM = 4, MC_DATUM = 5, MR_DATUM = 6,
  BL_DATUM = 8, BC_DATUM = 9, BR_DATUM = 10,
  L_BASELINE = 16, C_BASELINE = 17, R_BASELINE = 18,
}
local LGFX = {
  fillScreen = "i", drawPixel = "iii", drawLine = "iiiii",
  drawRect = "iiiii", fillRect = "iiiii",
  drawRoundRect = "iiiiii", fillRoundRect = "iiiiii",
  drawCircle = "iiii", fillCircle = "iiii",
  drawTriangle = "iiiiiii", fillTriangle = "iiiiiii",
  setTextColor = "iI", setTextSize = "n", setTextDatum = "i", setCursor = "ii",
  print = "s", drawString = "sii", width = "", height = "", flip = "",
}
-- g:pushImage(x, y, w, h, data[, palette[, transparent]]): without a palette, data is w * h * 2
-- bytes of RGB565, big-endian, row by row. With one (a string of 1 to 256 colours, RGB565
-- big-endian), data is w * h bytes, each an index into it; an index equal to transparent or past
-- the palette's end isn't drawn. The host reads Lua strings as UTF-8, which raw bytes aren't, so
-- each byte goes across as the code point 256 + byte (two UTF-8 bytes, never NUL); of an indexed
-- block only the part inside the clip and the display goes across (a scene's backdrop pushed for
-- every 16 px cell would be 230 KB a time). This runs as the board's C would: not counted. The
-- swap is string.gsub's, byte by byte from a table, in C: done in a Lua loop it took most of a
-- tick (19 ms of a 720 px Platter's 28, for its label's 192 pushImage calls a frame).
local sbyte, ssub, gsub = string.byte, string.sub, string.gsub
local ACROSS = {}
for b = 0, 255 do ACROSS[string.char(b)] = utf8.char(256 + b) end
local function across(data)
  return (gsub(data, ".", ACROSS))
end
-- Errors at level 3: this function <- g.pushImage's own (called, not tail-called) <- the app.
local function pushIndexed(x, y, w, h, data, palette, transparent, clip)
  if #palette == 0 or #palette > 512 or #palette % 2 ~= 0 then
    error("bad argument #6 to 'pushImage' (expected 1 to 256 colours of RGB565, big-endian)", 3)
  end
  if w <= 0 or h <= 0 then return end
  if w > 4096 or h > 4096 or #data ~= w * h then
    error("bad argument #5 to 'pushImage' (expected w * h bytes of palette indices)", 3)
  end
  local cx0, cy0, cx1, cy1 = 0, 0, H.lg_width(), H.lg_height()
  if clip then
    cx0, cy0 = math.max(cx0, clip[1]), math.max(cy0, clip[2])
    cx1, cy1 = math.min(cx1, clip[3]), math.min(cy1, clip[4])
  end
  local c0, r0 = math.max(0, cx0 - x), math.max(0, cy0 - y)
  local c1, r1 = math.min(w, cx1 - x), math.min(h, cy1 - y)
  if c1 <= c0 or r1 <= r0 then return end
  local rows = {}
  for r = r0, r1 - 1 do rows[#rows + 1] = ssub(data, r * w + c0 + 1, r * w + c1) end
  local seen, vw, n = concat(rows), c1 - c0, #palette // 2
  if H.lg_pushIndexed then
    H.lg_pushIndexed(x + c0, y + r0, vw, r1 - r0, across(seen), across(palette), transparent or -1)
    return
  end
  -- A host without it (the iPhone app): each run of drawn pixels as RGB565.
  for r = 0, r1 - r0 - 1 do
    local c = 0
    while c < vw do
      local i = sbyte(seen, r * vw + c + 1)
      if i == transparent or i >= n then
        c = c + 1
      else
        local start, px = c, {}
        repeat
          px[#px + 1] = ssub(palette, 2 * i + 1, 2 * i + 2)
          c = c + 1
          i = c < vw and sbyte(seen, r * vw + c + 1)
        until not i or i == transparent or i >= n
        H.lg_pushImage(x + c0 + start, y + r0 + r, c - start, 1, across(concat(px)))
      end
    end
  end
end
local function pushImage(x, y, w, h, data)
  if w <= 0 or h <= 0 then return end
  if w > 4096 or h > 4096 or #data ~= w * h * 2 then
    error("bad argument #5 to 'pushImage' (expected w * h * 2 bytes of RGB565, big-endian)", 3)
  end
  H.lg_pushImage(x, y, w, h, across(data))
end

-- g:pushDisc(cx, cy, r0, r1, w, h, data, angle[, zoom[, palette]]): the ring from r0 to r1 pixels out
-- of a picture turned about its middle (ResidentLgfxModule.h has the sum, and the host does the same
-- one). The picture goes across once, not every call: the last few are kept by the host under a
-- number, and found again here by being the same string, or the same table with the same rows.
local discs, discSeq = {}, 0 -- each { key, rows, id, w, h, row }: newest first
local function discId(data, w, h, row)
  local isTable = type(data) == "table"
  for i = 1, #discs do
    local d = discs[i]
    if d.key == data and d.w == w and d.h == h and d.row == row then
      local same = true
      if isTable then
        for r = 1, h do if d.rows[r] ~= data[r] then same = false break end end
      end
      if same then
        if i > 1 then table.insert(discs, 1, table.remove(discs, i)) end
        return d.id
      end
    end
  end
  local rows = isTable and {} or nil
  if isTable then
    for r = 1, h do
      local s = data[r]
      if type(s) ~= "string" or #s ~= row then
        error("bad argument #7 to 'pushDisc' (expected h rows, each a string of w pixels)", 4)
      end
      rows[r] = s
    end
  elseif type(data) ~= "string" then
    error("bad argument #7 to 'pushDisc' (string expected, got " .. type(data) .. ")", 4)
  elseif #data ~= row * h then
    error("bad argument #7 to 'pushDisc' (expected w * h pixels)", 4)
  end
  discSeq = discSeq + 1
  H.lg_discData(discSeq, across(isTable and concat(rows) or data))
  table.insert(discs, 1, { key = data, rows = rows, id = discSeq, w = w, h = h, row = row })
  if #discs > 4 then H.lg_discDrop(table.remove(discs).id) end
  return discSeq
end
local function pushDisc(cx, cy, r0, r1, w, h, data, angle, zoom, palette)
  zoom = zoom or 1
  if palette and (#palette == 0 or #palette > 512 or #palette % 2 ~= 0) then
    error("bad argument #10 to 'pushDisc' (expected 1 to 256 colours of RGB565, big-endian)", 3)
  end
  if w < 1 or h < 1 or w > 512 or h > 512 then
    error("bad argument #5 to 'pushDisc' (expected a picture of 1 to 512 pixels each way)", 3)
  end
  if not (zoom >= 1 / 16 and zoom <= 16) then
    error("bad argument #9 to 'pushDisc' (expected a zoom from 1/16 to 16)", 3)
  end
  local id = discId(data, w, h, w * (palette and 1 or 2))
  if r1 < 0 or r0 > r1 then return end
  local turn = angle * math.pi / 180
  local c16 = math.floor(math.cos(turn) * 65536 / zoom + 0.5)
  local s16 = math.floor(math.sin(turn) * 65536 / zoom + 0.5)
  if math.ceil(r1 * math.sqrt(c16 * c16 + s16 * s16)) >= math.min(w, h) * 32768 then
    error("bad argument #4 to 'pushDisc' (the ring reaches past the picture)", 3)
  end
  H.lg_pushDisc(cx, cy, math.max(r0, 0), r1, id, w, h, palette and across(palette) or "", c16, s16)
end

-- The display's clip, { x0, y0, x1, y1 } while set: one for every handle bound to it, as the board
-- keeps one. The prelude sends an indexed block only where it's inside it.
local clip
function lgfx.bind(name)
  name = ck_str(name, 1, "bind", select("#", name))
  if not H.lgfx_bind(name) then error(fmt("lgfx.bind: no display named '%s'", name), 2) end
  local g = {}
  for m, spec in pairs(LGFX) do g[m] = wrap(m, spec, fn("lg_" .. m), true) end
  -- Called, not returned: a tail call would drop this frame and move every error's level by one.
  g.pushImage = wrap("pushImage", "iiiisSI", function(x, y, w, h, data, palette, transparent)
    if palette == nil then pushImage(x, y, w, h, data)
    else pushIndexed(x, y, w, h, data, palette, transparent, clip) end
  end, true)
  -- A turned picture, where the host has it (the iPhone app hasn't yet: apps see no pushDisc there).
  if H.lg_pushDisc then
    g.pushDisc = wrap("pushDisc", "iiiiiianNS", function(...) pushDisc(...) end, true)
  end
  -- The clip, where the host has one (the iPhone app hasn't yet: apps see no setClipRect there).
  if H.lg_setClipRect then
    g.setClipRect = wrap("setClipRect", "iiii", function(x, y, w, h)
      clip = table.pack(x, y, x + w, y + h)
      H.lg_setClipRect(x, y, w, h)
    end, true)
    g.clearClipRect = wrap("clearClipRect", "", function()
      clip = nil
      H.lg_clearClipRect()
    end, true)
  end
  return g
end

-- lvgl (Resident's optional module): `lvgl` is Resident's table (just `bind`) whose missing keys
-- fall through to luavgl's module once the first bind has loaded it, so lvgl.Font / lvgl.Anim /
-- lvgl.ALIGN are nil before then, as on the device. Binding claims the panel from lgfx.
local LVM = nil
local LVP = setmetatable({
  log = function(level, text) H.log(level, text) end,
}, { __index = function(_, k) return H["lv_" .. k] end })
lvgl = setmetatable({
  bind = function(name)
    name = ck_str(name, 1, "bind", select("#", name))
    if not H.lv_claim(name) then error(fmt("lvgl.bind: no display named '%s'", name), 2) end
    if not LVM then
      LVM = {}
      assert(load(LV_SRC, "=lvgl", "t"))(LVP, LVM)
    end
    return LVM._bind(name)
  end,
}, { __index = function(_, k) if LVM then return LVM[k] end return nil end })

-- screen (the M5StickC Plus2 board's DisplayDriver: legacy verbs, 0..255 channels)
local sc_clear = wrap("clear", "III", fn("sc_clear"))
local sc_text = wrap("text", "ttsIIII", fn("sc_text"))
local sc_qr = wrap("qr", "ttsIIII", fn("sc_qr"))
local function d(v, dflt) if v == nil then return dflt end return v end
screen = {
  clear = function(r, g, b) return sc_clear(d(r, 0), d(g, 0), d(b, 0)) end,
  text = function(x, y, s, size, r, g, b) return sc_text(x, y, s, d(size, 2), d(r, 255), d(g, 255), d(b, 255)) end,
  fill_rect = wrap("fill_rect", "ttttttt", fn("sc_fill_rect")),
  rect = wrap("rect", "ttttttt", fn("sc_rect")),
  line = wrap("line", "ttttttt", fn("sc_line")),
  triangle = wrap("triangle", "ttttttttt", fn("sc_triangle")),
  fill_triangle = wrap("fill_triangle", "ttttttttt", fn("sc_fill_triangle")),
  pixel = wrap("pixel", "ttttt", fn("sc_pixel")),
  qr = function(x, y, s, scale, r, g, b) return sc_qr(x, y, s, d(scale, 4), d(r, 0), d(g, 0), d(b, 0)) end,
  flip = function() H.flip("screen") end,
  set_brightness = wrap("set_brightness", "t", fn("sc_set_brightness")),
  width = function() return H.sc_width() end,
  height = function() return H.sc_height() end,
}

-- imu, buzzer, button (the M5StickC Plus2 board's drivers)
imu = {
  accel = function() local v = H.imu_accel() return v[1], v[2], v[3] end,
  gyro = function() local v = H.imu_gyro() return v[1], v[2], v[3] end,
  temp = function() return 0 end,
}
buzzer = {
  beep = wrap("beep", "ii", fn("bz_beep")),
  tone = wrap("tone", "i", fn("bz_tone")),
  stop = function() H.bz_stop() end,
}
button = {
  press_count = function() return H.btn_press_count() end,
}

-- dial, trigger, ld2410: Bench's drivers for the hardware on the desk. Declaring one puts the
-- part on the desk; which hardware drives a dial or trigger is the user's choice (Controls).
-- An optional options table, checked from the module function itself (so errors point at the app).
local function opts_arg(v, i, fname)
  if v == nil then return {} end
  if type(v) ~= "table" then argerr(i, fname, "table expected, got " .. type(v), 4) end
  return v
end

local DIAL = {}
DIAL.__index = DIAL
function DIAL:value() return H.dial_value(self.name) end
function DIAL:delta() return H.dial_delta(self.name) end
function DIAL:fraction() return H.dial_fraction(self.name) end
dial = {
  new = function(name, opts)
    name = ck_str(name, 1, "new", select("#", name, opts))
    local err = H.dial_new(name, opts_arg(opts, 2, "new"))
    if err then error(err, 2) end
    return setmetatable({ name = name }, DIAL)
  end,
}

local TRIGGER = {}
TRIGGER.__index = TRIGGER
function TRIGGER:is_pressed() return H.trig_is_pressed(self.name) end
function TRIGGER:was_pressed() return H.trig_was_pressed(self.name) end
function TRIGGER:was_released() return H.trig_was_released(self.name) end
function TRIGGER:pressed_for(ms) return H.trig_pressed_for(self.name, ck_num(ms, 1, "pressed_for", select("#", ms))) end
-- What the latest press carried: a remote's or keypad's key, an RFID card's UID (nil for a plain press).
function TRIGGER:code() return H.trig_code(self.name) end
trigger = {
  new = function(name, opts)
    name = ck_str(name, 1, "new", select("#", name, opts))
    local err = H.trig_new(name, opts_arg(opts, 2, "new"))
    if err then error(err, 2) end
    return setmetatable({ name = name }, TRIGGER)
  end,
}

ld2410 = {
  begin = function(opts)
    local err = H.ld_begin(opts_arg(opts, 1, "begin"))
    if err then error(err, 2) end
  end,
  read = function()
    local r = H.ld_read()
    if not r then error("ld2410.read: call ld2410.begin() first", 2) end
    return r
  end,
}

-- leds: a Bench driver for an addressable LED chain (WS2812 strip, ring or matrix) as the output.
-- LEDs are numbered from 0 in chain order; on a matrix xy(x, y) finds one, since the chain runs
-- through the grid as the panel is wired (serpentine on flexible panels). Colours are 0xRRGGBB. Nothing
-- lights until show(). on_frame(fn[, fps]) runs fn(ctx, dt_ms) on the driver's own frame timer
-- (default 50 fps), so effects can move smoothly between 10 Hz ticks.
local function chain(fname)
  local s = H.led_size()
  if s == nil then error("leds." .. fname .. ": this board has no LED chain (choose a strip, ring or matrix output)", 3) end
  return s
end
local led_set = wrap("set", "ii", fn("led_set"))
local led_get = wrap("get", "i", fn("led_get"))
local frameFn, framePeriod, frameLast = nil, 20, nil
leds = {
  count = function() local s = chain("count") return s[1] * s[2] end,
  width = function() return chain("width")[1] end,
  height = function() return chain("height")[2] end,
  xy = function(x, y)
    chain("xy")
    return H.led_xy(ck_int(x, 1, "xy", 2), ck_int(y, 2, "xy", 2))
  end,
  set = function(i, c) chain("set") return led_set(i, c) end,
  set_rgb = function(i, r, g, b)
    chain("set_rgb")
    -- Checked here, not in a helper, so a bad one is reported at the app's line.
    r, g, b = ck_int(r, 2, "set_rgb", 4), ck_int(g, 3, "set_rgb", 4), ck_int(b, 4, "set_rgb", 4)
    local function byte(v) return math.max(0, math.min(255, v)) end
    return led_set(i, (byte(r) << 16) | (byte(g) << 8) | byte(b))
  end,
  get = function(i) chain("get") return led_get(i) end,
  fill = function(c, from, count)
    local s = chain("fill")
    H.led_fill(ck_int(c, 1, "fill", 3), from and ck_int(from, 2, "fill", 3) or 0, count and ck_int(count, 3, "fill", 3) or s[1] * s[2])
  end,
  clear = function() local s = chain("clear") H.led_fill(0, 0, s[1] * s[2]) end,
  brightness = function(v) chain("brightness") H.led_brightness(ck_num(v, 1, "brightness", 1)) end,
  show = function() chain("show") H.led_show() end,
  -- 0xRRGGBB from hue in degrees and saturation / value 0..1.
  hsv = function(h, sat, v)
    h = ck_num(h, 1, "hsv", 3) % 360
    sat = math.max(0, math.min(1, ck_num(sat or 1, 2, "hsv", 3)))
    v = math.max(0, math.min(1, ck_num(v or 1, 3, "hsv", 3)))
    local c = v * sat
    local x = c * (1 - math.abs((h / 60) % 2 - 1))
    local r, g, b
    if h < 60 then r, g, b = c, x, 0 elseif h < 120 then r, g, b = x, c, 0 elseif h < 180 then r, g, b = 0, c, x
    elseif h < 240 then r, g, b = 0, x, c elseif h < 300 then r, g, b = x, 0, c else r, g, b = c, 0, x end
    local m = v - c
    local function byte(u) return math.floor((u + m) * 255 + 0.5) end
    return (byte(r) << 16) | (byte(g) << 8) | byte(b)
  end,
  on_frame = function(f, fps)
    if f ~= nil and type(f) ~= "function" then argerr(1, "on_frame", "function expected, got " .. type(f), 3) end
    frameFn = f
    framePeriod = 1000 / math.max(1, math.min(60, ck_num(fps or 50, 2, "on_frame", 2)))
    frameLast = nil
  end,
}

-- light, pir, climate, touch …: Bench drivers for the sensors on the desk (src/resident/drivers.ts).
-- The first use puts the part on the bench if it isn't there. Their driver events (PIR's `motion`,
-- the remote's `ir` …) come from the part on the bench whether or not the app reads it, as a real
-- board's drivers' do.
local function sensor(kind)
  return function()
    local r = H.sensor_read(kind)
    if r == nil then error(kind .. ": this board has no " .. kind .. " driver", 3) end
    return r
  end
end
-- A sensor module's other functions: fname(arg) through the driver.
local function sensor_call(kind, fname)
  return function(arg)
    -- The part on the bench, as a read would put it there.
    if H.sensor_read(kind) == nil then error(kind .. ": this board has no " .. kind .. " driver", 2) end
    return H.sensor_call(kind, fname, arg)
  end
end
light = { read = sensor("light") }
function light.level() return light.read().level end
pir = { read = sensor("pir") }
function pir.motion() return pir.read().motion end
thermal = { read = sensor("thermal") }
function thermal.pixels() return thermal.read().pixels end
tof = { read = sensor("tof") }
function tof.mm() return tof.read().mm end
pulse = { read = sensor("pulse"), samples = sensor_call("pulse", "samples") }
function pulse.bpm() return pulse.read().bpm end
co2 = { read = sensor("co2") }
function co2.ppm() return co2.read().co2 end
climate = { read = sensor("climate") }
function climate.temperature() return climate.read().temperature end
function climate.humidity() return climate.read().humidity end
touch = { read = sensor("touch") }
function touch.touched() return touch.read().touched end
keypad = { read = sensor("keypad") }
function keypad.pressed(key)
  for _, k in ipairs(keypad.read().keys) do if k == key then return true end end
  return false
end
rfid = { read = sensor("rfid") }
function rfid.uid() return rfid.read().uid end
ir = { read = sensor("ir") }
function ir.key() return ir.read().key end
mic = { read = sensor("mic") }
function mic.level() return mic.read().level end
function mic.db() return mic.read().db end
switch = { read = sensor("switch") }
function switch.on() return switch.read().on end
joystick = { read = sensor("joystick") }
function joystick.x() return joystick.read().x end
function joystick.y() return joystick.read().y end
function joystick.pressed() return joystick.read().pressed end

-- haptic: a knob turned by a motor that makes the detents and ends the app asks for (the SmartKnob's;
-- drivers.ts), only on a board that has one. config(opts) takes a whole config, as the SmartKnob
-- does: whatever it leaves out goes back to its default. Turning it raises `haptic` { position,
-- delta }; pressing it is button A (tap and hold events).
local function haptic_call(fname)
  return function(arg)
    if H.sensor_read("haptic") == nil then error("haptic: this board has no haptic knob", 2) end
    local err = H.sensor_call("haptic", fname, arg)
    if err then error(err, 2) end
  end
end
haptic = { read = sensor("haptic"), config = haptic_call("config"), click = haptic_call("click") }
function haptic.position() return haptic.read().position end

-- touchscreen: Bench driver for a touch panel over the display. Defined only on a display that has
-- one, so apps can check `if touchscreen then`. Gestures arrive as driver events: touch_down,
-- touch_move, touch_up and touch_tap, each with { x, y } in the coordinates apps draw in.
if H.touch_read() ~= nil then
  touchscreen = { read = function() return H.touch_read() end }
  function touchscreen.pressed() return H.touch_read().pressed end
end

-- screens
local SCREEN_KEYS = { name = 1, w = 1, h = 1, shape = 1, depth = 1, scheme = 1, dpi = 1, group = 1 }
screens = {
  list = function() return H.screens_list() end,
  get = function(name)
    name = ck_str(name, 1, "get", select("#", name))
    local info = H.screens_get(name)
    return info
  end,
  set = function(name, settings)
    name = ck_str(name, 1, "set", 2)
    if type(settings) ~= "table" then argerr(2, "set", "table expected, got " .. type(settings), 3) end
    local err = H.screens_set(name, settings)
    if err then error(err, 2) end
  end,
  refresh = function(name)
    name = ck_str(name, 1, "refresh", select("#", name))
    return H.screens_refresh(name)
  end,
}

-- events: Resident's serialisation rules (depth 3 counting `data`, arrays when #t > 0, the top
-- level always an object, floats as %g)
local ESC = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
local function esc(s)
  return (s:gsub('[%c"\\]', function(c) return ESC[c] or fmt("\\u%04x", c:byte()) end))
end
local function enc(v, level)
  local t = type(v)
  if t == "string" then return '"' .. esc(v) .. '"' end
  if t == "boolean" then return v and "true" or "false" end
  if t == "number" then
    if mtype(v) == "integer" then return tostring(v) end
    if v ~= v or v == huge or v == -huge then return "null" end
    return fmt("%g", v)
  end
  if t ~= "table" or level > 3 then return nil end
  local parts, n = {}, rawlen(v)
  if n > 0 and level > 1 then
    for i = 1, n do parts[i] = enc(v[i], level + 1) or "null" end
    return "[" .. concat(parts, ",") .. "]"
  end
  for k, val in next, v do
    if type(k) == "string" then
      local e = enc(val, level + 1)
      if e then parts[#parts + 1] = '"' .. esc(k) .. '":' .. e end
    end
  end
  return "{" .. concat(parts, ",") .. "}"
end
events = {
  send = function(name, data, opts)
    name = ck_str(name, 1, "send", select("#", name, data, opts))
    -- Anything but a table sends no data, as on the board.
    local json = type(data) == "table" and enc(data, 1) or "{}"
    return H.events_send(name, json, type(opts) == "table" and opts.keep == true)
  end,
}

-- store
local function scalar(v) local t = type(v) return t == "string" or t == "number" or t == "boolean" end
store = {
  get = function(key) local v = H.store_get(ck_str(key, 1, "get", select("#", key))) return v end,
  set = function(key, value)
    key = ck_str(key, 1, "set", 2)
    if value ~= nil and not scalar(value) then return false end
    return H.store_set(key, value)
  end,
  keys = function() return H.store_keys() end,
  clear = function() H.store_clear() end,
  remaining = function() return H.store_remaining() end,
}

-- time: a wrapping int32 millisecond counter, plus the deprecated calendar half
local function i32(x) x = x % 4294967296 if x >= 2147483648 then x = x - 4294967296 end return x end
local warned = {}
local DEPRECATED = {
  time = "datetime.now():timestamp()",
  gmtime = "datetime.now(datetime.UTC) / datetime.fromtimestamp(secs, datetime.UTC)",
  localtime = "datetime.now() / datetime.fromtimestamp(secs)",
  mktime = "datetime(y, m, d, ...):timestamp()",
  strftime = "dt:strftime(fmt)",
  synced = "datetime.synced()",
}
local function deprecated(name)
  if warned[name] then return end
  warned[name] = true
  H.log("warn", fmt("[deprecated] time.%s(): use %s", name, DEPRECATED[name]))
end
-- The seconds a gmtime/localtime call gives, checked by the caller itself (`ck_num(s, …)`) so a bad
-- one is reported at the app's line.
local function opt_secs(v) return v == nil and H.dt_now() or math.floor(v) end
time = {
  ticks_ms = function() return i32(H.millis()) end,
  ticks_diff = function(a, b) return i32(ck_int(a, 1, "ticks_diff", 2) - ck_int(b, 2, "ticks_diff", 2)) end,
  time = function() deprecated("time") return H.dt_now() end,
  gmtime = function(s)
    deprecated("gmtime")
    if s ~= nil then s = ck_num(s, 1, "gmtime", 1) end
    return H.tm_struct(opt_secs(s), false)
  end,
  localtime = function(s)
    deprecated("localtime")
    if s ~= nil then s = ck_num(s, 1, "localtime", 1) end
    return H.tm_struct(opt_secs(s), true)
  end,
  mktime = function(t)
    deprecated("mktime")
    if type(t) ~= "table" then argerr(1, "mktime", "table expected, got " .. type(t), 3) end
    return H.tm_mktime(t)
  end,
  strftime = function(f, t)
    deprecated("strftime")
    f = ck_str(f, 1, "strftime", 2)
    return H.tm_strftime(f, t)
  end,
  synced = function() deprecated("synced") return true end,
}

-- datetime: Resident's own Lua module over JS primitives, loaded on first touch
local function raise_in_app(msg)
  local level = 2
  while true do
    local ar = getinfo(level, "Sl")
    if not ar then error(msg, 0) end
    -- The first frame of the app's own (or a chunk's), past datetime and the prelude.
    if ar.currentline > 0 and (ar.source == "=app" or ar.source == "=chunk") then
      error(ar.short_src .. ":" .. ar.currentline .. ": " .. msg, 0)
    end
    level = level + 1
  end
end
local EPOCH_RANGE = "datetime: outside 1901-12-13..2038-01-19, the reach of 32-bit epoch seconds"
local function epoch(v) if v == nil then raise_in_app(EPOCH_RANGE) end return v end
local P = {
  now = function() return epoch(H.dt_now32()) end,
  split = function(secs, isLocal) local r = H.dt_split(secs, isLocal and true or false) return r[1], r[2], r[3], r[4], r[5], r[6] end,
  epoch = function(...) return epoch(H.dt_epoch(...)) end,
  resolve = function(...)
    local r = H.dt_resolve(...)
    if not r then raise_in_app(EPOCH_RANGE) end
    return r[1], r[2], r[3]
  end,
  ord = function(y, m, d) return H.dt_ord(y, m, d) end,
  civil = function(n) local r = H.dt_civil(n) return r[1], r[2], r[3] end,
  strftime = function(...) return H.dt_strftime(...) end,
  mul = function(d, s, n)
    local r = H.dt_mul(d, s, n)
    if not r then raise_in_app("datetime.timedelta: out of range") end
    return r[1], r[2]
  end,
  synced = function() return true end,
  raise = raise_in_app,
}
local function load_datetime(M)
  setmetatable(M, nil)
  local chunk = assert(load(DT_SRC, "=datetime", "t"))
  chunk(P, M)
end
datetime = setmetatable({}, {
  __index = function(t, k) load_datetime(t) return rawget(t, k) end,
  __call = function(t, ...) load_datetime(t) return t(...) end,
})

-- ── the sandbox boundary ───────────────────────────────────────────────────

for _, k in ipairs({ "os", "io", "require", "load", "loadfile", "dofile", "debug", "package" }) do _G[k] = nil end

-- The drawing modules this board's firmware has for this output: the others aren't there, as on the
-- device, where an app reaching for one fails with "attempt to index a nil value (global 'lvgl')".
-- Bench's error says why (see handler below).
local MISSING = {}
do
  local has = H.libraries()
  if has then
    local keep = {}
    for _, k in ipairs(has) do keep[k] = true end
    local chain = keep.leds and "the output is an LED chain: draw with leds" .. (keep.lgfx and " or lgfx" or "")
    local why = {
      lvgl = "this board's firmware has no lvgl: draw with lgfx",
      lgfx = chain or "this board's firmware has no lgfx",
      screen = chain or "this board's firmware has no screen",
      leds = "the output is a display, not an LED chain: choose a strip, ring or matrix output",
    }
    for k, text in pairs(why) do
      if not keep[k] then _G[k], MISSING[k] = nil, text end
    end
  end
end

-- ── the execution deadline ─────────────────────────────────────────────────
--
-- A board gives each dispatch (loading the app, init, one tick, one event, one chunk) 1000 ms of
-- wall-clock time, or what its firmware set (Resident's SandboxConfig::executionDeadlineMs: 8000 on
-- Bench's Guition), which the host says in H.deadline_ms. Once that's passed, the next VM instruction
-- on its main thread raises "execution deadline exceeded (1000 ms)", once, and the app carries on. A
-- browser runs Lua 50 to 100 times faster than a board, so 1000 ms of the browser's time would let
-- through far more than a board does. Bench counts VM instructions instead: PER_MS is about 1 ms of
-- Lua on an ESP32-S3. Measured on
-- an M5StickS3 (Resident PR #37), 2,000,000 instructions took ~740 ms to ~1.05 s depending on the
-- mix, with a count hook armed that cost +87% or more. Unhooked, which is how a board runs until
-- its deadline passes, that's ~3.6 to 5 million a second. Other chips aren't measured; the
-- ESP32-C6, at 160 MHz, runs fewer, so a C6 board stops sooner than Bench does. The browser's clock
-- counts too, for time spent inside calls rather than instructions: 1000 ms here is at least
-- 1000 ms on any board.
--
-- Where a board's deadline can't reach, a runaway hangs the board. Bench can't hang the tab, so
-- a dispatch still running another 1000 ms' worth after its deadline passed halts the app instead,
-- and nothing of the app runs again. That covers three cases:
-- - an app that catches the deadline error (pcall) and keeps going;
-- - a coroutine that never yields back to the main thread, the only one the board's hook goes on;
-- - LVGL's callbacks, which a board runs outside any dispatch.
local PER_MS = 4000
local DEADLINE_MS = H.deadline_ms and H.deadline_ms() or 1000
local DEADLINE_INSTRUCTIONS = DEADLINE_MS * PER_MS
local HANG_MS = 1000 -- how much longer a dispatch the deadline can't stop goes on before it's halted
local DEADLINE = "execution deadline exceeded (" .. DEADLINE_MS .. " ms)"
local STEP = 1000 -- instructions between the hook's checks
local COUNTED = STEP - 40 -- of those, the app's: the hook's own run counts too (40 of them, measured)
local own = 0 -- the app's own instructions so far, not what stands in for C (api.work)
-- Code a board runs as Lua. Everything else here (this file, lvgl.lua) stands in for C, which a
-- board's hook can't interrupt.
local LUA_ON_BOARD = { ["=app"] = true, ["=chunk"] = true, ["=datetime"] = true }
local clock = H.clock

local timed, late, fired, pending, urgent = false, false, false, false, false
local used, started, hang_used, hang_ms = 0, 0, 0, 0
local halted, halt_msg = false, nil
local dispatcher -- the thread the host called in on (wasmoon makes its own)
-- A debug hook belongs to one thread: a coroutine doesn't get its creator's. So each coroutine the
-- app makes sets its own when it starts.
local threads = setmetatable({}, { __mode = "k" })
local co_create, co_wrap, co_running, co_status = coroutine.create, coroutine.wrap, coroutine.running, coroutine.status
local run, guard

-- From here on every instruction raises, so no pcall can hold the app.
local function halt(why)
  halted, halt_msg = true, "app halted: " .. why .. ", so there it would hang"
  sethook(dispatcher, guard, "", 1)
  for co in pairs(threads) do
    if co_status(co) ~= "dead" then sethook(co, guard, "", 1) end
  end
  error(halt_msg, 0)
end

-- The hook: every STEP instructions on each thread, or every instruction on the dispatcher once
-- the deadline has passed (urgent) and the error waits to land in the app's own code.
function guard()
  local at = getinfo(2, "Sf")
  if at.func == run then return end -- run's own bookkeeping, once the app returned
  if halted then error(halt_msg, 0) end
  local co = co_running()
  local each = urgent and co == dispatcher
  used = used + (each and 1 or COUNTED)
  if not each and LUA_ON_BOARD[at.source] then own = own + COUNTED end
  local ms = each and 0 or clock() - started
  if not late then
    if used < DEADLINE_INSTRUCTIONS and ms < DEADLINE_MS then return end
    -- The deadline has passed (the clock is read every STEP instructions, so a loop of slow calls
    -- can be well past it). If the error doesn't end the dispatch, it has HANG_MS more.
    late, hang_used, hang_ms = true, used + HANG_MS * PER_MS, ms + HANG_MS
  elseif used >= hang_used or ms >= hang_ms then
    halt(fired and "it caught the deadline error and kept running: a board's deadline fires once per dispatch"
      or not timed and "an LVGL callback ran on past the deadline: a board runs LVGL's callbacks outside the deadline"
      or pending and "a coroutine ran on past the deadline without yielding: a board's deadline stops only the main thread"
      or "it ran on past the deadline")
  end
  if fired or not timed then return end
  if co ~= dispatcher then
    -- The board's hook is on the main thread: it lands once this coroutine yields back.
    if not pending then
      pending, urgent = true, true
      sethook(dispatcher, guard, "", 1)
    end
    return
  end
  if not LUA_ON_BOARD[at.source] then
    -- Bench's own Lua, standing in for a C call: on a board the hook lands after it returns.
    if not urgent then
      urgent = true
      sethook(guard, "", 1)
    end
    return
  end
  fired, urgent = true, false
  sethook(guard, "", STEP)
  -- Where luaL_error puts it from inside a hook: the running function's caller, if that's Lua.
  local caller = getinfo(3, "Sl")
  local place = caller and LUA_ON_BOARD[caller.source] and caller.currentline > 0
    and caller.short_src .. ":" .. caller.currentline .. ": " or ""
  error(place .. DEADLINE, 0)
end

local function hooked(fname, ...)
  local f = ...
  if type(f) ~= "function" then argerr(1, fname, "function expected, got " .. tname(f, 1, select("#", ...))) end
  return function(...)
    threads[co_running()] = true
    sethook(guard, "", halted and 1 or STEP)
    return f(...)
  end
end
function coroutine.create(...) return co_create(hooked("create", ...)) end
function coroutine.wrap(...) return co_wrap(hooked("wrap", ...)) end

local function handler(e)
  e = tostring(e)
  local g = e:match("value %(%a+ '(%w+)'%)") -- global 'lvgl', or a local of that name
  if g and MISSING[g] then e = e .. " (" .. MISSING[g] .. ")" end
  return e
end
-- One dispatch. `deadline`: whether a board would time it (everything but LVGL's pump).
function run(deadline, f, ...)
  if halted then return true end
  timed, late, fired, pending, urgent = deadline, false, false, false, false
  used, started = 0, clock()
  dispatcher = co_running()
  for co in pairs(threads) do
    if co_status(co) == "dead" then threads[co] = nil end
  end
  sethook(guard, "", STEP)
  local ok, err = xpcall(f, handler, ...)
  sethook()
  if halted then return false, halt_msg end
  return ok, err
end

local generation
-- A ctx of its own for every call, as the board builds one: what an app writes on it isn't kept.
local function ctx_at(time_ms) return { time_ms = time_ms, generation_id = generation } end
local api = {}

-- The app's callbacks, as the board holds them: taken once its top-level code has run, and again
-- after a chunk for those it defines. Assigning on_tick later, or defining on_event in init, changes
-- nothing, as on the board.
local lifecycle = {}
local function capture()
  for _, name in ipairs({ "init", "on_tick", "on_event" }) do
    local f = rawget(_G, name)
    if type(f) == "function" then lifecycle[name] = f end
  end
end

-- Returns nil on success, else the error message. An error in the top-level code still leaves the
-- callbacks defined before it (api.loaded()), which the board runs.
function api.load(code, gen)
  local f, err = load(code, "=app", "t")
  if not f then return err end
  generation = gen
  local ok, e = run(true, f)
  capture()
  if not api.loaded() then
    return ok and "app rejected: define at least one of init, on_tick, on_event" or e
  end
  if not ok then return e end
  return nil
end
function api.loaded() return next(lifecycle) ~= nil end

function api.chunk(code)
  local f, err = load(code, "=chunk", "t")
  if not f then return err end
  local ok, e = run(true, f)
  if not ok then return e end
  capture()
  return nil
end

function api.has(name) return lifecycle[name] ~= nil end
function api.halted() return halted end
-- The app's own instructions so far, to the nearest STEP a dispatch (what a board would spend on them).
function api.work() return own end

-- leds.on_frame's timer, called on every pass of the host loop.
function api.frame(time_ms)
  if not frameFn then return nil end
  if frameLast and time_ms - frameLast < framePeriod then return nil end
  local dt = frameLast and (time_ms - frameLast) or framePeriod
  frameLast = time_ms
  local ok, err = run(true, frameFn, ctx_at(time_ms), dt)
  if ok then return nil end
  return err
end

-- LVGL's timer pump, called on every pass of the host loop (not on_tick's 10 Hz).
function api.lv_pump(time_ms, period)
  if not LVM then return nil end
  local ok, err = run(false, LVM._pump, time_ms, period)
  if ok then return nil end
  return err
end

function api.call(name, time_ms, arg)
  local f = lifecycle[name]
  if not f then return nil end
  local ctx = ctx_at(time_ms)
  if name == "on_event" then
    local e = { name = arg.name, from = arg.from or "", ts_ms = arg.ts_ms, channel = arg.channel,
                src = arg.src, seq = arg.seq, data = arg.data or {} }
    if arg.channel == "driver" then
      -- deprecated shadow: driver events mirror top-level scalars onto the event
      for k, v in pairs(e.data) do if e[k] == nil and type(v) ~= "table" then e[k] = v end end
    end
    arg = e
  end
  local ok, err = run(true, f, ctx, arg)
  if ok then return nil end
  return err
end

return api
