# VU Meter for Omarchy

A broadcast-style stereo VU meter for the Omarchy bar: RMS levels from the
default sink's monitor, program ballistics (attack/decay integration),
peak-hold markers with gravity-based decay, clip indication with hold, and the
classic four-band **vu4** green-to-red gradient. Segments render natively with
per-segment color mixing — no pango, no markup.

The tiny `vu-capture.py` helper (bundled) does audio capture only: it resolves
the default sink's monitor via `pactl`, measures a 50 ms RMS window per
channel, and emits dB lines for the QML renderer.

Native QML port of a Waybar custom module (`vu-2025-09-14.py`, v1.2.0).

## Install

```
omarchy plugin add https://github.com/runningnak3d/omarchy-vu.git --enable
```

Requires: `python-numpy`, `python-sounddevice` (Arch repos).

## Remove

```
omarchy plugin remove swango.vu
```

## Options

| Option | Default | Meaning |
|---|---|---|
| `channels` | both | `L`, `R`, or `both` |
| `invert` / `invertRight` | false / true | Mirror single channel / the R of a pair |
| `length` | 30 | Segments per channel |
| `minDb` / `maxDb` | -40 / 0 | Meter range |
| `attackPerSec` / `decayPerSec` | 16 / 93 | Segment ballistics |
| `peakDecayDbPerSec` / `peakHoldMs` | 5 / 300 | Peak marker physics |
| `clipThresholdDb` / `clipHoldMs` | -0.5 / 600 | Clip indication |
| `gamma` | 0.1 | Segment brightness curve |
| `gradientMode` | vu4 | `vu4` or `linear` (+ start/end colors) |
| `showDb` / `dbDigits` | true / 0 | dB readout next to the bar |

## History & Credits

The ballistics model, RMS windowing, gradient bands, and rendering were
developed for Waybar by **Brian Rook**, iterated across five generations of
the script by ear.

This QML port was pair-programmed with **Rook** (AI collaborator, GLM via
opencode), translating the renderer verbatim and extracting capture into a
minimal helper.

License: MIT (see LICENSE).

## Theming (v0.2.0)

Chrome colors (labels, brackets, dB text, pads) bind the shell theme via
`qs.Commons` when hosted in the Omarchy bar. `themeMode` derives the
segment gradient from the theme accent; the classic vu4 green→red remains
the default — it is a level indicator, not decoration.

## Right-click options (v0.3.0)

Right-click the meter: **Match theme**, **Segments** (10–60), **Size**,
**Channels** (L/R/both), **Invert**, and **dB readout**. Live apply,
per-instance persistence (L and R keep independent settings), dismissal
and theming follow the shell's popup-card pattern.
