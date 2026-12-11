.pragma library
// Card hand geometry for the wallpaper picker, ported from skwd-wall
// (MIT, github.com/liixini/skwd-wall): frontend/scene/hand.rs and
// app/scene/core/hand_state.rs. Lengths are in design pixels (1440x900)
// and scaled by k; angles in degrees; y grows downwards like the screen.

var DESIGN_W = 1440
var DESIGN_H = 900
var ANCHOR_Y = 0.48             // camera origin, fraction of the stage height
var PERSPECTIVE_DROP = 0.018    // vanishing point a little below the origin
var PERSPECTIVE = 1700
var CARD_W = 309                // 5:7 like a poker card (432 * 5 / 7)
var CARD_H = 432
var COUNT = 5
var FAN = { spread: 210, angle: 12, roll: 8.5, arch: 20 }

var OUT_MS = 620
var IN_MS = 900
var CARD_STAGGER_MS = 40
var SELECT_MS = 420             // skwd's "standard" motion tier
var LIFT_MS = 200               // skwd's "fast" motion tier
// [opacity, duration multiplier] of the two trails behind a dealt card
var GHOSTS = [[0.46, 1.22], [0.26, 1.5]]

var TILT_X_DEG = 4.5
var TILT_Y_DEG = 6.0
var CROP_ZOOM = 1.10

// Bezier curves in QML's bezierCurve form
var EASE_DEAL_OUT = [0.62, 0.0, 0.86, 0.24, 1, 1]
var EASE_DEAL_IN = [0.16, 1.06, 0.28, 1.0, 1, 1]
var EASE_SELECT = [0.22, 1.0, 0.36, 1.0, 1, 1]

// skwd's order (HandMove::ALL); the picker deals them in turn
var MOVES = ["corkscrew", "cascade", "shuffle", "ribbon", "spiral"]

// Ribbon move: every card cut into strips that fly off hinged
var RIBBONS = 6
var RIBBON_CARD_STAGGER_MS = 26
var RIBBON_STAGGER_MS = 34
var EASE_RIBBON_OUT = [0.42, 0.0, 0.7, 0.2, 1, 1]
var EASE_RIBBON_IN = [0.2, 0.92, 0.26, 1.0, 1, 1]

// Reveal: the hand turns into slats showing the current wallpaper whole
var REVEAL_TURN_MS = 440
var REVEAL_STAGGER_MS = 55
var REVEAL_GAP = 8
var REVEAL_GHOSTS = [[50, 0.42, 0.35], [100, 0.24, 0.65]]   // [lag ms, opacity, blur]
var THUMB_ASPECT = 16 / 9
var TALL_ASPECT = 9 / 16
var ROW_FIT = 0.92
var BAND_FIT = 0.95      // skwd fits 0.78 of the window; here the band between the bars
var EASE_REVEAL_TRAVEL = [0.3, 0.0, 0.25, 1.08, 1, 1]
var EASE_REVEAL_TURN = [0.36, 0.0, 0.2, 1.24, 1, 1]

var _free = (function () {
    var l = Math.sqrt(0.4 * 0.4 + 1 + 0.3 * 0.3)
    return [0.4 / l, 1 / l, 0.3 / l]
})()

function stageScale(vw, vh) {
    return Math.max(0.2, Math.min(vh / DESIGN_H, vw / DESIGN_W))
}

// Rotations apply as free axis, Y, X, Z. skwd keeps an order per pose; this one
// matches every pose but Shuffle (Z then Y), which differs only mid-flight.
function pose(x, y, z, ry, rx, rz, rf, s) {
    return { x: x, y: y, z: z, ry: ry, rx: rx, rz: rz, rf: rf, s: s }
}

function slotN(slot, len) {
    return slot - (Math.max(1, len) - 1) / 2
}

// Fan position of a slot once the selected card has left the fan
function fanSlot(slot, len, excluded) {
    if (excluded >= 0 && excluded !== slot && len > 1) {
        var j = slot > excluded ? slot - 1 : slot
        return j - (len - 2) / 2
    }
    return slot - (Math.max(1, len) - 1) / 2
}

function fanPose(n, k, push, lift, zback, s) {
    return pose(n * FAN.spread * k * push,
                Math.pow(Math.abs(n), 1.7) * FAN.arch * k + lift,
                -Math.abs(n) * 55 * k + zback,
                n * -FAN.angle, 0, n * FAN.roll, 0, s)
}

