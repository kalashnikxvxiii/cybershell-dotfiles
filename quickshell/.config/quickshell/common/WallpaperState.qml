pragma Singleton

import Quickshell.Io
import Quickshell
import QtQuick
import "WallpaperConstants.js" as WC


QtObject {
    id: root

    // -- Picker visibility ----------------------------
    property string activeScreen:   ""
    property bool   pickerOpen:     false

    function togglePicker(screen) {
        if (pickerOpen) {
            pickerOpen = false
        } else {
            activeScreen = screen
            pickerOpen = true
        }
    }

    function closePicker() {
        pickerOpen = false
    }

    // This singleton lives in its own process (wallpaper.qml): the dock in the
    // main shell learns the open state from this file. Startup writes "0" too,
    // so a value left by a crashed instance does not keep the dock slot lit.
    readonly property string openFile: Quickshell.env("XDG_RUNTIME_DIR") + "/qs-wallpaper-open"
    function _writeOpen() {
        Quickshell.execDetached(["sh", "-c", 'printf %s "$1" > "$2"', "sh", root.pickerOpen ? "1" : "0", root.openFile])
    }
    onPickerOpenChanged: _writeOpen()

    // The Card hand's backdrop covers the whole screen, and the bar (another
    // process, Top layer) would sit over it: while the hand is open the bar on
    // that screen is held hidden through this file, read by BarState. Only the
    // bar is hidden, its reserved strip stays, so windows do not move.
    // Startup writes it empty too, so a crash cannot leave a bar hidden.
    readonly property string barHoldFile: Quickshell.env("XDG_RUNTIME_DIR") + "/qs-bar-hold"
    readonly property string _barHold: pickerOpen && layoutMode === "hand" ? activeScreen : ""
    function _writeBarHold() {
        Quickshell.execDetached(["sh", "-c", 'printf %s "$1" > "$2"', "sh", root._barHold, root.barHoldFile])
    }
    on_BarHoldChanged: _writeBarHold()

    // -- Contrast Scrim ----------------------------------
    // Runtime only: off until the user asks for it
    property bool scrimEnabled: false

    // -- Picker layout -----------------------------------
    // How the picker arranges its cards. "slices" is the original carousel;
    // the other geometries are ported from skwd-wall (MIT, liixini/skwd-wall)
    readonly property var layoutModes: ["slices", "depth", "hand", "wall", "geometric", "collection"]
    property string layoutMode: "slices"
    // The Wall's arrangement (skwd GridLayout); the layout file keeps it
    // after the mode ("wall masonry")
    readonly property var wallVariants: ["uniform", "brick", "masonry", "justified", "editorial", "cylinder"]
    property string wallVariant: "uniform"
    // Geometric's column curve and card shape (skwd HexCurve, HexShape),
    // third and fourth in the layout file
    readonly property var hexCurves: ["arc", "flat", "wave", "s", "cylinder"]
    property string hexCurve: "arc"
    readonly property var hexShapes: ["hexagon", "triangle", "diamond", "rhombus"]
    property string hexShape: "hexagon"

    function cycleLayout(step) {
        var n = layoutModes.length
        var i = layoutModes.indexOf(layoutMode)
        layoutMode = layoutModes[(i + (step || 1) + n) % n]
        _saveLayout()
    }

    function cycleWallVariant(step) {
        var n = wallVariants.length
        var i = wallVariants.indexOf(wallVariant)
        wallVariant = wallVariants[(i + (step || 1) + n) % n]
        _saveLayout()
    }

    function cycleHexCurve(step) {
        var n = hexCurves.length
        var i = hexCurves.indexOf(hexCurve)
        hexCurve = hexCurves[(i + (step || 1) + n) % n]
        _saveLayout()
    }

    function cycleHexShape(step) {
        var n = hexShapes.length
        var i = hexShapes.indexOf(hexShape)
        hexShape = hexShapes[(i + (step || 1) + n) % n]
        _saveLayout()
    }

    function _saveLayout() { _layoutStore.setText([layoutMode, wallVariant, hexCurve, hexShape].join(" ")) }

    // Read blocking: the picker builds its first layout from it
    property var _layoutStore: FileView {
        path: Quickshell.env("HOME") + "/.cache/wallpaper-picker/layout"
        blockLoading: true
        printErrors: false
    }

    // The layouts' stages (skwd's grid and hex stage), in skwd's units:
    // degrees, percent, pixels. kind: "wall" | "hex". Edited live from the
    // STAGE tab, kept in stage.json with the user's presets.
    readonly property var _stageBase: ({
        scale: 100, offsetX: 0, offsetY: 0, rotation: 0, perspective: 0, depthAngle: 0, shearX: 0, shearY: 0
    })
    readonly property var wallStageDefaults: Object.assign({}, _stageBase,
        { flowWave: 0, flowFreq: 1, scatter: 0, variance: 0 })
    // Geometric: the grid (size is skwd's r, the hexagon's radius), the
    // curve and skwd's deforms (lens, orbit, twist, scatter)
    readonly property var hexStageDefaults: Object.assign({}, _stageBase, {
        rows: 3, cols: 9, size: 84, aspect: 100, gapX: 6, gapY: 6, stagger: 50,
        strength: 1.2, freq: 1, lens: 0, lensRadius: 620, orbit: 0, orbitRadius: 620, twist: 0, scatter: 0
    })
    // Collection: skwd's stack (card size in % of the screen height,
    // spacing in % of the card, visible cards) seen from above: the
    // cards lean back by lean degrees, the camera looks down by pitch
    readonly property var colStageDefaults: ({ size: 42, spacing: 17, count: 7, lean: 34, pitch: 64 })
    property var wallStage: wallStageDefaults
    property var hexStage: hexStageDefaults
    property var colStage: colStageDefaults
    property var wallStagePresets: []       // [{ name, stage }]
    property var hexStagePresets: []
    property var colStagePresets: []

    function stageOf(kind) { return kind === "hex" ? hexStage : kind === "col" ? colStage : wallStage }
    function stagePresetsOf(kind) { return kind === "hex" ? hexStagePresets : kind === "col" ? colStagePresets : wallStagePresets }
    function stageDefaultsOf(kind) { return kind === "hex" ? hexStageDefaults : kind === "col" ? colStageDefaults : wallStageDefaults }
    function _putStage(kind, m) {
        if (kind === "hex") hexStage = m
        else if (kind === "col") colStage = m
        else wallStage = m
        _stageSave.restart()
    }
    function _putPresets(kind, list) {
        if (kind === "hex") hexStagePresets = list
        else if (kind === "col") colStagePresets = list
        else wallStagePresets = list
        _stageSave.restart()
    }
    function setStage(kind, key, v) {
        var m = Object.assign({}, stageOf(kind))
        m[key] = v
        _putStage(kind, m)
    }
    function applyStage(kind, s) {
        _putStage(kind, Object.assign({}, stageDefaultsOf(kind), s))
    }
    function saveStagePreset(kind, name) {
        var list = stagePresetsOf(kind).filter(p => p.name !== name)
        list.push({ name: name, stage: Object.assign({}, stageOf(kind)) })
        _putPresets(kind, list)
    }
    function deleteStagePreset(kind, name) {
        _putPresets(kind, stagePresetsOf(kind).filter(p => p.name !== name))
    }

    // A slider drag changes it every frame: write once it settles
    property var _stageSave: Timer {
        interval: 400
        onTriggered: root._stageStore.setText(JSON.stringify({
            stage: root.wallStage, presets: root.wallStagePresets,
            hexStage: root.hexStage, hexPresets: root.hexStagePresets,
            colStage: root.colStage, colPresets: root.colStagePresets }))
    }
    property var _stageStore: FileView {
        path: Quickshell.env("HOME") + "/.cache/wallpaper-picker/stage.json"
        blockLoading: true
        printErrors: false                  // no file = flat stages
        onLoaded: {
            try {
                var j = JSON.parse(text())
                root.wallStage = Object.assign({}, root.wallStageDefaults, j.stage || {})
                root.wallStagePresets = Array.isArray(j.presets) ? j.presets : []
                root.hexStage = Object.assign({}, root.hexStageDefaults, j.hexStage || {})
                root.hexStagePresets = Array.isArray(j.hexPresets) ? j.hexPresets : []
                root.colStage = Object.assign({}, root.colStageDefaults, j.colStage || {})
                root.colStagePresets = Array.isArray(j.colPresets) ? j.colPresets : []
            } catch (e) {}
        }
    }

    // -- Filter state -------------------------------------
    // macro: "all" | "awww" | "wpe"
    property string macroFilter: "all"
    // sub: "" (none) | "image"| "gif" | "scene" | "video"
    property string subFilter: ""
    // color: "" (none) | "#hex"
    property string colorFilter: ""

    function resetFilters() {
        macroFilter = "all"
        subFilter = ""
        colorFilter = ""
    }

    function cycleMacro() {
        if (macroFilter === "all") macroFilter = "awww"
        else if (macroFilter === "awww") macroFilter = "wpe"
        else macroFilter = "all"
        subFilter = ""
    }

    function cycleSub() {
        if (macroFilter === "awww") {
            if (subFilter === "") subFilter = "image"
            else if (subFilter === "image") subFilter = "gif"
            else subFilter = ""
        } else if (macroFilter === "wpe") {
            if (subFilter === "") subFilter = "scene"
            else if (subFilter === "scene") subFilter = "video"
            else subFilter = ""
        }
    }

    // ── Desktop wallpaper rendering ──────────────────────────
    property var screenPaths:   ({})
    property var screenKind:    ({})        // {screen: "static" | "wpe" | "none"}

    function setScreenKind(screen, kind) {
        var k = Object.assign({}, screenKind)
        k[screen] = kind
        screenKind = k
    }

    function kindForScreen(screen) {
        return screenKind[screen] || "none"
    }


    property var _initProc: Process {
        command: ["bash", "-c",
            "shopt -s nullglob; " +
            "for f in $HOME/.cache/wallpaper-themer/current_*; do " +
            "  screen=$(basename \"$f\" | sed 's/^current_//'); " +
            "  path=$(cat \"$f\" 2>/dev/null); " +
            "  [ -z \"$path\" ] && continue; " +
            "  if [[ \"$path\" == */steamcmd-isolated/* ]]; then " +
            "    echo \"wpe|$screen|$path\"; " +
            "  else " +
            "    echo \"static|$screen|$path\"; " +
            "  fi; " +
            "done; " +
            "for pid in $(pgrep -x linux-wallpaperengine); do " +
            "  sn=$(tr '\\0' '\\n' </proc/$pid/cmdline 2>/dev/null | awk '/--screen-root/{getline;print;exit}'); " +
            "  [ -z \"$sn\" ] && continue; " +
            "  [ ! -f \"$HOME/.cache/wallpaper-themer/current_$sn\" ] && echo \"orphan|$sn|$pid\"; " +
            "done"]
        running: false
        stdout: SplitParser {
            onRead: line => {
                line = line.trim()
                if (line === "") return
                var parts = line.split("|")
                if (parts.length < 3) return
                var tag = parts[0], screen = parts[1], path = parts[2]
                if (tag === "wpe") {
                    root.setScreenKind(screen, "wpe")
                } else if (tag === "static") {
                    root.setScreenWallpaper(screen, path)
                    root.setScreenKind(screen, "static")
                } else if (tag === "orphan") {
                    Quickshell.execDetached(["kill", "-TERM", path])
                }
            }
        }
    }

    function setScreenWallpaper(screen, path) {
        var p = Object.assign({}, screenPaths)
        p[screen] = path || ""
        screenPaths = p
    }

    function pathForScreen(screen) {
        return screenPaths[screen] || ""
    }

    // ── Filter matching ─────────────────────────────────────
    function matchesFilter(entry) {
        // Macro
        if (macroFilter === "awww" && entry.source !== "awww") return false
        if (macroFilter === "wpe" && entry.source !== "wpe") return false
        // Sub
        if (subFilter !== "" && entry.type !== subFilter) return false
        // Color 
        if (colorFilter !== "" && !_colorMatches(entry.color, colorFilter)) return false
        return true
    }

    // ── Color matching (hue bucket) ──────────────────────────────────
    function _hexToHsl(hex) {
        hex = hex.replace("#", "")
        var r = parseInt(hex.substr(0, 2), 16) / 255
        var g = parseInt(hex.substr(2, 2), 16) / 255
        var b = parseInt(hex.substr(4, 2), 16) / 255
        var max = Math.max(r, g, b), min = Math.min(r, g, b)
        var h = 0, s = 0, l = (max + min) / 2
        if (max !== min) {
            var d = max - min
            s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
            if (max === r) h = ((g - b) / d + (g < b ? 6 : 0)) * 60
            else if (max === g) h = ((b - r) / d + 2) * 60
            else h = ((r - g) / d + 4) * 60
        }
        return { h: h, s: s * 100, l: l * 100 }
    }

    function _colorMatches(entryColor, filterColor) {
        var bucket = WC.colorBuckets[filterColor]
        if (!bucket) return true
        var hsl = _hexToHsl(entryColor)
        // Monochrome check
        if (bucket[0] === -1) return hsl.s < 15
        // Hue range check (non-monochrome only)
        if (hsl.s < 15) return false
        var h = hsl.h
        if (bucket[0] <= bucket[1]) return h >= bucket[0] && h < bucket[1]
        return h >= bucket[0] || h < bucket[1]      // wrap-around (red)
    }

    // ── Picker catalog pre-load ──────────────────────────────
    // Read catalog.jsonl ONCE at QS startup, parse all entries into a
    // JS array. WallpaperPicker.qml bulk-appends from this array at open,
    // so the carousel is populated in full before initCards() runs —
    // currentIndex matches originalWallpaper, prev/next are the real
    // neighbouring entries, no later batch-driven "reload" effect.
    property var  catalogEntries: []
    property bool catalogReady:   false

    // The picker rebuilds itself from this array every time it opens, and the
    // array is read from disk only at startup. A download or a deletion that
    // touched nothing but the picker's own model was therefore undone by the
    // next open: new wallpapers vanished, deleted ones came back. These keep
    // it current the moment something changes; reloadCatalog() later replaces
    // the placeholder fields with what the regenerated file has (thumbnail,
    // extracted colour).
    function addCatalogEntry(entry) {
        if (!entry || !entry.path) return
        var next = catalogEntries.filter(function (e) { return e.path !== entry.path })
        next.push(entry)
        catalogEntries = next
    }

    function removeCatalogEntry(path) {
        if (!path) return
        catalogEntries = catalogEntries.filter(function (e) { return e.path !== path })
    }

    function reloadCatalog() {
        catalogReady = false
        _catalogProc.running = false
        _catalogProc.running = true
    }

    property var _catalogProc: Process {
        command: ["bash", "-c", "$HOME/.config/quickshell/scripts/wallpaper-picker.sh catalog"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.split("\n")
                var entries = []
                for (var i = 0; i < lines.length; i++) {
                    var line = lines[i].trim()
                    if (line === "") continue
                    try { entries.push(JSON.parse(line)) }
                    catch (e) { /* skip malformed line */ }
                }
                root.catalogEntries = entries
                root.catalogReady = true
            }
        }
    }

    // ── Ensure toggle file exists before watcher starts ────────────────
    property string _lastToggleContent: ""

    readonly property real _startupMs: Date.now()

    Component.onCompleted: {
        var savedLayout = _layoutStore.text().trim().split(" ")
        if (layoutModes.indexOf(savedLayout[0]) >= 0) layoutMode = savedLayout[0]
        if (wallVariants.indexOf(savedLayout[1]) >= 0) wallVariant = savedLayout[1]
        if (hexCurves.indexOf(savedLayout[2]) >= 0) hexCurve = savedLayout[2]
        if (hexShapes.indexOf(savedLayout[3]) >= 0) hexShape = savedLayout[3]
        _writeOpen()
        _writeBarHold()
        _toggleInitProc.running = true
        _initProc.running = true
        _catalogProc.running = true
    }

    property var _toggleInitProc: Process {
        command: ["bash", "-c", "echo -n '' > /tmp/qs-wallpicker-toggle"]
        running: false
        onRunningChanged: {
            if (!running) {
                _toggleReader.reload()
                root._lastToggleContent = _toggleReader.text()
            }
        }
    }

    property var _toggleReader: FileView {
        path: "/tmp/qs-wallpicker-toggle"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            var content = text().trim()
            // The blanking above races the first read, and a crash restart
            // would reopen the picker from the toggle already handled:
            // payloads written before startup are stale
            var sentMs = Number(content.split("_")[1]) / 1e6
            if (content !== "" && content !== root._lastToggleContent && !(sentMs < root._startupMs)) {
                root._lastToggleContent = content
                root.togglePicker(content.split("_")[0])
            }
        }
    }
}