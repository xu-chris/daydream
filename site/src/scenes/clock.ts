import type { Act } from '../kit'

/**
 * Waits that keep a call's timer running: while the call is live, every whole
 * second that passes puts the new time into the scene, as the island's timer
 * ticks in the app.
 */
export function callClock<S extends { secs: number }>(a: Act<S>, from = 0) {
  let secs = from
  let into = 0
  let live = false
  const wait = async (ms: number) => {
    while (ms > 0) {
      const step = live ? Math.min(ms, 1000 - into) : ms
      await a.wait(step)
      ms -= step
      if (!live) continue
      into += step
      if (into >= 1000) {
        into = 0
        a.put({ secs: ++secs } as Partial<S>)
      }
    }
  }
  return {
    wait,
    start() { live = true },
    stop() { live = false },
  }
}