function selPose(k) {
    return pose(0, -40 * k, 170 * k, 0, 0, 0, 0, 1.02)
}

// Where a card flies on a deal: s = 1 leaving, s = -1 arriving
function movePose(mv, n, s, k) {
    switch (mv) {
    case "corkscrew":
        return pose(n * 95 * k, s * -780 * k, s * 560 * k,
                    s * (940 + n * 90), 0, s * (210 + n * 55), 0, 0.08)
    case "shuffle":
        return pose((s * 1010 + n * 130) * k, s * n * 70 * k, n * 110 * k,
                    s * 200, 0, s * (72 + n * 26), 0, 0.7)
    case "cascade":
        return pose(n * 150 * k, s * 720 * k, s * 260 * k,
                    0, s * -64, n * 8.5, 0, 0.44)
    case "ribbon":
        // The card barely moves, its strips fly (skwd: 138 on a 126 spread)
        return pose(n * FAN.spread * 138 / 126 * k, s * -34 * k, s * 40 * k,
                    0, 0, n * 8.5, 0, 1.04)
    default: // spiral
        var a = 1.15 * n + 0.5
        return pose(Math.cos(a) * 520 * s * k, Math.sin(a) * 430 * s * k, -560 * k,
                    0, 0, 0, s * (520 + n * 120), 0.24)
    }
}

// Where strip r of a card flies on a ribbon deal, about its own middle:
// odd and even strips to opposite sides, hinged about their long axis
function ribbonPose(r, s, k) {
    var d = r % 2 === 1 ? s : -s
    return pose(d * (420 + r * 64) * k, 0, (90 + r * 26) * k,
                0, d * (72 + r * 8), d * 9, 0, 0.92)
}

// ── Flip (skwd ribbon flip + twist) ───────────────────────
var EASE_FLIP_LIFT = [0.38, 0.02, 0.28, 1.0, 1, 1]
var EASE_FLIP_LAND = [0.2, 1.12, 0.3, 1.0, 1, 1]
var EASE_FLIP_CLOSE = [0.2, 1.14, 0.3, 1.0, 1, 1]
var EASE_TWIST = [0.34, 1.36, 0.32, 1.0, 1, 1]
var TWIST_MS = 900
var FLIP_LIFT_MS = 500
var FLIP_CLOSE_LIFT_MS = 520

// Strip r of nr at a flip stage: 1 lifted, 2 turned over, 3 lifted back,
// 4 home (a full turn), 0 at rest. Hinged about its long side.
function flipPose(stage, r, nr, dir, k) {
    var mid = (nr - 1) / 2, tail = nr - 1 - r
    switch (stage) {
    case 1: return pose((r - mid) * 34 * k, dir * (84 + r * 7) * k, (120 + r * 22) * k,
                        dir * 44, dir * 104, dir * 17, 0, 1)
    case 2: return pose(0, 0, 0, 0, dir * 180, 0, 0, 1)
    case 3: return pose((mid - r) * 34 * k, -dir * (92 + tail * 7) * k, (150 + tail * 20) * k,
                        -dir * 54, dir * 258, -dir * 21, 0, 1)
    case 4: return pose(0, 0, 0, 0, dir * 360, 0, 0, 1)
    default: return pose(0, 0, 0, 0, 0, 0, 0, 1)
    }
}

// skwd FLIP_OPEN / FLIP_CLOSE: [ms, stagger] for the lift and the landing
function flipTiming(r, nr, closing) {
    var tail = nr - 1 - r
    if (closing)
        return { liftDelay: tail * 46, liftMs: 490, landAt: FLIP_CLOSE_LIFT_MS + r * 48, landMs: 680 }
    return { liftDelay: r * 44, liftMs: 470, landAt: FLIP_LIFT_MS + tail * 46, landMs: 640 }
}

// The card itself twists while its strips turn: [ry, z, scale] by stage.
// skwd leaves a turned card at -13 degrees; here it settles square (stage 2)
// and only the hand rig tilts it.
var TWIST = [[0, 0, 1], [-26, 70, 1.05], [0, 120, 1.06], [27, 84, 1.05]]
function twisted(p, stage, k) {
    var t = TWIST[stage]
    return pose(p.x, p.y, p.z + t[1] * k, p.ry + t[0], p.rx, p.rz, p.rf, p.s * t[2])
}

