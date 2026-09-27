#!/usr/bin/env python3
"""vu-capture — RMS levels of the default sink's monitor as JSON lines.

Capture-only helper for the swango.vu Omarchy plugin (QML does the rendering).
Lineage: Brian Rook's vu-2025-09-14.py (v1.2.0) capture class, reworked to use
pw-record against the PipeWire monitor node — PortAudio's device list has no
monitor entries on Omarchy, so sounddevice cannot resolve the default sink's
monitor there. RMS windowing math is unchanged (50 ms ring, dB with floor).
Falls back to parec if pw-record is unavailable.
"""
import argparse
import json
import math
import shutil
import subprocess
import sys
import time

import numpy as np


def default_monitor_target():
    try:
        sink = subprocess.check_output(
            ["pactl", "get-default-sink"], stderr=subprocess.DEVNULL
        ).strip().decode("utf-8")
        if sink and sink != "auto_null":
            return sink + ".monitor"
    except Exception:
        pass
    return None


def spawn_capture(target, rate):
    """Return a stdout pipe of s16le stereo frames from the monitor."""
    if shutil.which("pw-record"):
        return subprocess.Popen(
            ["pw-record", "--target", target, "--rate", str(rate),
             "--channels", "2", "--format", "s16", "-"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if shutil.which("parec"):
        args = ["parec", "--format=s16le", "--rate=" + str(rate), "--channels=2"]
        if target:
            args.append("--device=" + target)
        return subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return None


class LevelMeter:
    def __init__(self, samplerate, window_ms, floor_db):
        self.floor_db = floor_db
        self.window = max(1, int(window_ms * samplerate / 1000))
        self.buf_l = np.zeros(self.window, dtype=np.float32)
        self.buf_r = np.zeros(self.window, dtype=np.float32)
        self.idx = 0
        self.filled = 0

    def consume(self, stereo):  # stereo: float32 ndarray (N, 2)
        w = self.window
        left, right = stereo[:, 0], stereo[:, 1]
        for i in range(len(left)):
            self.buf_l[self.idx] = left[i]
            self.buf_r[self.idx] = right[i]
            self.idx = (self.idx + 1) % w
            if self.filled < w:
                self.filled += 1

    def levels(self):
        n = self.filled
        if n == 0:
            return self.floor_db, self.floor_db
        rms_l = float(np.sqrt(np.mean(self.buf_l[:n] ** 2)))
        rms_r = float(np.sqrt(np.mean(self.buf_r[:n] ** 2)))
        dl = max(20.0 * math.log10(rms_l), self.floor_db) if rms_l > 0 else self.floor_db
        dr = max(20.0 * math.log10(rms_r), self.floor_db) if rms_r > 0 else self.floor_db
        return dl, dr


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", default="auto",
                   help="Monitor node name (default: <default-sink>.monitor)")
    p.add_argument("--samplerate", type=int, default=48000)
    p.add_argument("--window-ms", type=int, default=50)
    p.add_argument("--floor", type=float, default=-40.0)
    p.add_argument("--rate", type=float, default=100.0)
    args = p.parse_args()

    target = args.device if args.device not in ("", "auto") else default_monitor_target()
    if not target:
        print(json.dumps({"error": "no monitor target"}), flush=True)
        return 1

    meter = LevelMeter(args.samplerate, args.window_ms, args.floor)
    proc = spawn_capture(target, args.samplerate)
    if proc is None:
        print(json.dumps({"error": "neither pw-record nor parec found"}), flush=True)
        return 1

    frame_bytes = 2048  # 512 frames * 2ch * 2 bytes (s16)
    period = 1.0 / max(1e-3, args.rate)
    next_t = time.monotonic()
    try:
        while True:
            chunk = proc.stdout.read(frame_bytes)
            if not chunk:
                break  # capture died; QML respawn handles restart
            frames = len(chunk) // 4
            if frames == 0:
                continue
            stereo = np.frombuffer(chunk[:frames * 4], dtype=np.int16).astype(np.float32) / 32768.0
            stereo = stereo.reshape(frames, 2)
            meter.consume(stereo)
            dl, dr = meter.levels()
            print(json.dumps({"l": round(dl, 3), "r": round(dr, 3)}), flush=True)
            next_t += period
            dt = next_t - time.monotonic()
            if dt > 0:
                time.sleep(dt)
            else:
                next_t = time.monotonic()
    except KeyboardInterrupt:
        pass
    finally:
        proc.terminate()
    return 0


if __name__ == "__main__":
    sys.exit(main())
