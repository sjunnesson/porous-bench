// About how fast an app would run on the real board. Bench times what a board's bus takes but runs Lua
// 50 to 100 times faster, so an app too heavy for a board looks smooth here. What a board spends on an
// app that draws with lgfx or screen is mostly three things Bench can count as the app runs: its own Lua
// instructions, its drawing calls and the pixels they write (Board.speed says what each costs), with the
// bus time on top. LVGL's drawing isn't counted, so an app that shows it gets no estimate.
//
// Checked against apps timed on boards. Not used to set the costs: the C6's first flame (2026-10-11), 71
// ms a tick by this and ~84 as measured (104, less the ~20 its fills no longer take), and its flame since
// 2026-10-27, 22 ms, which holds the 33 ms tick. Koi Pond, Water Sim, Rainbow, the logo and driver-check
// hold 30 on the S3-LCD-2 or the Guition, and come out under a tick here. So: within a quarter, and an app
// full of floats is slower than this says on a C6, which has no FPU.

import type { BoardSpeed } from './boards';

/** What an app has done since it started (Display.work). */
export interface AppWork {
  /** Lua instructions of the app's own. */
  instructions: number;
  /** Calls that draw. */
  calls: number;
  pixels: number;
}

/** The time a board spends on this much work, sending the frames (`busMs`) included, in ms. */
export function workMs(speed: BoardSpeed, work: AppWork, busMs: number): number {
  return (work.instructions * speed.instructionNs) / 1e6 + (work.calls * speed.callUs) / 1e3 + (work.pixels * speed.pixelNs) / 1e6 + busMs;
}

/**
 * The frames a second a board would show of an app that shows `fps` here, when `ms` of it is `boardMs`
 * of work there. A panel the chip scans (`scanHz`) shows each frame for a whole number of scans.
 */
export function boardFps(fps: number, boardMs: number, ms: number, scanHz?: number): number {
  const load = boardMs / ms;
  if (load <= 1 || fps <= 0) return fps;
  const scans = scanHz ? Math.ceil((load * scanHz) / fps - 0.01) : 0;
  return scans && scanHz ? scanHz / scans : fps / load;
}
