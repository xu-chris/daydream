#!/usr/bin/env python3
"""How well the level bars follow the voice: reads the measurement Daydream writes when
`tune.levelTrace` is on (~/Library/Application Support/Daydream/levels.csv) and reports, for
each time the voice spoke:

- how often the bars were drawn, and the longest wait between two frames;
- where playback ran dry because the next part of the voice wasn't made yet;
- how far the bars were from the player's own reports of what had been heard (the truth the
  bars set their clock by: the error should stay within a frame or two);
- how far apart what the bars showed and what the output's mixer handed on were in time;
- how closely the bars' movement followed the output, and moments one moved without the other.

Only levels are in the file, never sound. Usage: Scripts/level-trace.py [levels.csv]
"""
import math
import os
import sys
from bisect import bisect_left

path = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
    "~/Library/Application Support/Daydream/levels.csv")

events = []
with open(path) as f:
    for line in f:
        parts = line.strip().split(",")
        if len(parts) < 2:
            continue
        try:
            events.append((parts[0], float(parts[1]), [float(v) for v in parts[2:]]))
        except ValueError:
            continue
events.sort(key=lambda e: e[1])


def db(value):
    return 20 * math.log10(max(value, 1e-5))


def correlation(a, b):
    n = len(a)
    if n < 10:
        return float("nan")
    ma, mb = sum(a) / n, sum(b) / n
    va = sum((x - ma) ** 2 for x in a)
    vb = sum((y - mb) ** 2 for y in b)
    if va == 0 or vb == 0:
        return float("nan")
    return sum((x - ma) * (y - mb) for x, y in zip(a, b)) / math.sqrt(va * vb)


def resample(times, values, grid, mode="max", width=0.01):
    """The value of a series on a grid: the largest (or latest) sample within each step."""
    out = []
    for t in grid:
        i = bisect_left(times, t - width / 2)
        j = bisect_left(times, t + width / 2)
        if i < j:
            chunk = values[i:j]
            out.append(max(chunk) if mode == "max" else chunk[-1])
        else:
            out.append(None)
    return out


def best_lag(grid, shown, out_t, out_v, lags):
    """The lag (s) at which the output, moved later by it, best matches what was shown."""
    best = (float("nan"), -2)
    for lag in lags:
        moved = resample(out_t, out_v, [t - lag for t in grid])
        pairs = [(s, o) for s, o in zip(shown, moved) if s is not None and o is not None]
        if len(pairs) < 20:
            continue
        r = correlation([p[0] for p in pairs], [p[1] for p in pairs])
        if not math.isnan(r) and r > best[1]:
            best = (lag, r)
    return best


# Each time the voice spoke: from "speaking 1" to "speaking 0".
replies, start, latency = [], None, 0.0
for kind, t, values in events:
    if kind == "reply" and values:
        latency = values[0]
    if kind == "speaking" and values and values[0] == 1:
        start = t
    elif kind == "speaking" and values and values[0] == 0 and start is not None:
        replies.append((start, t, latency))
        start = None

if not replies:
    sys.exit(f"No complete reply in {path}. Is tune.levelTrace on, and did the voice speak?")

