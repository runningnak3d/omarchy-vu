import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons

// VU Meter — native QML port of Brian Rook's vu-2025-09-14.py (v1.2.0)
// Broadcast-style stereo VU: RMS->dB, feathered segment intensities with
// attack/decay integration, peak position physics, clip holds, vu4 gradient.
// Ballistics ported verbatim; rendering is native per-segment Text.
Item {
    id: root

    // ---- options ----
    property string channels: "both"      // "L" | "R" | "both"
    property bool invert: false           // single-channel mirror
    property bool invertRight: true       // "both" mode: mirror the R channel
    property int length: 30
    property real minDb: -40.0
    property real maxDb: 0.0
    property real calOffsetDb: 0.0
    property real attackPerSec: 16.0
    property real decayPerSec: 93.0
    property real peakDecayDbPerSec: 5.0
    property int peakHoldMs: 300
    property real clipThresholdDb: -0.5
    property int clipHoldMs: 600
    property real gamma: 0.1
    property string gradientMode: "vu4"   // "vu4" | "linear" (themeMode overrides both)
    property bool themeMode: false        // accent-derived gradient
    property string startColor: "#00ff00"
    property string endColor: "#ff0000"
    property string padColor: "#404040"
    property string peakColor: "#ffffff"
    property string clipColor: "#ff0000"
    property string barChar: "="
    property string padChar: "="
    property string peakChar: "|"
    property string clipText: "CLIP"
    property string bracketLeft: "["
    property string bracketRight: "]"
    property string label: ""             // default: "L"/"R"/"L" per channels
    property int featherSegments: 0
    property real featherGamma: 0.2
    property bool neonGlow: true            // phosphor fade on segment decay
    property real glowDecayPerSec: 4.0      // slower = longer neon trail
    property bool showDb: true
    property int dbDigits: 0
    property int pixelSize: 16
    property string fontFamily: "monospace"
    // The L/R labels, brackets and dB readout: the theme's bar text color,
    // so a dark theme gets light text and a light theme dark text. NOT
    // Color.muted - themes treat muted as a dim decoration color, which on
    // dark themes is near-invisible on the bar background.
    property color dimColor: Commons.Color.bar.text

    readonly property string effLabel: label !== "" ? label :
        (channels === "R" ? "R" : "L")

    // ---- persisted options (right-click menu; ~/.config/swango-meters/) ----
    property string instanceId: "default"
    // consecutive quick-exits of the capture helper (bounded respawn)
    property int captureRestarts: 0
    property bool syncWithLeft: false        // shared settings follow the "left" instance
    readonly property string settingsPath: Quickshell.env("HOME") + "/.config/swango-meters/vu.json"

    // The host bar tucks below the edge when idle; an open menu holds it out.
    readonly property bool menuOpen: optionsMenu.visible

    // Settings that sync across meters (everything except identity)
    readonly property var sharedKeys: [
        "themeMode", "length", "pixelSize", "calOffsetDb",
        "attackPerSec", "decayPerSec", "peakDecayDbPerSec", "peakHoldMs",
        "clipThresholdDb", "clipHoldMs", "gamma", "gradientMode",
        "showDb", "neonGlow", "glowDecayPerSec"
    ]

    function loadSettings(text) {
        try {
            const o = JSON.parse(text);
            // Own-instance settings: identity + sync flag
            const own = o[instanceId] || {};
            if (own.channels !== undefined) channels = own.channels;
            if (own.invert !== undefined) invert = own.invert;
            if (own.invertRight !== undefined) invertRight = own.invertRight;
            if (own.syncWithLeft !== undefined) syncWithLeft = own.syncWithLeft;

            // Shared settings: from sync source when syncing, else own
            const shared = syncWithLeft ? (o["left"] || {}) : own;
            if (shared.themeMode !== undefined) themeMode = shared.themeMode;
            if (shared.length !== undefined) length = shared.length;
            if (shared.pixelSize !== undefined) pixelSize = shared.pixelSize;
            if (shared.calOffsetDb !== undefined) calOffsetDb = shared.calOffsetDb;
            if (shared.showDb !== undefined) showDb = shared.showDb;
            if (shared.neonGlow !== undefined) neonGlow = shared.neonGlow;
            if (shared.glowDecayPerSec !== undefined) glowDecayPerSec = shared.glowDecayPerSec;
            if (shared.peakHoldMs !== undefined) peakHoldMs = shared.peakHoldMs;
            if (shared.peakDecayDbPerSec !== undefined) peakDecayDbPerSec = shared.peakDecayDbPerSec;
        } catch (e) {}
    }

    // Settings writer: structured argv, no shell. JSON-in-a-shell-string
    // cannot quote safely for arbitrary values, so the updater script
    // runs as `python3 -c <script> <path> <instance> <key> <json>` —
    // each argument passed verbatim by exec, never parsed by a shell.
    readonly property string settingsScript:
        "import json, sys, os\n" +
        "path, iid, key, raw = sys.argv[1:5]\n" +
        "try: db = json.load(open(path))\n" +
        "except Exception: db = {}\n" +
        "db.setdefault(iid, {})[key] = json.loads(raw)\n" +
        "os.makedirs(os.path.dirname(path), exist_ok=True)\n" +
        "json.dump(db, open(path, 'w'))\n"

    function saveSetting(key, value) {
        // Shared settings write to the sync source when syncing,
        // so both meters stay in lockstep
        const target = (syncWithLeft && sharedKeys.indexOf(key) >= 0) ? "left" : instanceId;
        settingsWriter.command = ["python3", "-c", settingsScript,
                                  settingsPath, target, key,
                                  JSON.stringify(value)]
        settingsWriter.running = true
    }

    // ---- gradient ----
    function hexToRgb(h) {
        h = h.replace("#", "");
        if (h.length === 3) h = h[0]+h[0]+h[1]+h[1]+h[2]+h[2];
        return [parseInt(h.substring(0,2),16), parseInt(h.substring(2,4),16), parseInt(h.substring(4,6),16)];
    }
    function rgbToHex(c) {
        return "#" + c.map(v => ("0" + Math.max(0, Math.min(255, Math.round(v))).toString(16)).slice(-2)).join("");
    }
    function lerp(a, b, t) { return a + (b - a) * t; }
    function mixColors(bg, fg, t) {
        t = Math.max(0, Math.min(1, t));
        return [Math.round(lerp(bg[0],fg[0],t)), Math.round(lerp(bg[1],fg[1],t)), Math.round(lerp(bg[2],fg[2],t))];
    }
    function buildVu4(n) {
        const G = hexToRgb("#00ff00"), GY = hexToRgb("#ccff00"), Y = hexToRgb("#ffff00"),
              YO = hexToRgb("#ff9900"), O = hexToRgb("#ff7f00"), OR = hexToRgb("#ff3300"),
              R = hexToRgb("#ff0000"), DR = hexToRgb("#8b0000");
        const bands = [[G,GY],[Y,YO],[O,OR],[R,DR]];
        const base = Math.max(1, Math.floor(n/4)), rem = n % 4;
        const counts = [0,1,2,3].map(i => base + (i < rem ? 1 : 0));
        const colors = [];
        for (let b = 0; b < 4; b++) {
            const a = bands[b][0], z = bands[b][1], n2 = counts[b];
            if (n2 === 1) { colors.push(a); continue; }
            for (let i = 0; i < n2; i++) {
                const t = i / (n2 - 1);
                colors.push([Math.round(lerp(a[0],z[0],t)), Math.round(lerp(a[1],z[1],t)), Math.round(lerp(a[2],z[2],t))]);
            }
        }
        while (colors.length < n) colors.push(colors[colors.length-1]);
        return colors.slice(0, n);
    }
    function buildLinear(n) {
        const s = hexToRgb(startColor), e = hexToRgb(endColor), out = [];
        for (let i = 0; i < n; i++) {
            const t = n > 1 ? i / (n - 1) : 0;
            out.push([Math.round(lerp(s[0],e[0],t)), Math.round(lerp(s[1],e[1],t)), Math.round(lerp(s[2],e[2],t))]);
        }
        return out;
    }
    function buildAccentLinear(n) {
        const a = [Commons.Color.accent.r * 255, Commons.Color.accent.g * 255, Commons.Color.accent.b * 255];
        const bg = [Commons.Color.background.r * 255, Commons.Color.background.g * 255, Commons.Color.background.b * 255];
        const start = [Math.round(lerp(a[0], bg[0], 0.7)), Math.round(lerp(a[1], bg[1], 0.7)), Math.round(lerp(a[2], bg[2], 0.7))];
        const out = [];
        for (let i = 0; i < n; i++) {
            const t = n > 1 ? i / (n - 1) : 0;
            out.push([Math.round(lerp(start[0], a[0], t)), Math.round(lerp(start[1], a[1], t)), Math.round(lerp(start[2], a[2], t))]);
        }
        return out;
    }
    readonly property var palette: themeMode ? buildAccentLinear(length) :
        (gradientMode === "vu4" ? buildVu4(length) : buildLinear(length))
    readonly property var padRgb: hexToRgb(padColor)

    // ---- renderer state ----
    property var intensityL: []
    property var intensityR: []
    property var glowL: []
    property var glowR: []
    property real peakPosL: 0
    property real peakPosR: 0
    property real peakHoldL: 0
    property real peakHoldR: 0
    property real clipHoldL: 0
    property real clipHoldR: 0
    property real dbL: minDb
    property real dbR: minDb
    property real lastT: 0
    property var chL: []   // display model: [{c, col}]
    property var chR: []
    property string dbText: ""

    Component.onCompleted: {
        const z = new Array(length).fill(0);
        intensityL = z.slice(); intensityR = z.slice();
        glowL = z.slice(); glowR = z.slice();
        lastT = Date.now() / 1000;
        settingsLoader.reload();
    }

    onLengthChanged: {
        const z = new Array(length).fill(0);
        intensityL = z.slice(); intensityR = z.slice();
        glowL = z.slice(); glowR = z.slice();
        peakPosL = Math.min(peakPosL, length - 1e-6);
        peakPosR = Math.min(peakPosR, length - 1e-6);
    }

    property var settingsLoader: FileView {
        path: root.settingsPath
        // Watch for live sync: when the other meter saves, we reload
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.loadSettings(text())
        onLoadFailed: {}
    }

    property var settingsWriter: Process {
        command: ["true"]
        running: false
    }

    function dbToNorm(db) {
        return Math.max(0, Math.min(1, (db - minDb) / (maxDb - minDb)));
    }

    // _target_segment_intensities (verbatim port)
    function targetIntensities(norm) {
        const N = length;
        if (N <= 0) return [];
        norm = Math.max(0, Math.min(1, norm));
        const x = norm * N;
        const base = new Array(N);
        for (let i = 0; i < N; i++) base[i] = Math.max(0, Math.min(1, x - i));
        let edgeIdx, f;
        if (x <= 0) { edgeIdx = 0; f = 0; }
        else if (x >= N) { edgeIdx = N - 1; f = 1; }
        else { edgeIdx = Math.floor(x); f = x - edgeIdx; }
        const r = Math.max(0, featherSegments);
        if (r === 0) {
            if (x > 0 && x < N) {
                base[edgeIdx] = Math.min(base[edgeIdx], f);
                for (let i = edgeIdx + 1; i < N; i++) base[i] = Math.min(base[i], f);
            }
            return base;
        }
        const g = Math.max(0.1, featherGamma);
        const out = new Array(N).fill(0);
        for (let i = 0; i < N; i++) {
            let m = 0;
            const lo = Math.max(0, i - r), hi = Math.min(N - 1, i + r);
            for (let j = lo; j <= hi; j++) {
                const d = Math.abs(i - j);
                const t = 1.0 - (d / (r + 1.0));
                if (t <= 0) continue;
                const w = Math.pow(t, g);
                const v = base[j] * w;
                if (v > m) m = v;
            }
            out[i] = Math.max(0, Math.min(1, m));
        }
        if (x > 0 && x < N) {
            out[edgeIdx] = Math.min(out[edgeIdx], f);
            for (let i = edgeIdx + 1; i < N; i++) out[i] = Math.min(out[i], f);
        }
        return out;
    }

    // _update_intensities (verbatim port)
    function updateIntensities(current, target, dt) {
        const atk = Math.max(0, attackPerSec) * dt;
        const dcy = Math.max(0, decayPerSec) * dt;
        for (let i = 0; i < current.length; i++) {
            if (target[i] > current[i])
                current[i] = Math.min(1, current[i] + atk * (target[i] - current[i] + 1e-6));
            else
                current[i] = Math.max(0, current[i] - dcy * (current[i] - target[i] + 1e-6));
        }
    }

    // Neon glow: phosphor persistence. Each segment's glow rises to its
    // lit intensity instantly and decays at its own slow rate — when the
    // program level falls, segments fade out like old-school neon rather
    // than snapping dark.
    function updateGlow(glow, intensity, dt) {
        if (!neonGlow) {
            for (let i = 0; i < glow.length; i++) glow[i] = 0
            return
        }
        const gDecay = Math.max(0, glowDecayPerSec) * dt
        for (let i = 0; i < glow.length; i++) {
            glow[i] = Math.max(intensity[i], glow[i] - gDecay)
        }
    }

    // _peak_update_pos (verbatim port) — returns [pos, hold]
    function peakUpdatePos(peakPos, holdS, curDb, dt) {
        const L = Math.max(1, length);
        const curPos = dbToNorm(curDb) * L;
        if (curPos > peakPos) return [Math.min(curPos, L - 1e-6), peakHoldMs / 1000.0];
        if (holdS > 0) return [peakPos, Math.max(0, holdS - dt)];
        const dbSpan = Math.max(1e-6, maxDb - minDb);
        const segsPerSec = (peakDecayDbPerSec / dbSpan) * L;
        return [Math.max(0, peakPos - segsPerSec * dt), 0];
    }

    function peakIndexFromPos(pos) {
        if (pos <= 0) return -1;
        const idx = Math.floor(Math.min(pos, length - 1e-6));
        return Math.max(0, Math.min(length - 1, idx));
    }

    // ---- channel render model (native per-segment) ----
    function buildChannelModel(intensities, glow, peakIdx, inverted, clipOn) {
        const model = [];
        if (clipOn) {
            const word = clipText.substring(0, length);
            const padL = Math.floor((length - word.length) / 2);
            const inner = " ".repeat(padL) + word + " ".repeat(length - word.length - padL);
            for (let i = 0; i < length; i++)
                model.push({ c: inner[i], col: inner[i] === " " ? "transparent" : clipColor });
            return model;
        }
        const idxs = [];
        for (let i = 0; i < length; i++) idxs.push(i);
        if (inverted) idxs.reverse();
        for (let k = 0; k < length; k++) {
            const i = idxs[k];
            const sig = Math.pow(Math.max(0, Math.min(1, intensities[i])), Math.max(0.1, gamma))
            const gl = (glow.length === intensities.length)
                ? Math.max(0, Math.min(1, glow[i]))
                : 0
            const b = Math.max(sig, gl)
            const mixed = mixColors(padRgb, palette[i], b);
            const isPeak = (peakIdx >= 0 && i === peakIdx);
            model.push({ c: isPeak ? peakChar : (b > 0.001 ? barChar : padChar),
                         col: isPeak ? peakColor : rgbToHex(mixed) });
        }
        return model;
    }

    function formatDb(db) {
        if (!isFinite(db)) return "-inf dB";
        if (dbDigits === 0) {
            const mag = Math.round(Math.abs(db));
            const sign = db < 0 ? "-" : "";
            return sign + ("0" + mag).slice(-2) + " dB";
        }
        return db.toFixed(dbDigits) + " dB";
    }

    // ---- step (mirrors step_and_render + main-loop plumbing) ----
    // Program level for the meter. Gain is calibration for signals above the
    // floor; silence stays at the floor. The helper reports anything quieter
    // than minDb as exactly minDb, so adding the gain on top lifted the floor
    // (silence read -39 dB at +1 dB): the bottom segment lit and re-armed the
    // peak marker there forever.
    function levelDb(measuredDb) {
        if (measuredDb <= minDb) return minDb;
        return Math.max(minDb, measuredDb + calOffsetDb);
    }

    // ---- step (mirrors step_and_render + main-loop plumbing) ----
    function step(newDbL, newDbR) {
        dbL = levelDb(newDbL);
        dbR = levelDb(newDbR);

        const t = Date.now() / 1000;
        const dt = t - lastT; lastT = t;

        let r;
        r = peakUpdatePos(peakPosL, peakHoldL, dbL, dt); peakPosL = r[0]; peakHoldL = r[1];
        r = peakUpdatePos(peakPosR, peakHoldR, dbR, dt); peakPosR = r[0]; peakHoldR = r[1];

        clipHoldL = dbL >= (maxDb + clipThresholdDb) ? clipHoldMs / 1000.0 : Math.max(0, clipHoldL - dt);
        clipHoldR = dbR >= (maxDb + clipThresholdDb) ? clipHoldMs / 1000.0 : Math.max(0, clipHoldR - dt);

        updateIntensities(intensityL, targetIntensities(dbToNorm(dbL)), dt);
        updateIntensities(intensityR, targetIntensities(dbToNorm(dbR)), dt);
        updateGlow(glowL, intensityL, dt);
        updateGlow(glowR, intensityR, dt);

        const pL = peakIndexFromPos(peakPosL);
        const pR = peakIndexFromPos(peakPosR);
        const clipOnL = clipHoldL > 0, clipOnR = clipHoldR > 0;

        if (channels === "both") {
            chL = buildChannelModel(intensityL, glowL, pL, false, clipOnL);
            chR = buildChannelModel(intensityR, glowR, pR, invertRight, clipOnR);
            dbText = formatDb(dbL) + "  " + formatDb(dbR);
        } else if (channels === "L") {
            chL = buildChannelModel(intensityL, glowL, pL, invert, clipOnL);
            chR = [];
            dbText = formatDb(dbL);
        } else {
            chL = buildChannelModel(intensityR, glowR, pR, invert, clipOnR);
            chR = [];
            dbText = formatDb(dbR);
        }
    }

    function feedIdle() { step(minDb, minDb); }

    // keep ballistics decaying when capture is down
    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: { if (!vuProc.running) root.feedIdle(); }
    }

    // ---- capture process ----
    function helperPath() {
        return Qt.resolvedUrl("./vu-capture.py").toString().replace(/^file:\/\//, "");
    }
    // Structured argv — no shell string, so the resolved helper path is
    // passed to exec verbatim and can never alter command parsing.
    Process {
        id: vuProc
        command: ["python3", root.helperPath(), "--floor", String(root.minDb), "--rate", "100"]
        running: true
        stdout: SplitParser {
            onRead: function(data) {
                try {
                    const o = JSON.parse(data);
                    if (o.error === undefined) root.step(o.l, o.r);
                } catch (e) {}
            }
        }
        // Bounded respawn: a missing python3, a broken helper, or a dead
        // audio service must not spawn processes forever. Quick exits
        // count against a budget (with backoff); a healthy run of 10s+
        // resets it. When the budget is spent, the meter idles instead
        // of loop-spawning.
        property real startedAt: 0
        onRunningChanged: if (running) startedAt = Date.now()
        onExited: function(status, code) {
            const ranHealthy = (Date.now() - startedAt) > 10000
            if (ranHealthy) {
                root.captureRestarts = 0
                vuRespawn.interval = 500
            } else {
                root.captureRestarts++
                vuRespawn.interval = Math.min(500 * Math.pow(2, root.captureRestarts), 8000)
            }
            if (root.captureRestarts <= 6) vuRespawn.start()
            else console.log("VU: capture helper keeps exiting — giving up " +
                             "(check python3 and the audio service)")
        }
    }
    Timer {
        id: vuRespawn
        interval: 500
        onTriggered: { vuProc.running = true }
    }

    // ---- visuals ----
    implicitHeight: layout.implicitHeight
    implicitWidth: layout.implicitWidth + (showDb ? dbLabel.implicitWidth + 4 : 0)

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        cursorShape: Qt.ArrowCursor
        onClicked: function(mouse) {
            optionsMenu.anchorWidget = root
            optionsMenu.openMenu()
        }
    }

    VuOptionsMenu {
        id: optionsMenu
        title: "VU Meter"
        items: [
            { label: "Match theme", type: "bool",
              get: () => root.themeMode,
              set: v => { root.themeMode = v; root.saveSetting("themeMode", v) } },
            { label: "Segments", type: "num", min: 10, max: 60, step: 2, suffix: "",
              get: () => root.length,
              set: v => { root.length = v; root.saveSetting("length", v) } },
            { label: "Size", type: "num", min: 9, max: 20, step: 1, suffix: "px",
              get: () => root.pixelSize,
              set: v => { root.pixelSize = v; root.saveSetting("pixelSize", v) } },
            { label: "Channels", type: "cycle", values: ["L", "R", "both"],
              get: () => root.channels,
              set: v => { root.channels = v; root.saveSetting("channels", v) } },
            { label: "Invert", type: "bool",
              get: () => (root.channels === "both" ? root.invertRight : root.invert),
              set: v => {
                  if (root.channels === "both") { root.invertRight = v; root.saveSetting("invertRight", v) }
                  else { root.invert = v; root.saveSetting("invert", v) }
              } },
            { label: "Sync with left", type: "bool",
              get: () => root.syncWithLeft,
              set: v => {
                  root.syncWithLeft = v
                  root.saveSetting("syncWithLeft", v)
                  if (v) root.settingsLoader.reload()
              } },
            { label: "dB readout", type: "bool",
              get: () => root.showDb,
              set: v => { root.showDb = v; root.saveSetting("showDb", v) } },
            { label: "Neon glow", type: "bool",
              get: () => root.neonGlow,
              set: v => { root.neonGlow = v; root.saveSetting("neonGlow", v) } },
            { label: "Glow trail", type: "num", min: 100, max: 1500, step: 100, suffix: "ms",
              get: () => Math.round(1000 / root.glowDecayPerSec),
              set: v => { root.glowDecayPerSec = 1000 / v; root.saveSetting("glowDecayPerSec", 1000 / v) } },
            { label: "Peak hold", type: "num", min: 0, max: 1000, step: 50, suffix: "ms",
              get: () => root.peakHoldMs,
              set: v => { root.peakHoldMs = v; root.saveSetting("peakHoldMs", v) } },
            { label: "Peak fall", type: "num", min: 1, max: 20, step: 1, suffix: " dB/s",
              get: () => root.peakDecayDbPerSec,
              set: v => { root.peakDecayDbPerSec = v; root.saveSetting("peakDecayDbPerSec", v) } },
            { label: "Gain", type: "num", min: -20, max: 20, step: 1, suffix: " dB",
              get: () => root.calOffsetDb,
              set: v => { root.calOffsetDb = v; root.saveSetting("calOffsetDb", v) } }
        ]
    }

    Row {
        id: layout
        spacing: 4
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left

        Row {
            spacing: 0
            Text { font.family: root.fontFamily; font.pixelSize: root.pixelSize; color: root.dimColor; text: root.effLabel + " " }
            Text { font.family: root.fontFamily; font.pixelSize: root.pixelSize; color: root.dimColor; text: root.bracketLeft }
            Repeater {
                model: root.chL.length
                Text {
                    font.family: root.fontFamily; font.pixelSize: root.pixelSize; font.kerning: false
                    text: root.chL[index] ? root.chL[index].c : ""
                    color: root.chL[index] ? root.chL[index].col : "transparent"
                }
            }
            Text { font.family: root.fontFamily; font.pixelSize: root.pixelSize; color: root.dimColor; text: root.bracketRight }
        }

        Row {
            spacing: 0
            visible: root.channels === "both"
            Text { font.family: root.fontFamily; font.pixelSize: root.pixelSize; color: root.dimColor; text: root.bracketLeft }
            Repeater {
                model: root.chR.length
                Text {
                    font.family: root.fontFamily; font.pixelSize: root.pixelSize; font.kerning: false
                    text: root.chR[index] ? root.chR[index].c : ""
                    color: root.chR[index] ? root.chR[index].col : "transparent"
                }
            }
            Text { font.family: root.fontFamily; font.pixelSize: root.pixelSize; color: root.dimColor; text: root.bracketRight }
        }
    }

    Text {
        id: dbLabel
        visible: root.showDb
        font.family: root.fontFamily
        font.pixelSize: Math.max(9, root.pixelSize - 5)
        color: root.dimColor
        anchors.left: layout.right
        anchors.leftMargin: 4
        anchors.verticalCenter: parent.verticalCenter
        text: root.dbText
    }
}
