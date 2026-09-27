#!/usr/bin/env python3
"""vu-capture — RMS levels of the default sink's monitor as JSON lines.

Capture-only helper for the swango.vu Omarchy plugin (QML does the rendering).
Ported from Brian Rook's vu-2025-09-14.py (v1.2.0) capture class: pactl
default-sink monitor resolution, 50ms RMS ring window, dB conversion.
"""
import argparse
import json
import math
import subprocess
import sys
import time

import numpy as np
import sounddevice as sd


def default_monitor_index():
    # Strategy 1: the default sink's monitor (PipeWire names it "<sink>.monitor")
    try:
        def_sink = subprocess.check_output(
            ["pactl", "get-default-sink"], stderr=subprocess.DEVNULL
        ).strip().decode("utf-8")
        target = def_sink + ".monitor"
        for i, d in enumerate(sd.query_devices()):
            if d.get("name") == target and d.get("max_input_channels", 0) > 0:
                return i
    except Exception:
        pass
    # Strategy 2: any input device with "monitor" in the name
    for i, d in enumerate(sd.query_devices()):
        if d.get("max_input_channels", 0) > 0 and "monitor" in (d.get("name") or "").lower():
            return i
    return None


class Capture:
    def __init__(self, samplerate, blocksize, window_ms, floor_db):
        self.samplerate = samplerate
        self.floor_db = floor_db
        self.window = max(1, int(window_ms * samplerate / 1000))
        self.buf_l = np.zeros(self.window, dtype=np.float32)
        self.buf_r = np.zeros(self.window, dtype=np.float32)
        self.idx = 0
        self.filled = 0
        self.db_l = floor_db
        self.db_r = floor_db

    def _rms_db(self, buf, n):
        if n == 0:
            return self.floor_db
        rms = float(np.sqrt(np.mean(buf[:n] ** 2)))
        if rms <= 0.0:
            return self.floor_db
        return max(20.0 * math.log10(rms), self.floor_db)

    def _callback(self, indata, frames, time_info, status):
        data = np.array(indata, copy=False, dtype=np.float32)
        if data.ndim != 2:
            return
        if data.shape[1] == 1:
            left = right = data[:, 0]
        else:
            left, right = data[:, 0], data[:, 1]
        w = self.window
        for i in range(len(left)):
            self.buf_l[self.idx] = left[i]
            self.buf_r[self.idx] = right[i]
            self.idx = (self.idx + 1) % w
            if self.filled < w:
                self.filled += 1
        self.db_l = self._rms_db(self.buf_l, self.filled)
        self.db_r = self._rms_db(self.buf_r, self.filled)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", default="auto")
    p.add_argument("--samplerate", type=int, default=44100)
    p.add_argument("--blocksize", type=int, default=256)
    p.add_argument("--window-ms", type=int, default=50)
    p.add_argument("--floor", type=float, default=-40.0)
    p.add_argument("--rate", type=float, default=100.0)
    args = p.parse_args()

    dev = None
    if args.device not in ("", "auto"):
        try:
            dev = int(args.device)
        except ValueError:
            for i, d in enumerate(sd.query_devices()):
                if args.device.lower() in (d.get("name") or "").lower():
                    dev = i
                    break
    if dev is None:
        dev = default_monitor_index()

    cap = Capture(args.samplerate, args.blocksize, args.window_ms, args.floor)
    try:
        stream = sd.InputStream(
            device=dev, channels=2, samplerate=args.samplerate,
            blocksize=args.blocksize, dtype="float32", callback=cap._callback)
        stream.start()
    except Exception as e:
        print(json.dumps({"error": str(e)}), flush=True)
        return 1

    period = 1.0 / max(1e-3, args.rate)
    next_t = time.monotonic()
    try:
        while True:
            print(json.dumps({"l": round(cap.db_l, 3), "r": round(cap.db_r, 3)}), flush=True)
            next_t += period
            dt = next_t - time.monotonic()
            if dt > 0:
                time.sleep(dt)
            else:
                next_t = time.monotonic()
    except KeyboardInterrupt:
        pass
    finally:
        stream.stop()
        stream.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
