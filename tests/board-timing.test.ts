// How often a board's firmware ticks an app and runs LVGL, and how long it lets a dispatch run, are
// numbers in its source. Bench's display profiles repeat them, and the firmware prompt names the
// Resident they were built on: these tests compare them with firmware/, then check that apps get them.

import { LuaFactory } from 'wasmoon';
import { describe, expect, it } from 'vitest';
import { firmwarePrompt } from '../src/resident/firmware';
import { ResidentHost, type ResidentBoard } from '../src/resident/host';
import { AppStore } from '../src/resident/store';
import { Zone } from '../src/resident/zone';
import { boardsFor, GENERIC_BOARDS, findBoard } from '../src/sim/boards';
import { boardFps, workMs } from '../src/sim/boardspeed';
import { SimClock } from '../src/sim/clock';
import { findDevice } from '../src/sim/devices';
import { Display } from '../src/sim/display';

const mains = import.meta.glob<string>('../firmware/*/device*/src/main.cpp', { query: '?raw', import: 'default', eager: true });
const lvConfs = import.meta.glob<string>('../firmware/*/device*/lv_conf.h', { query: '?raw', import: 'default', eager: true });
const copies = import.meta.glob<string>('../firmware/*/device/lib/drivers/src/{BootGuard,KeepConnecting,TlsInPsram}.h', { query: '?raw', import: 'default', eager: true });
const inis = import.meta.glob<string>('../firmware/*/device*/platformio.ini', { query: '?raw', import: 'default', eager: true });

/** Each display Bench ships firmware for, and its project. */
const FIRMWARE: Record<string, string> = {
  'waveshare-esp32-c6-lcd-1.47': 'c6-lcd147/device',
  'waveshare-esp32-s3-touch-lcd-2': 's3-lcd2/device',
  'seeed-xiao-round-display': 'xiao-round/device',
  'guition-esp32-s3-4848s040': 'guition-4848s040/device',
  'waveshare-epd-2.13-v4': 'epd213/device-s3',
};
const number = (source: string | undefined, pattern: RegExp) => {
  const m = pattern.exec(source ?? '');
  return m ? Number(m[1]) : undefined;
};