// Which way a matrix shows a w x h item: > 0 its front, < 0 its back
function facing(m, w, h) {
    function at(x, y) {
        var q = m[12] * x + m[13] * y + m[15]
        return [(m[0] * x + m[1] * y + m[3]) / q, (m[4] * x + m[5] * y + m[7]) / q]
    }
    var a = at(0, 0), b = at(w, 0), c = at(0, h)
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
}

// ── Reveal ────────────────────────────────────────────────
// Frame the slats fill: 16:9 for a row, 9:16 for a column (tall images)
function revealFrame(vw, bandH, tall) {
    var aspect = tall ? TALL_ASPECT : THUMB_ASPECT
    var w = Math.min(vw * ROW_FIT, bandH * BAND_FIT * aspect)
    return [w, w / aspect]
}

// Half size of one slat in its own frame [along, across]: in a column the
// slat is laid on its side (rotated -90) so "along" is its height on screen
function slatHalf(len, frame, gap, tall) {
    len = Math.max(1, len)
    if (tall) return [(frame[1] - (len - 1) * gap) / len / 2, frame[0] / 2]
    return [(frame[0] - (len - 1) * gap) / len / 2, frame[1] / 2]
}

function rowPose(n, slatW, gap) { return pose(n * (slatW + gap), 0, 0, 0, 0, 0, 0, 1) }
function columnPose(n, slatH, gap) { return pose(0, n * (slatH + gap), 0, 0, 0, -90, 0, 1) }

function revealT(ms, order) {
    return Math.max(0, Math.min(1, (ms - order * REVEAL_STAGGER_MS) / REVEAL_TURN_MS))
}
function revealEnd(len) { return Math.max(0, len - 1) * REVEAL_STAGGER_MS + REVEAL_TURN_MS }
function revealOrder(slot, len, turns) { return turns % 2 === 0 ? slot : Math.max(0, len - 1 - slot) }
function revealDir(slot, turns) { return (slot + turns) % 2 === 0 ? 1 : -1 }
// Which side faces the viewer: 0 the front, 1 the back
function revealFace(turns, e) {
    var angle = 180 * (turns + Math.max(0, Math.min(1, e)))
    return Math.floor((angle + 90) / 180) % 2
}

// The turn itself: half a revolution about Y, lifted and wobbling mid-way
function slatTurn(t, dir, k) {
    t = Math.max(0, Math.min(1, t))
    var e = bez(EASE_REVEAL_TURN, t)
    var s = Math.sin(t * Math.PI)
    return { e: e, pose: pose(0, -46 * k * s, 150 * k * s,
                              dir * 180 * e, dir * -14 * s, dir * 9 * s, 0, 1 + 0.07 * s) }
}

function mixPose(a, b, u) {
    function l(x, y) { return x + (y - x) * u }
    return pose(l(a.x, b.x), l(a.y, b.y), l(a.z, b.z), l(a.ry, b.ry), l(a.rx, b.rx),
                l(a.rz, b.rz), l(a.rf, b.rf), l(a.s, b.s))
}

// CSS-style cubic bezier [x1, y1, x2, y2] at x, solved by bisection
function bez(c, x) {
    if (x <= 0) return 0
    if (x >= 1) return 1
    function b(p1, p2, t) { var u = 1 - t; return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t }
    var lo = 0, hi = 1, t = x
    for (var i = 0; i < 24; i++) {
        t = (lo + hi) / 2
        if (b(c[0], c[2], t) < x) lo = t; else hi = t
    }
    return b(c[1], c[3], t)
}

function handWindow(current, count, size) {
    if (count <= size) return 0
    return Math.min(Math.floor(current / size) * size, count - size)
}

function handLen(offset, count, size) {
    return Math.max(0, Math.min(size, count - offset))
}

// Pointer position -> hand rig rotation [about X, about Y]
function tiltTarget(x, y, vw, vh) {
    return [-((y / Math.max(1, vh)) - 0.5) * TILT_X_DEG,
            ((x / Math.max(1, vw)) - 0.5) * TILT_Y_DEG]
}

// Image shift inside a card from the rig, in pixels
function rigShift(rigX, rigY, k) {
    return [Math.max(-1, Math.min(1, rigY / 4)) * 40 * k,
            Math.max(-1, Math.min(1, -rigX / 3)) * 30 * k]
}