for number, (begin, end, latency) in enumerate(replies, 1):
    inside = [e for e in events if begin <= e[1] <= end]
    shown = [(t, v) for k, t, v in inside if k == "shown" and len(v) >= 7]
    heard = [(t, v[0]) for k, t, v in inside if k == "heard" and v]
    out = [(t, v[0]) for k, t, v in inside if k == "out" and v]
    gaps = [v[0] for k, t, v in inside if k == "gap" and v]
    sentences = sum(1 for k, _, _ in inside if k == "sentence")
    print(f"\nReply {number}: {end - begin:.1f} s, {sentences} sentences, "
          f"device delay {latency * 1000:.0f} ms")
    if not shown or not out:
        print("  missing data (shown %d, out %d): was the voice on the direct output?" % (len(shown), len(out)))
        continue

    frames = [b[0] - a[0] for a, b in zip(shown, shown[1:])]
    frames.sort()
    print(f"  bars drawn {len(shown)} times: every {frames[len(frames) // 2] * 1000:.0f} ms "
          f"(median), longest wait {frames[-1] * 1000:.0f} ms")

    dry = [g for g in gaps if g >= 30]
    print(f"  playback ran dry {len(dry)} times" +
          (f": {', '.join(f'{g:.0f}' for g in dry)} ms" if dry else ""))

    out_t = [t for t, _ in out]
    out_db = [db(v) for _, v in out]
    loud = [t for t, v in out if v > 0.003]
    if loud:
        # Silence in the output in the middle of speech, longer than a pause between words.
        quiet_runs, run_start = [], None
        for t, v in out:
            if loud[0] < t < loud[-1]:
                if v <= 0.003 and run_start is None:
                    run_start = t
                elif v > 0.003 and run_start is not None:
                    if t - run_start > 0.25:
                        quiet_runs.append(t - run_start)
                    run_start = None
        print(f"  silences over 250 ms in the output: {len(quiet_runs)}" +
              (f" ({', '.join(f'{q * 1000:.0f}' for q in quiet_runs)} ms)" if quiet_runs else ""))

    # The player's reports of what had been heard, against the frame the bars showed then.
    if heard and len(shown) > 1:
        shown_t = [t for t, _ in shown]
        errors, render_leads = [], []
        for t, frame in heard:
            i = bisect_left(shown_t, t)
            if 0 < i < len(shown):
                (ta, va), (tb, vb) = shown[i - 1], shown[i]
                if tb - ta > 0.1:
                    continue
                f = va[0] + (vb[0] - va[0]) * (t - ta) / (tb - ta)
                r = va[2] + (vb[2] - va[2]) * (t - ta) / (tb - ta)
                errors.append((f - frame) / 48.0)
                render_leads.append((r - frame) / 48.0)
        if errors:
            errors.sort()
            print(f"  bars vs reports of what was heard ({len(errors)}): median {errors[len(errors) // 2]:+.0f} ms, "
                  f"range {errors[0]:+.0f} … {errors[-1]:+.0f} ms")
            render_leads.sort()
            print(f"  render clock ahead of the sound: {render_leads[0]:.0f} … {render_leads[-1]:.0f} ms")

    # What the bars believed was playing (the queued loudness at the moment shown) against what
    # actually went out: their best lag should be the device's delay, the same all the way.
    grid = [shown[0][0] + i * 0.01 for i in range(int((shown[-1][0] - shown[0][0]) / 0.01))]
    shown_t = [t for t, _ in shown]
    believed = resample(shown_t, [db(v[1]) for _, v in shown], grid, mode="last", width=0.02)
    lags = [i / 100 for i in range(-30, 41)]
    lag, r = best_lag(grid, believed, out_t, out_db, lags)
    print(f"  bars vs output: best lag {lag * 1000:+.0f} ms (r={r:.2f}); expected {latency * 1000:+.0f} ms")

    # Drift: the same in windows of three seconds.
    window_lags = []
    for w in range(0, len(grid), 300):
        part = grid[w:w + 300]
        if len(part) < 100:
            continue
        lag_w, r_w = best_lag(part, believed[w:w + 300], out_t, out_db, lags)
        window_lags.append(f"{lag_w * 1000:+.0f}" if r_w > 0.3 else "?")
    print(f"  lag in 3 s windows: {' '.join(window_lags)} ms")

    # How the bars moved against the output at the expected delay.
    heights = resample(shown_t, [sum(v[3:7]) / 4 for _, v in shown], grid, mode="last", width=0.02)
    heard = resample(out_t, out_db, [t - latency for t in grid])
    pairs = [(h, o) for h, o in zip(heights, heard) if h is not None and o is not None]
    if pairs:
        print(f"  bar heights follow the output: r={correlation([p[0] for p in pairs], [p[1] for p in pairs]):.2f}")
        flat = sum(1 for h, o in pairs if o > -40 and h < 0.05) / len(pairs)
        ghost = sum(1 for h, o in pairs if o < -60 and h > 0.4) / len(pairs)
        print(f"  voice loud but bars down: {flat:.0%} of the time; bars up in silence: {ghost:.0%}")
