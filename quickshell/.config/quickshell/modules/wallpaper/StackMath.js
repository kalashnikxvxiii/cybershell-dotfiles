.pragma library
// Collection's crate, after skwd-wall's view_collection (MIT,
// github.com/liixini/skwd-wall): cards standing one behind the other,
// leaning back, all seen by one camera from above. World axes: x right,
// y down, z away from the viewer; the middle card's centre is the origin.

// The camera looks down by pitch degrees from distance f (its focal length
// too, so the origin keeps its size)
function camera(pitch, f) {
    var p = pitch * Math.PI / 180
    return { s: Math.sin(p), c: Math.cos(p), f: f }
}

// A world point on screen, relative to where the origin lands
function project(cam, x, y, z) {
    var zc = y * cam.s + z * cam.c + cam.f
    var k = cam.f / Math.max(1, zc)
    return [x * k, (y * cam.c - z * cam.s) * k]
}

// The card d places in front of the middle one (negative: behind), side s,
// leaning back by lean degrees, gap apart on the crate's floor, thickness t;
// lifted straight up by lift and turned in its own plane by roll degrees
// about its centre; tip degrees more tip it about its bottom edge (falling).
// quad: its face [tl, tr, br, bl]; edge: its top edge's thickness [front
// tl, front tr, back tr, back tl]. Relative to the origin.
function slot(cam, s, lean, d, gap, t, lift, roll, tip) {
    var a0 = lean * Math.PI / 180
    var yb = s / 2 * Math.cos(a0) - (lift || 0)   // the floor: the middle card is centred on the origin
    var zb = -s / 2 * Math.sin(a0) - d * gap
    var a = a0 + (tip || 0) * Math.PI / 180, ca = Math.cos(a), sa = Math.sin(a)
    var r = (roll || 0) * Math.PI / 180, cr = Math.cos(r), sr = Math.sin(r)
    var h = s / 2
    var ny = sa * t, nz = ca * t            // to the back face
    // (u, v): across the card and up it from its centre; up is (0, -ca, sa)
    function at(u, v, back) {
        var ru = u * cr - v * sr, rv = u * sr + v * cr + h
        return project(cam, ru, yb - rv * ca + (back ? ny : 0), zb + rv * sa + (back ? nz : 0))
    }
    var tl = at(-h, h), tr = at(h, h)
    return {
        quad: [tl, tr, at(h, -h), at(-h, -h)],
        edge: [tl, tr, at(h, h, true), at(-h, h, true)]
    }
}

// The lean at which the card at slot d is seen edge on, its face's plane
// through the eye: tipped further forward it would show its back
function edgeOnLean(cam, s, lean, d, gap, lift) {
    var a0 = lean * Math.PI / 180
    var yb = s / 2 * Math.cos(a0) - (lift || 0)
    var zb = -s / 2 * Math.sin(a0) - d * gap
    var dy = -cam.f * cam.s - yb, dz = -cam.f * cam.c - zb
    return Math.atan(-dz / dy) * 180 / Math.PI
}

// Scale k (never up) and shift that fit the points of quads into the box
// (x0, y0, x1, y1), centred: p -> [tx + k x, ty + k y]
function fit(quads, x0, y0, x1, y1) {
    var a = Infinity, b = Infinity, c = -Infinity, d = -Infinity
    for (var i = 0; i < quads.length; i++)
        for (var j = 0; j < quads[i].length; j++) {
            var p = quads[i][j]
            a = Math.min(a, p[0]); b = Math.min(b, p[1]); c = Math.max(c, p[0]); d = Math.max(d, p[1])
        }
    if (a === Infinity) return { k: 1, tx: (x0 + x1) / 2, ty: (y0 + y1) / 2 }
    var k = Math.min(1, (x1 - x0) / Math.max(1, c - a), (y1 - y0) / Math.max(1, d - b))
    return { k: k, tx: (x0 + x1) / 2 - k * (a + c) / 2, ty: (y0 + y1) / 2 - k * (b + d) / 2 }
}
function place(f, pts) {
    return pts.map(p => [f.tx + f.k * p[0], f.ty + f.k * p[1]])
}

// The 3x3 projective map of the rectangle (x, y, w, h) onto quad
// [tl, tr, br, bl] (Heckbert's square to quad), row-major
function rectToQuad3(x, y, w, h, q) {
    var x0 = q[0][0], y0 = q[0][1], x1 = q[1][0], y1 = q[1][1]
    var x2 = q[2][0], y2 = q[2][1], x3 = q[3][0], y3 = q[3][1]
    var dx3 = x0 - x1 + x2 - x3, dy3 = y0 - y1 + y2 - y3
    var a, b, c, d, e, f, g = 0, k = 0
    if (Math.abs(dx3) < 1e-9 && Math.abs(dy3) < 1e-9) {
        a = x1 - x0; b = x2 - x1; c = x0
        d = y1 - y0; e = y2 - y1; f = y0
    } else {
        var dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2
        var den = dx1 * dy2 - dx2 * dy1 || 1e-9
        g = (dx3 * dy2 - dx2 * dy3) / den
        k = (dx1 * dy3 - dx3 * dy1) / den
        a = x1 - x0 + g * x1; b = x3 - x0 + k * x3; c = x0
        d = y1 - y0 + g * y1; e = y3 - y0 + k * y3; f = y0
    }
    // then (u, v) = ((X - x) / w, (Y - y) / h)
    var iw = 1 / Math.max(1e-6, w), ih = 1 / Math.max(1e-6, h)
    return [a * iw, b * ih, c - a * x * iw - b * y * ih,
            d * iw, e * ih, f - d * x * iw - e * y * ih,
            g * iw, k * ih, 1 - g * x * iw - k * y * ih]
}

function inv3(m) {
    var A = m[4] * m[8] - m[5] * m[7], B = m[5] * m[6] - m[3] * m[8], C = m[3] * m[7] - m[4] * m[6]
    var det = m[0] * A + m[1] * B + m[2] * C || 1e-9
    return [A / det, (m[2] * m[7] - m[1] * m[8]) / det, (m[1] * m[5] - m[2] * m[4]) / det,
            B / det, (m[0] * m[8] - m[2] * m[6]) / det, (m[2] * m[3] - m[0] * m[5]) / det,
            C / det, (m[1] * m[6] - m[0] * m[7]) / det, (m[0] * m[4] - m[1] * m[3]) / det]
}

function mul3(p, q) {
    var r = []
    for (var i = 0; i < 3; i++)
        for (var j = 0; j < 3; j++)
            r.push(p[i * 3] * q[j] + p[i * 3 + 1] * q[3 + j] + p[i * 3 + 2] * q[6 + j])
    return r
}

// As a QML matrix4x4's 16 numbers, z flattened like the hand's matrix
function to4(m) {
    return [m[0], m[1], 0, m[2],
            m[3], m[4], 0, m[5],
            0, 0, 0, 0,
            m[6], m[7], 0, m[8]]
}