describe('display profiles and the firmware they stand for', () => {
  for (const [id, path] of Object.entries(FIRMWARE)) {
    it(`${id} ticks, draws LVGL and stops a dispatch as firmware/${path} does`, () => {
      const profile = findDevice(id)!;
      const main = mains[`../firmware/${path}/src/main.cpp`];
      expect(main).toBeDefined();
      expect(profile.tickMs).toBe(number(main, /cfg\.tickIntervalMs = (\d+)/));
      expect(profile.deadlineMs).toBe(number(main, /cfg\.executionDeadlineMs = (\d+)/));
      const lvgl = number(lvConfs[`../firmware/${path}/lv_conf.h`], /#define LV_DEF_REFR_PERIOD\s+(\d+)/);
      // A scanned panel's firmware draws as each scan starts instead (lvglOnScan).
      if (profile.bus.scanHz) {
        expect(main).toContain('lvglOnScan()');
        expect(profile.lvglMs).toBeUndefined();
      } else expect(profile.lvglMs ?? 33).toBe(lvgl ?? 33);
    });
  }

  it("names the Resident fork's commit that the firmware is built on", () => {
    const pins = new Set(Object.values(inis).flatMap((ini) => [...ini.matchAll(/sjunnesson\/resident\.git#([0-9a-f]{40})/g)].map((m) => m[1].slice(0, 7))));
    expect(pins.size).toBe(1);
    const prompt = firmwarePrompt(findDevice('generic-st7789-240x240')!, findBoard(GENERIC_BOARDS[0]));
    const named = [...prompt.matchAll(/commit `([0-9a-f]{7})`/g)].map((m) => m[1]);
    expect(named.length).toBeGreaterThan(0);
    expect(new Set(named)).toEqual(pins);
  });
});

describe("the firmware's libraries", () => {
  it('are pinned exactly, the same in every project: a range gives each board whatever was newest when it was built', () => {
    const versions = new Map<string, Set<string>>();
    for (const [path, ini] of Object.entries(inis)) {
      for (const line of ini.split('\n')) {
        const dep = /^\s+([\w-]+\/[\w -]+?)\s*(?:@\s*(.+?))?\s*$/.exec(line);
        if (!dep) continue;
        expect(dep[2], `${dep[1]} in ${path}`).toMatch(/^\d+\.\d+\.\d+$/);
        versions.set(dep[1], (versions.get(dep[1]) ?? new Set()).add(dep[2]));
      }
    }
    expect(versions.size).toBeGreaterThan(8);
    // Adafruit's display libraries ask for GFX, and GFX for BusIO, by name alone: listed after them, the
    // newest is installed as well as the pinned one.
    for (const [path, ini] of Object.entries(inis)) {
      const at = [/adafruit\/Adafruit BusIO@/, /adafruit\/Adafruit GFX Library@/, /adafruit\/Adafruit (?!BusIO|GFX)/].map((p) => ini.search(p));
      expect(at[0], path).toBeGreaterThan(0);
      expect(at[1], path).toBeGreaterThan(at[0]);
      if (at[2] >= 0) expect(at[2], path).toBeGreaterThan(at[1]);
    }
    // Stage 2 is on Resident 0.14.0, which takes Courier 0.10; the drivers' projects are on 0.12.
    versions.delete('inanimate/courier');
    for (const [name, used] of versions) expect([...used], name).toHaveLength(1);
  });
});

const factory = new LuaFactory();

async function boot(deviceId: string, code: string) {
  const clock = new SimClock();
  clock.paused = true;
  const display = new Display(findDevice(deviceId)!, clock);
  const logs: string[] = [];
  const board: ResidentBoard = {
    display,
    now: () => Math.floor(clock.now()),
    zone: () => new Zone('Europe/Stockholm'),
    buttons: [],
    store: new AppStore('timing-test', false),
    log: (_level, text) => logs.push(text),
    telemetry: () => {},
    publish: () => 'sent',
  };
  const { host, error } = await ResidentHost.boot(factory, board, { code });
  return { host, error, clock, logs, display };
}

/** The sketch's loop: a pass, then as long as the host says it can wait. */
function run(t: { host: ResidentHost; clock: SimClock }, ms: number): number {
  let passes = 0;
  for (const end = t.clock.now() + ms; t.clock.now() < end; passes++) {
    t.host.step();
    t.clock.advance(Math.max(0.25, t.host.idleMs())); // a pass takes some time, or a wait of 0 never ends
  }
  return passes;
}

describe('what every board shares', () => {
  it('is the same file on each, and every board that stays on the relay uses it', () => {
    const texts = new Map<string, Set<string>>();
    for (const [path, text] of Object.entries(copies)) {
      const name = path.split('/').pop()!;
      texts.set(name, (texts.get(name) ?? new Set()).add(text));
    }
    expect([...texts.keys()].sort()).toEqual(['BootGuard.h', 'KeepConnecting.h', 'TlsInPsram.h']);
    for (const [name, versions] of texts) expect(versions.size, `${name} differs between boards`).toBe(1);
    for (const path of [...Object.values(FIRMWARE), 'epd213/device', 'epd213/device-lvgl']) {
      expect(mains[`../firmware/${path}/src/main.cpp`], path).toContain('KeepConnecting::loop(sandbox);');
    }
  });
});

describe("the estimate of a board's speed", () => {
  const C6 = 'waveshare-esp32-c6-lcd-1.47';
  const S3 = 'waveshare-esp32-s3-touch-lcd-2';
  const speedOf = (id: string) => boardsFor(findDevice(id)!)[0].speed!;

  it('is there for every colour display Bench has measured firmware for, and no other', () => {
    for (const [id, path] of Object.entries(FIRMWARE)) expect(!!speedOf(id), id).toBe(path !== 'epd213/device-s3');
    expect(speedOf('m5stickc-plus2')).toBeUndefined();
  });

  it("comes within a quarter of what the C6's flames took on the board, where Bench showed 30 fps", () => {
    // What Bench counts of each a tick; the board's time, less what its fills took before 2026-10-27.
    const first = workMs(speedOf(C6), { instructions: 30_900, calls: 488, pixels: 189_200 }, 30.6);
    expect(Math.abs(first / 84 - 1)).toBeLessThan(0.25);
    const second = workMs(speedOf(C6), { instructions: 23_400, calls: 183, pixels: 76_400 }, 30.6);
    expect(Math.abs(second / 57.8 - 1)).toBeLessThan(0.1);
    expect(boardFps(30, second, 33.3)).toBeCloseTo(17, 0);
    // The one of 2026-10-27 holds the 33 ms tick.
    expect(workMs(speedOf(C6), { instructions: 13_900, calls: 163, pixels: 17_000 }, 5.7)).toBeLessThan(33);
    expect(boardFps(30, 20, 33.3)).toBe(30); // it keeps up
    expect(boardFps(30, 36, 33.3, 60)).toBe(20); // a scanned panel shows a frame for whole scans: three
  });

  it("counts the app's own Lua, each drawing call once and each pixel, not what stands in for C", async () => {
    const t = await boot(S3, `local g = lgfx.bind("main")
      local image = string.rep("ab", 400)
      function on_tick()
        for i = 1, 50000 do end
        for i = 1, 100 do g:fillRect(0, 0, 10, 2, 0xFF0000) end
        g:pushImage(0, 0, 20, 20, image)
        g:flip()
      end`);
    const before = t.display.work();
    t.clock.advance(33);
    t.host.step();
    const work = t.display.work();
    expect(work.calls - before.calls).toBe(101);
    expect(work.pixels - before.pixels).toBe(100 * 20 + 400);
    expect(work.instructions - before.instructions).toBeGreaterThan(48_000);
    expect(work.instructions - before.instructions).toBeLessThan(54_000);
    expect(t.display.app.lvgl).toBe(false);
  });

  it("says when LVGL has the screen, whose drawing it can't count", async () => {
    const t = await boot(S3, 'local h = lvgl.bind("main") function on_tick() end');
    t.host.step();
    expect(t.display.app.lvgl).toBe(true);
  });
});

describe("LVGL's rate", () => {
  const MOTION = `local h = lvgl.bind("main")
    local box, anims, timers = h.Object { w = 20, h = 20, bg_opa = 255 }, 0, 0
    box:Anim { start_value = 0, end_value = 100000, duration = 100000, run = true, exec_cb = function() anims = anims + 1 end }
    lvgl.Timer { period = 33, cb = function() timers = timers + 1 end }
    function on_tick(ctx) if ctx.time_ms >= 3000 and not done then done = true log.info(anims .. " " .. timers) end end`;
  const rates = async (id: string) => {
    const t = await boot(id, MOTION);
    expect(t.error).toBeUndefined();
    const passes = run(t, 3200);
    t.host.close();
    const [anims, timers] = t.logs[0].split(' ').map((n) => Number(n) / 3);
    return { anims, timers, passes };
  };

  it('is the firmware\'s: ~66 a second on the S3 and the XIAO, every scan on the Guition, 30 elsewhere', async () => {
    for (const [id, low, high] of [
      ['waveshare-esp32-s3-touch-lcd-2', 62, 67], // 65.6 measured on the board
      ['seeed-xiao-round-display', 62, 67],
      ['guition-esp32-s3-4848s040', 58.5, 60.5], // 59 measured
      ['m5stickc-plus2', 28, 31],
    ] as const) {
      const { anims } = await rates(id);
      expect(anims, id).toBeGreaterThanOrEqual(low);
      expect(anims, id).toBeLessThanOrEqual(high);
    }
  });

  it("brings a 33 ms lvgl.Timer round on every second scan of the Guition's panel", async () => {
    expect((await rates('guition-esp32-s3-4848s040')).timers).toBeCloseTo(30, 0);
  });

  it('waits between passes: LVGL with nothing to draw, or an app that has halted, never spins', async () => {
    for (const id of ['waveshare-esp32-s3-touch-lcd-2', 'guition-esp32-s3-4848s040']) {
      const still = await boot(id, 'local h = lvgl.bind("main") function on_tick() end');
      expect(run(still, 1000), id).toBeLessThan(400);
      still.host.close();
      expect(still.host.idleMs()).toBe(5);
    }
  });
});

describe("a dispatch's deadline", () => {
  it("is the firmware's: 8000 ms on the Guition, Resident's 1000 elsewhere", async () => {
    const spin = (n: number) => `function init() for i = 1, ${n} do end log.info("done") end`;
    const long = await boot('guition-esp32-s3-4848s040', spin(30_000_000));
    expect(long.error).toBeUndefined();
    expect(long.logs).toEqual(['done']);
    expect((await boot('guition-esp32-s3-4848s040', spin(33_000_000))).error).toBe('execution deadline exceeded (8000 ms)');
    expect((await boot('waveshare-esp32-s3-touch-lcd-2', spin(30_000_000))).error).toBe('execution deadline exceeded (1000 ms)');
  });
});