// ── 4x4 row-major helpers ─────────────────────────────────
function _mul(a, b) {
    var r = new Array(16)
    for (var i = 0; i < 4; i++)
        for (var j = 0; j < 4; j++) {
            var s = 0
            for (var q = 0; q < 4; q++) s += a[i * 4 + q] * b[q * 4 + j]
            r[i * 4 + j] = s
        }
    return r
}
function _t(x, y, z) { return [1,0,0,x, 0,1,0,y, 0,0,1,z, 0,0,0,1] }
function _rx(d) { var c = Math.cos(d * Math.PI / 180), s = Math.sin(d * Math.PI / 180); return [1,0,0,0, 0,c,-s,0, 0,s,c,0, 0,0,0,1] }
function _ry(d) { var c = Math.cos(d * Math.PI / 180), s = Math.sin(d * Math.PI / 180); return [c,0,s,0, 0,1,0,0, -s,0,c,0, 0,0,0,1] }
function _rz(d) { var c = Math.cos(d * Math.PI / 180), s = Math.sin(d * Math.PI / 180); return [c,-s,0,0, s,c,0,0, 0,0,1,0, 0,0,0,1] }
function _raxis(a, d) {
    var c = Math.cos(d * Math.PI / 180), s = Math.sin(d * Math.PI / 180), t = 1 - c
    var x = a[0], y = a[1], z = a[2]
    return [t*x*x + c,   t*x*y - s*z, t*x*z + s*y, 0,
            t*x*y + s*z, t*y*y + c,   t*y*z - s*x, 0,
            t*x*z - s*y, t*y*z + s*x, t*z*z + c,   0,
            0, 0, 0, 1]
}

// Item-local matrix placing a w x h item (centred on its own middle) at pose p,
// under the hand rig, seen by skwd's camera at (camX, camY) with focal d.
// Row-major 16 numbers; the z row is flattened like common/Tilt.qml, or what
// turns out of the renderer's depth range gets clipped.
function matrix(p, w, h, camX, camY, d, shiftY, rigX, rigY) {
    return _project(_pose(p, _t(-w / 2, -h / 2, 0)), camX, camY, d, shiftY, rigX, rigY)
}

// Strip r of nr of a card (cardH tall) at pose cardP, flying at stripP about
// the strip's own middle; the strip item is w x stripH
function ribbonMatrix(cardP, stripP, w, cardH, stripH, r, nr, camX, camY, d, shiftY, rigX, rigY) {
    var mid = (r + 0.5) * cardH / nr - cardH / 2
    var m = _pose(stripP, _t(-w / 2, -stripH / 2, 0))
    m = _mul(_t(0, mid, 0), m)
    return _project(_pose(cardP, m), camX, camY, d, shiftY, rigX, rigY)
}

// A reveal slat: laid out at layoutP, turned by turnP on top of the half
// turns already done (baseY). mirror shows its back the right way round.
function slatMatrix(layoutP, turnP, baseY, mirror, w, h, camX, camY, d, shiftY, rigX, rigY) {
    var m = _t(-w / 2, -h / 2, 0)
    if (mirror) m = _mul([-1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1], m)
    m = _pose(turnP, m)
    if (baseY) m = _mul(_ry(baseY), m)
    return _project(_pose(layoutP, m), camX, camY, d, shiftY, rigX, rigY)
}

// Pose p applied after m: scale, Z, X, Y, free axis, then the translation
function _pose(p, m) {
    if (Math.abs(p.s - 1) > 1e-6) m = _mul([p.s,0,0,0, 0,p.s,0,0, 0,0,p.s,0, 0,0,0,1], m)
    if (p.rz) m = _mul(_rz(p.rz), m)
    if (p.rx) m = _mul(_rx(p.rx), m)
    if (p.ry) m = _mul(_ry(p.ry), m)
    if (p.rf) m = _mul(_raxis(_free, p.rf), m)
    return _mul(_t(p.x, p.y, p.z), m)
}

// Hand rig, then skwd's camera; flattens the z row
function _project(m, camX, camY, d, shiftY, rigX, rigY) {
    if (rigY) m = _mul(_ry(rigY), m)
    if (rigX) m = _mul(_rx(rigX), m)
    m = _mul(_t(0, -shiftY, 0), m)
    m = _mul([1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,-1 / d,1], m)
    m = _mul(_t(camX, camY + shiftY, 0), m)
    m[8] = 0; m[9] = 0; m[10] = 0; m[11] = 0
    return m
}
