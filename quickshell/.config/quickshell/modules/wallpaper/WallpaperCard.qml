import "../../common/Colors.js" as CP
import "HandMath.js" as HM
import "StackMath.js" as SM
import "../../common"
import QtQuick.Effects
import QtQuick.Shapes
import QtQuick
import QtMultimedia
import Quickshell.Io
import CyberGraphics
import WpePreview 1.0

Item {
    id: root

    required property string    videoFile
    required property string    source
    required property string    thumb
    required property string    title
    required property string    color
    required property string    path
    required property string    type
    required property int       index

    property string searchPreviewThumb: ""
    property string searchPreviewUrl:   ""
    property string resolution:         ""
    property color  _borderColor:       Theme.cyan
    property bool   videoPlaying:       false
    property bool   animEnabled:        false
    property bool   _glitching:         false
    property bool   isFavorite:         false
    property bool   isCurrent:          false
    property bool   isVisible:          true
    property bool   viewSearchFocused:  false
    property real   videoVolume:        0.5
    // Held by the Card hand's reveal, which plays the wallpaper in its slats
    property bool   mediaHeld:          false
    property string fileSize:           ""
    property bool   inPlaylist:         false
    property bool   isHidden:           false
    property var    tags:               []
    property var    autoTags:           []

    // ── Card back (CardBack.qml) ─────────────────────────────────
    // flipped is the face the picker wants. Off the hand the card turns
    // about its upright axis; in the hand the picker turns it as strips
    // (HandRibbons) and only switches the face here once they land.
    property bool flipped: false
    property real flip: flipped ? 1 : 0
    Behavior on flip {
        enabled: !root.handEnabled
        NumberAnimation { duration: 560; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 1.12, 0.3, 1.0, 1, 1] }
    }
    readonly property bool backShown: flip > 0.5
    // Seen from behind off the hand: the back is drawn mirrored to read right
    readonly property bool _backMirrored: backShown && !handEnabled
    signal backAction(string name)
    // Also off while the back faces the viewer: nobody sees it play
    readonly property bool _mediaLive: videoPlaying && !mediaHeld && !backShown
    property int    viewCurrentIndex:   0

    // When the search preview overlay is shown over this (current) card, blank
    // the card's wallpaper so it doesn't bleed through at reduced picker opacity.
    readonly property bool _hideForSearchOverlay: isCurrent && viewSearchFocused

    function startVideo() {
        videoPlaying = true
    }

    Timer {
        id: videoDelayTimer
        interval: 2500
        repeat: false
        onTriggered: root.videoPlaying = true
    }

    Timer {
        id: volumeFixTimer
        interval: 500
        repeat: false
        onTriggered: {
            volumeFixProc.command = ["bash", "-c",
                "wpctl status 2>/dev/null | awk 'quickshell/{id=$1; sub(/\\.$/,\"\",id)} END{if(id) system(\"wpctl set-volume \" id \" " + root.videoVolume.toFixed(2) + "\")}'"
            ]
            volumeFixProc.running = true
        }
    }

    Process {
        id: volumeFixProc
        command: ["true"]
        running: false
    }

    // Default to 9999 ("far") so newly-instantiated cards don't immediately
    // queue an Image decode at picker open. updateCards() assigns the actual
    // distance for cards inside the visible window.
    property int distFromCurrent: 9999

    // Card is "in or near viewport". Used to gate Image source loading.
    // Must be >= carousel.preloadRange so preload-only cards (positioned
    // off-screen by updateCards) actually trigger the image load.
    readonly property bool inBuffer: distFromCurrent <= 25

    // Latch: once the card enters the buffer, keep the Image source set
    // for the rest of the picker session. Prevents the visible "reload"
    // effect when a card scrolls out then back in.
    property bool _hasLoadedOnce: false
    onInBufferChanged: if (inBuffer) _hasLoadedOnce = true
    readonly property bool _shouldLoadImage: inBuffer || _hasLoadedOnce

    // Glitch shader time — kept on root so revealAnim can target it even
    // when the actual ShaderEffect lives inside a lazy Loader.
    property real _glitchITime: 0

    // ── Dimensions set imperatively by carousel ─────────────────
    property real cardWidth:        0
    property real cardHeight:       0
    // Set by the picker layouts (WallpaperState.layoutMode); neutral for slices
    property real cardOpacity:      1
    property bool parallaxEnabled:  false
    property real parallax:         0       // -1..1: image pan inside the card
    // The current card shows the whole image over a blurred copy, except in
    // layouts whose tall cards would shrink it to a strip: there it stays cropped
    readonly property bool _fitCurrent: isCurrent && !parallaxEnabled
    Behavior on cardOpacity { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
    // Driven by navigation and by the pointer: short enough to follow the mouse
    Behavior on parallax { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

    // ── Card hand (HandMath.js) ──────────────────────────────────
    // Pose, camera and rig are set by the picker; the card turns them into
    // its own perspective matrix. Pose changes animate with poseMs/poseCurve,
    // which the picker sets per move (select, deal out, deal in).
    property bool handEnabled:  false
    property real hx: 0
    property real hy: 0
    property real hz: 0
    property real hrx: 0
    property real hry: 0
    property real hrz: 0
    property real hrf: 0
    property real hs: 1
    property int  poseMs: HM.SELECT_MS
    property var  poseCurve: HM.EASE_SELECT
    property real handK: 1
    property real camX: 0
    property real camY: 0
    property real camD: 1700
    property real camShiftY: 0
    property real rigX: 0
    property real rigY: 0
    property bool handHoverable: false     // off while dealing
    property real _handN: 0                // slot offset from the middle of the hand
    property real parallaxY: 0
    property real parallaxZoom: 1.6

    Behavior on hx  { enabled: root.animEnabled; NumberAnimation { duration: root.poseMs; easing.type: Easing.BezierSpline; easing.bezierCurve: root.poseCurve } }
    Behavior on hy  { enabled: root.animEnabled; NumberAnimation { duration: root.poseMs; easing.type: Easing.BezierSpline; easing.bezierCurve: root.poseCurve } }
    Behavior on hz  { enabled: root.animEnabled; NumberAnimation { duration: root.poseMs; easing.type: Easing.BezierSpline; easing.bezierCurve: root.poseCurve } }
    Behavior on hrx { enabled: root.animEnabled; NumberAnimation { duration: root.poseMs; easing.type: Easing.BezierSpline; easing.bezierCurve: root.poseCurve } }
    Behavior on hry { enabled: root.animEnabled; NumberAnimation { duration: root.poseMs; easing.type: Easing.BezierSpline; easing.bezierCurve: root.poseCurve } }
    Behavior on hrz { enabled: root.animEnabled; NumberAnimation { duration: root.poseMs; easing.type: Easing.BezierSpline; easing.bezierCurve: root.poseCurve } }
    Behavior on hrf { enabled: root.animEnabled; NumberAnimation { duration: root.poseMs; easing.type: Easing.BezierSpline; easing.bezierCurve: root.poseCurve } }
    Behavior on hs  { enabled: root.animEnabled; NumberAnimation { duration: root.poseMs; easing.type: Easing.BezierSpline; easing.bezierCurve: root.poseCurve } }

    // Card hand deals fade a card on their own clock: an animation writes
    // cardOpacity past its Behavior, which would lag behind
    SequentialAnimation {
        id: handFadeAnim
        property real to: 1
        property int pause: 0
        property int ms: 0
        PauseAnimation { duration: handFadeAnim.pause }
        NumberAnimation { target: root; property: "cardOpacity"; to: handFadeAnim.to; duration: handFadeAnim.ms; easing.type: Easing.InOutQuad }
    }
    function handFade(to, pause, ms) {
        handFadeAnim.stop()
        handFadeAnim.to = to
        handFadeAnim.pause = pause
        handFadeAnim.ms = ms
        handFadeAnim.start()
    }
    function handFadeStop() { handFadeAnim.stop() }

    // Hover lift of the cards still in the fan (skwd: -24 px, +6 %)
    property real _lift: handEnabled && handHoverable && !isCurrent && handHover.hovered ? 1 : 0
    Behavior on _lift { NumberAnimation { duration: HM.LIFT_MS; easing.type: Easing.OutCubic } }

    readonly property matrix4x4 _handMatrix: {
        if (!handEnabled) return Qt.matrix4x4()
        var p = HM.pose(hx, hy - 24 * handK * _lift, hz, hry, hrx, hrz, hrf, hs * (1 + 0.06 * _lift))
        var m = HM.matrix(p, width, height, camX, camY, camD, camShiftY, rigX, rigY)
        return Qt.matrix4x4(m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7],
                            m[8], m[9], m[10], m[11], m[12], m[13], m[14], m[15])
    }
    // The turn about the card's upright axis, in perspective, lifted a
    // little mid-way; z is flattened like the hand's matrix
    readonly property matrix4x4 _flipMatrix: {
        if (flip === 0) return Qt.matrix4x4()
        var a = flip * Math.PI, c = Math.cos(a), s = Math.sin(a)
        var k = 1 + 0.06 * Math.sin(a), d = 1800
        var cx = width / 2, cy = height / 2
        // T(cx,cy) * P(d) * S(k) * Ry(a) * T(-cx,-cy), z row zeroed
        var w0 = s * k / d          // w picks up -z/d; z = -s*k*(x - cx)
        return Qt.matrix4x4(c * k + cx * w0, 0, 0, -cx * c * k - cx * cx * w0 + cx,
                            cy * w0, k, 0, -cy * k - cy * cx * w0 + cy,
                            0, 0, 0, 0,
                            w0, 0, 0, 1 - cx * w0)
    }
    // Geometric: the local linear map of its curve at the card ([a b; c d]
    // about the card's centre), so neighbours' edges keep meeting
    property real wa: 1
    property real wb: 0
    property real wc: 0
    property real wd: 1
    Behavior on wa { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    Behavior on wb { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    Behavior on wc { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    Behavior on wd { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    readonly property matrix4x4 _warpMatrix: {
        var cx = width / 2, cy = height / 2
        return Qt.matrix4x4(wa, wb, 0, cx - wa * cx - wb * cy,
                            wc, wd, 0, cy - wc * cx - wd * cy,
                            0, 0, 1, 0,
                            0, 0, 0, 1)
    }
    // Collection (StackMath.js). In the crate the card has a pose (cDist,
    // cLift, cRoll, cFall) in the crate's 3D, animated, so that it moves,
    // rises and falls along real arcs; out of it (lifted) it is drawn onto
    // the quad q (tl, tr, br, bl, in the parent's coordinates). stackZ,
    // when set, is its place in the stack's drawing order; shade darkens
    // the cards further back and shadeLow is the shadow of the one in front.
    property bool quadOn: false
    property bool poseOn: false
    property var crate: null      // { key, pitch, f, s, lean, gap, t, F: fit }
    property real stackZ: -1
    property real shade: 0
    property real shadeLow: 0
    property real qx0: 0
    property real qy0: 0
    property real qx1: 0
    property real qy1: 0
    property real qx2: 0
    property real qy2: 0
    property real qx3: 0
    property real qy3: 0
    property real cDist: 0
    property real cLift: 0
    property real cRoll: 0
    property real cFall: 0
    Behavior on qx0 { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on qy0 { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on qx1 { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on qy1 { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on qx2 { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on qy2 { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on qx3 { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on qy3 { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on cDist { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on cLift { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on cRoll { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on cFall { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: root.quadMs; easing.type: Easing.OutCubic } }
    Behavior on shade { enabled: root.animEnabled; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    Behavior on shadeLow { enabled: root.animEnabled; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    // The pirouette on the way out of the stack: a full turn about the
    // upright axis while the quad travels (quadMs: its pace)
    property real spin: 0
    property int quadMs: 360
    readonly property bool _spinAway: spin > 0.25 && spin < 0.75
    NumberAnimation {
        id: spinAnim
        target: root; property: "spin"
        from: 0; to: 1; duration: 820
        easing.type: Easing.InOutCubic
        onFinished: { root.spin = 0; root.quadMs = 360 }
    }
    function pirouette() {
        quadMs = 820
        spinAnim.restart()
    }
    function stopPirouette() {
        spinAnim.stop()
        spin = 0
        quadMs = 360
    }
    readonly property matrix4x4 _spinMatrix: {
        if (spin === 0) return Qt.matrix4x4()
        var a = spin * 2 * Math.PI, c = Math.cos(a), s = Math.sin(a)
        var k = 1 + 0.1 * Math.sin(spin * Math.PI), d = 1800
        var cx = width / 2, cy = height / 2
        var w0 = s * k / d          // as _flipMatrix
        return Qt.matrix4x4(c * k + cx * w0, 0, 0, -cx * c * k - cx * cx * w0 + cx,
                            cy * w0, k, 0, -cy * k - cy * cx * w0 + cy,
                            0, 0, 0, 0,
                            w0, 0, 0, 1 - cx * w0)
    }
    // The crate pose on screen. cFall < 0 tips the card back onto its
    // back about its bottom edge; > 0 forward, until it is nearly edge on
    // (further it would show its back and swing at the eye)
    readonly property var _pose: {
        if (!quadOn || !poseOn || !crate) return null
        var C = crate, f = cFall, cam = SM.camera(C.pitch, C.f)
        var tip = f > 0 ? f * (Math.min(C.lean, SM.edgeOnLean(cam, C.s, C.lean, cDist, C.gap, cLift) + 6) - C.lean)
                        : -f * (88 - C.lean)
        var sl = SM.slot(cam, C.s, C.lean, cDist, C.gap, C.t, cLift, cRoll, tip)
        var e = SM.place(C.F, sl.edge)
        // Far back the top edge is seen almost side on: keep it readable
        e[2][1] = Math.min(e[2][1], e[1][1] - 3)
        e[3][1] = Math.min(e[3][1], e[0][1] - 3)
        return { quad: SM.place(C.F, sl.quad), edge: e }
    }
    readonly property var _finalQuad: _pose ? _pose.quad : [[qx0, qy0], [qx1, qy1], [qx2, qy2], [qx3, qy3]]
    // A card falls first and fades at the end of it; a rising one shows
    // at once (badges included: every layer of the card takes this)
    readonly property real _poseAlpha: poseOn ? 1 - Math.pow(Math.abs(cFall), 4) : 1
    function _setRect(q, animate) {
        var was = animEnabled
        if (!animate) animEnabled = false
        qx0 = q[0][0]; qy0 = q[0][1]; qx1 = q[1][0]; qy1 = q[1][1]
        qx2 = q[2][0]; qy2 = q[2][1]; qx3 = q[3][0]; qy3 = q[3][1]
        animEnabled = was
    }
    function _setPoseParams(d, lift, roll, fall, animate) {
        var was = animEnabled
        if (!animate) animEnabled = false
        cDist = d; cLift = lift; cRoll = roll; cFall = fall
        animEnabled = was
    }
    // Out of the crate onto quad q
    function setQuad(q, animate) {
        _poseTimer.stop()
        if (poseOn && quadOn) _setRect(_finalQuad, false)
        poseOn = false
        _setRect(q, animate && quadOn)
        quadOn = true
    }
    // Into crate C at slot d. A card that just turned up rises from where
    // it would have lain; one coming from elsewhere (lifted, the other
    // crate) glides over as a quad, then takes the pose.
    function setPose(C, d, lift, roll, fall, animate) {
        if (!animate || !quadOn) {
            crate = C
            _setPoseParams(d, lift, roll, d >= 0 ? 1 : -1, false)
            poseOn = true
            quadOn = true
            if (fall !== cFall) cFall = fall
            return
        }
        if (poseOn && crate && crate.key === C.key) {
            _poseTimer.stop()
            _setPoseParams(d, lift, roll, fall, true)
            return
        }
        if (poseOn) _setRect(_finalQuad, false)
        poseOn = false
        crate = C
        _setPoseParams(d, lift, roll, fall, false)
        poseOn = true
        var target = _pose.quad
        poseOn = false
        _setRect(target, true)
        _poseTimer.interval = quadMs + 20
        _poseTimer.restart()
    }
    Timer {
        id: _poseTimer
        onTriggered: root.poseOn = true
    }
    // In the card's own coordinates: the quads less its position
    readonly property var _quad3: quadOn ? SM.rectToQuad3((width - cardWidth) / 2, (height - cardHeight) / 2,
            Math.max(1, cardWidth), Math.max(1, cardHeight),
            _finalQuad.map(v => [v[0] - x, v[1] - y])) : null
    readonly property matrix4x4 _quadMatrix: {
        if (!_quad3) return Qt.matrix4x4()
        var m = SM.to4(_quad3)
        return Qt.matrix4x4(m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7],
                            m[8], m[9], m[10], m[11], m[12], m[13], m[14], m[15])
    }
    // The top edge's thickness in the card's own plane (the face's map
    // undone on the back edge), so that it follows the cut corner: along
    // the top past the cut and down its diagonal. [front: diagonal foot,
    // cut, top right; back: top right, cut, diagonal foot]
    readonly property var _edgePoly: {
        if (!_quad3 || !_pose || Math.abs(cFall) > 0.5) return []
        var E = _pose.edge
        var m = SM.inv3(_quad3)
        function back(X, Y) {
            var w = m[6] * X + m[7] * Y + m[8]
            return [(m[0] * X + m[1] * Y + m[2]) / w, (m[3] * X + m[4] * Y + m[5]) / w]
        }
        var x0 = (width - cardWidth) / 2, y0 = (height - cardHeight) / 2
        var w = cardWidth, c = Math.min(32, cardWidth / 3, cardHeight / 3)
        var btl = back(E[3][0] - x, E[3][1] - y), btr = back(E[2][0] - x, E[2][1] - y)
        var f = c / Math.max(1, w)
        var dx = btl[0] - x0, dy = btl[1] - y0
        return [[x0, y0 + c], [x0 + c, y0], [x0 + w, y0], btr,
                [btl[0] + (btr[0] - btl[0]) * f, btl[1] + (btr[1] - btl[1]) * f],
                [x0 + dx, y0 + c + dy]]
    }
    readonly property matrix4x4 _skewMatrix: Qt.matrix4x4(
        1, skewFactor, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1)

    property bool carouselFastMode: false
    property bool anmimEnabled:     false
    property bool isPreload:        false

    Behavior on x          { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    Behavior on y          { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    Behavior on cardWidth  { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
    Behavior on cardHeight { enabled: root.animEnabled && !root.carouselFastMode; NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

    opacity: isVisible ? 1.0 : 0
    Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.InOutQuad } }

    // In the hand the nearest card (largest z after the pose) draws on top
    z: handEnabled ? 1000 + hz + (isCurrent ? 0.5 : 0) : stackZ >= 0 ? stackZ : (isCurrent ? 100 : (50 - distFromCurrent))
    clip: false
    visible: isVisible && cardWidth > 0 && distFromCurrent <= Math.floor(viewTotalVisible / 2) + 1
    property int viewTotalVisible: 0

    width: cardWidth
    height: 460

    // ── Start/Stop video/gif preview ────────────────────────────────
    onIsCurrentChanged: {
        if (isCurrent && opacity < 0.5) opacity = 1
        if (isCurrent && (videoFile !== "" || type === "scene")) {
            videoDelayTimer.restart()
        } else {
            videoDelayTimer.stop()
            videoPlaying = false
        }
    }

    onVideoVolumeChanged: {
        if (videoPlaying && type === "video") {
            volumeFixTimer.restart()
        }
    }

    // ── Reveal glitch animation ────────────────────────────────────
    function reveal() {
        if (isCurrent) return       // current card is already visible
        revealAnim.start()
    }

    SequentialAnimation {
        id: revealAnim

        // Stagger start based on distance
        PropertyAction { target: root; property: "opacity"; value: 0 }
        PropertyAction { target: root; property: "_glitching"; value: false }
        PropertyAction { target: root; property: "_glitchITime"; value: 0 }
        PauseAnimation { duration: 80 + root.distFromCurrent * 60 }

        // Burst 1: magenta flash
        PropertyAction { target: root; property: "_glitching"; value: true }
        PropertyAction { target: root; property: "_borderColor"; value: Theme.magenta }
        PropertyAction { target: root; property: "opacity"; value: 0.6 }
        PropertyAction { target: revealShift; property: "x"; value: 4 }

        // Shader distortion ramp up
        ParallelAnimation {
            NumberAnimation {
                target: root; property: "_glitchITime"
                from: 0; to: 8; duration: 200
                easing.type: Easing.InCubic
            }
            SequentialAnimation {
                PropertyAction { target: root; property: "_borderColor"; value: Theme.yellow }
                PropertyAction { target: revealShift; property: "x"; value: -4 }
                PauseAnimation { duration: 55 }
                PropertyAction { target: root; property: "opacity"; value: 0 }
                PropertyAction { target: root; property: "_borderColor"; value: Theme.cyan }
                PropertyAction { target: revealShift; property: "x"; value: 3 }
                PauseAnimation { duration: 55 }
                PropertyAction { target: root; property: "opacity"; value: 0.8 }
                PropertyAction { target: revealShift; property: "x"; value: -2 }
                PauseAnimation { duration: 55 }
                PropertyAction { target: root; property: "opacity"; value: 0.5 }
            }
        }

        // Shader distortion ramp down + settle
        ParallelAnimation {
            NumberAnimation {
                target: root; property: "_glitchITime"
                from: 8; to: 0; duration: 200
                easing.type: Easing.OutCubic
            }
            SequentialAnimation {
                PropertyAction { target: root; property: "_borderColor"; value: Theme.magenta }
                PropertyAction { target: root; property: "opacity"; value: 0.9 }
                PropertyAction { target: revealShift; property: "x"; value: 1 }
                PauseAnimation { duration: 55 }
                PropertyAction { target: root; property: "opacity"; value: 1.0 }
                PropertyAction { target: revealShift; property: "x"; value: 0 }
                PauseAnimation { duration: 100 }
            }
        }

        // Glitch OFF
        PropertyAction { target: root; property: "_glitching"; value: false }
        PropertyAction { target: root; property: "_borderColor"; value: Theme.cyan }
        PropertyAction { target: root; property: "_glitchITime"; value: 0 }
    }

    // ── Skew transform ──────────────────────────────────────────
    property bool flat: false               // the Wall's cards stand square
    // Geometric: the card's outline instead of the cut box ("" = the box)
    property string polyShape: ""
    readonly property var _poly: ({
        "hexagon":       [[0.25, 0], [0.75, 0], [1, 0.5], [0.75, 1], [0.25, 1], [0, 0.5]],
        "triangle-up":   [[0.5, 0], [1, 1], [0, 1]],
        "triangle-down": [[0, 0], [1, 0], [0.5, 1]],
        "diamond":       [[0.5, 0], [1, 0.5], [0.5, 1], [0, 0.5]],
        "rhombus":       [[0.5, 0], [1, 0.5], [0.5, 1], [0, 0.5]]
    })[polyShape] || []

    // The outline's horizontal extent at height v (0..1): [left, right]
    function _span(v) {
        var P = _poly, lo = 2, hi = -1
        for (var k = 0; k < P.length; k++) {
            var a = P[k], b = P[(k + 1) % P.length]
            if (a[1] === b[1] || (a[1] - v) * (b[1] - v) > 0) continue
            var u = a[0] + (v - a[1]) / (b[1] - a[1]) * (b[0] - a[0])
            lo = Math.min(lo, u)
            hi = Math.max(hi, u)
        }
        return [lo, hi]
    }
    // The first row w x h px wide that fits inside the outline, from the
    // top or the bottom: [top v, left u, right u]. The badges and the
    // title sit there.
    function _fitRow(w, h, fromBottom, start) {
        var W = Math.max(1, cardWrapper.width), H = Math.max(1, cardWrapper.height)
        var dv = h / H
        for (var t = (start || 0) + 0.01; t < 0.99 - dv; t += 0.02) {
            var v = fromBottom ? 1 - t - dv : t
            var a = _span(v), b = _span(v + dv)
            var lo = Math.max(a[0], b[0]), hi = Math.min(a[1], b[1])
            if ((hi - lo) * W >= w) return [v, lo, hi]
        }
        return [0.5 - dv / 2, 0.5 - w / W / 2, 0.5 + w / W / 2]
    }
    readonly property var _badgeRow: _poly.length && (favBadge._favVisible || playlistBadge.visible)
        ? _fitRow(favBadge.width + (playlistBadge.visible ? playlistBadge.width : 0) + 6, favBadge.height, false)
        : [0, 0, 1]
    readonly property Item hitShape: cardStroke   // a pointer test that follows the outline
    // The box inside the outline where the back's content goes (l, t, r, b)
    readonly property var _backRect: ({
        "hexagon":       [0.175, 0.15, 0.825, 0.85],
        "triangle-up":   [0.26, 0.48, 0.74, 0.97],
        "triangle-down": [0.26, 0.03, 0.74, 0.52],
        "diamond":       [0.25, 0.25, 0.75, 0.75],
        "rhombus":       [0.25, 0.25, 0.75, 0.75]
    })[polyShape] || [0, 0, 1, 1]
    readonly property real skewAngle: flat ? 0 : -10
    readonly property real skewFactor: Math.tan(skewAngle * Math.PI / 180)

    transform: Matrix4x4 {
        matrix: root.handEnabled ? root._handMatrix
              : root.quadOn ? root._quadMatrix.times(root._spinMatrix).times(root._flipMatrix)
              : root._skewMatrix.times(root._warpMatrix).times(root._flipMatrix)
    }

    // Collection: the top edge's thickness, a slab above the face
    Shape {
        anchors.fill: parent
        visible: root._edgePoly.length > 0 && root.cardWidth > 0
        opacity: root.cardOpacity * root._poseAlpha
        // The default renderer: the curve renderer draws nothing under the card's perspective map
        ShapePath {
            strokeWidth: -1
            fillColor: Qt.tint(Qt.darker(Theme.void2, 1.1),
                               CP.alpha(root.isCurrent ? Theme.cyan : Theme.yellow, root.isCurrent ? 0.45 : 0.16))
            PathPolyline { path: root._edgePoly.length ? root._edgePoly.concat([root._edgePoly[0]]).map(p => Qt.point(p[0], p[1])) : [] }
        }
        // The back edge catches the light
        ShapePath {
            fillColor: "transparent"
            strokeWidth: 1.5
            strokeColor: CP.alpha(Theme.cyan, root.isCurrent ? 0.9 : 0.35)
            PathPolyline { path: root._edgePoly.slice(3).map(p => Qt.point(p[0], p[1])) }
        }
    }

    // ── Centered wrapper ────────────────────────────────────────
    Item {
        id: cardWrapper
        width: root.cardWidth
        height: root.cardHeight
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        transform: Translate { id: revealShift }
        opacity: root.cardOpacity * root._poseAlpha

        HoverHandler {
            id: handHover
            enabled: root.handEnabled
        }

        // Layer must stay always enabled — dynamically toggling layer.enabled
        // creates a race with the maskSource (cardMask) FBO that breaks the
        // diagonal cuts on cards entering viewport during scroll.
        layer.enabled: true
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: cardMask
            maskThresholdMin: 0.3
        }

        // ── Content + shader, all clipped by cardWrapper mask ────
        Item {
            id: content
            anchors.fill: parent
            visible: !root.backShown && !root._spinAway

            layer.enabled: root.isCurrent && !root._glitching
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: Theme.cyan
                shadowBlur: 0.6
                shadowOpacity: 0.45
                shadowHorizontalOffset: 0
                shadowVerticalOffset: 0
            }

            Rectangle {
                anchors.fill: parent
                color: "#0a060e"
            }

            // Background always filled, blur only if isCurrent
            Image {
                // Parallax (Depth): skwd crops 1/1.4 of the image and slides the
                // window with the card's position on the row
                readonly property real _zoom: root.parallaxEnabled ? root.parallaxZoom : 1
                width: parent.width * _zoom
                height: parent.height * _zoom
                x: -(width - parent.width) * (0.5 + 0.5 * root.parallax)
                y: -(height - parent.height) * (0.5 + 0.5 * root.parallaxY)
                source: root._shouldLoadImage
                        ? (root.searchPreviewThumb
                            ? "file://" + root.searchPreviewThumb
                            : (root.thumb ? "file://" + root.thumb : ""))
                        : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                opacity: (root._mediaLive || root._hideForSearchOverlay) ? 0 : 1
                Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.InOutQuad } }

                layer.enabled: root._fitCurrent
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blurMax: 64
                    blur: 1.0
                    brightness: -0.15
                    saturation: -0.2
                }
            }

            // Foreground (PreserveAspectFit) — only the current card uses
            // this. Gating with Loader saves a per-delegate Image allocation
            // (incl. async decode setup) for 440 of 441 cards at bulk-load.
            Loader {
                anchors.fill: parent
                active: root._fitCurrent
                sourceComponent: Image {
                    source: root._shouldLoadImage
                            ? (root.searchPreviewThumb
                                ? "file://" + root.searchPreviewThumb
                                : (root.thumb ? "file://" + root.thumb : ""))
                            : ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    opacity: (root._mediaLive || root._hideForSearchOverlay) ? 0 : 1
                    Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.InOutQuad } }
                }
            }

            // Heavy multimedia children are gated by Loaders. Repeater
            // instantiates 441 delegates synchronously at bulk-load time;
            // creating MediaPlayer/VideoOutput/AudioOutput/WpePreviewItem/
            // AnimatedImage upfront on every card freezes the UI for
            // seconds. Loaders defer the allocation until the card's
            // type matches AND it's actually being previewed.
            Loader {
                anchors.fill: parent
                active: root.type === "gif" && root.isCurrent
                sourceComponent: AnimatedImage {
                    source: root._mediaLive && root.type === "gif"
                            ? "file://" + root.videoFile : ""
                    fillMode: Image.PreserveAspectCrop
                    playing: root._mediaLive
                    opacity: root.videoPlaying ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 600; easing.type: Easing.InOutQuad } }
                }
            }

            Loader {
                id: videoLoader
                anchors.fill: parent
                // Allocate video stack only when this card is the actively
                // previewed video (isCurrent gate). Other type=video cards
                // pay zero allocation cost.
                active: root.type === "video" && root.isCurrent
                sourceComponent: Item {
                    opacity: root.videoPlaying ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 600; easing.type: Easing.InOutQuad } }

                    MediaPlayer {
                        id: videoPlayer
                        source: root._mediaLive && root.videoFile !== ""
                                && root.type === "video"
                                ? "file://" + root.videoFile : ""
                        videoOutput: videoOutput
                        audioOutput: AudioOutput {
                            volume: root.videoVolume
                        }
                        loops: MediaPlayer.Infinite
                        onSourceChanged: {
                            if (source !== "") {
                                play()
                                volumeFixTimer.restart()
                            }
                        }
                    }

                    VideoOutput {
                        id: videoOutput
                        anchors.fill: parent
                        fillMode: VideoOutput.PreserveAspectCrop
                    }
                }
            }

            Loader {
                anchors.fill: parent
                // WpePreviewItem is a C++ plugin instance — expensive to
                // create. Only ever needed on the current card with a
                // scene-type entry.
                active: root.type === "scene" && root.isCurrent
                sourceComponent: WpePreviewItem {
                    scenePath: root.isCurrent && root.type === "scene" && root._mediaLive
                            ? root.path : ""
                    fps: 15
                    opacity: ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 600; easing.type: Easing.InOutQuad } }
                }
            }

            Rectangle {
                anchors.fill: parent
                color: "#000000"
                opacity: root.isCurrent ? 0 : 0.5
                Behavior on opacity { NumberAnimation { duration: 400 } }
            }

            // Title bar (gradient + resolution/title text) \u2014 only visible
            // on the current card. Loader avoids the Rectangle+Gradient+Text
            // allocation on 440 of 441 delegates at bulk-load.
            Loader {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 48
                active: root.isCurrent
                sourceComponent: Item {
                    id: titleBar
                    anchors.fill: parent

                    // How dark the bar has to be depends on the bottom of the
                    // wallpaper, where the label sits - a thumbnail can be dark
                    // overall and blinding along its lower edge
                    ImageAnalyser {
                        id: stripAnalyser
                        source: root.thumb
                        rescaleSize: 48
                        // Fixed, not derived from the card: cardHeight animates,
                        // and a rect bound to it would re-run the analysis on
                        // every frame of the resize
                        sampleRect: Qt.rect(0, 0.75, 1, 0.25)
                    }

                    // The floor keeps the bar readable while the analysis is
                    // still running (luminance starts at 0) and keeps it a
                    // design element rather than letting it vanish
                    property real scrim: Math.max(0.35, Math.min(0.92, stripAnalyser.luminance * 1.35))
                    Behavior on scrim { Anim { duration: 200 } }

                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "transparent" }
                            GradientStop { position: 0.7; color: Qt.rgba(0, 0, 0, titleBar.scrim * 0.82) }
                            GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, titleBar.scrim) }
                        }
                    }

                    Text {
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        // Geometric: centred where the outline is wide enough near its
                        // base (the top for a triangle pointing down, under the badges),
                        // sizes estimated: the real ones depend on the margins
                        readonly property bool _top: root.polyShape === "triangle-down"
                        readonly property var _row: root._poly.length
                            ? root._fitRow(Math.min(text.length * 10, cardWrapper.width * 0.6) + 8, 18, !_top,
                                           _top && (favBadge._favVisible || playlistBadge.visible)
                                               ? root._badgeRow[0] + favBadge.height / Math.max(1, cardWrapper.height) : 0)
                            : null
                        anchors.leftMargin: _row ? _row[1] * cardWrapper.width + 4 : 12
                        anchors.rightMargin: _row ? (1 - _row[2]) * cardWrapper.width + 4 : 12
                        anchors.bottomMargin: _row ? (1 - _row[0]) * cardWrapper.height - 18 : 8
                        horizontalAlignment: _row ? Text.AlignHCenter : Text.AlignLeft
                        text: root.resolution !== ""
                            ? root.resolution.replace("x", "\u00d7")
                            : root.title.toUpperCase()
                        font.family: Theme.font
                        font.pixelSize: 13
                        font.letterSpacing: 2
                        color: Colours.textPrimary
                        elide: Text.ElideRight

                        transform: Matrix4x4 {
                            matrix: Qt.matrix4x4(
                                1, -root.skewFactor, 0, 0,
                                0, 1, 0, 0,
                                0, 0, 1, 0,
                                0, 0, 0, 1
                            )
                        }
                    }
                }
            }

            // Collection: further back is darker, the card in front casts its shadow
            Rectangle {
                anchors.fill: parent
                visible: root.shade > 0.002 || root.shadeLow > 0.002
                gradient: Gradient {
                    GradientStop { position: 0.0;  color: Qt.rgba(0, 0, 0, root.shade) }
                    GradientStop { position: 0.55; color: Qt.rgba(0, 0, 0, root.shade + root.shadeLow * 0.35) }
                    GradientStop { position: 1.0;  color: Qt.rgba(0, 0, 0, Math.min(0.92, root.shade + root.shadeLow)) }
                }
            }

            CutShape {
                id: cardStroke
                anchors.fill: parent
                polygon: root._poly
                containsMode: Shape.FillContains
                fillColor: "transparent"
                strokeColor: root._glitching
                            ? root._borderColor
                            : (root.isCurrent
                                ? Colours.neonBorder(0.8)
                                : CP.alpha(Theme.cyan, 0.25))
                strokeWidth: root.isCurrent ? 2 : 1
                inset: root.isCurrent ? 1 : 0.5
                cutTopLeft: 32
                cutBottomRight: 32
            }
        }

        // The pirouette's far side: a plain back in the wallpaper's tint
        Item {
            anchors.fill: parent
            visible: root._spinAway
            Rectangle {
                anchors.fill: parent
                color: "#0a060e"
            }
            Rectangle {
                anchors.fill: parent
                color: CP.alpha(root.color || Theme.cyan, 0.3)
            }
            Text {
                anchors.centerIn: parent
                text: "◢"
                font.family: Theme.font; font.pixelSize: Math.max(12, parent.height * 0.3)
                color: CP.alpha(Theme.cyan, 0.5)
            }
            CutShape {
                anchors.fill: parent
                fillColor: "transparent"
                strokeColor: Colours.neonBorder(0.8)
                strokeWidth: 2
                inset: 1
                cutTopLeft: 32
                cutBottomRight: 32
            }
        }

        // The back, made only while the card is turning or turned
        Loader {
            anchors.fill: parent
            active: root.flipped || root.flip > 0
            visible: root.backShown
            sourceComponent: CardBack {
                polygon: root._poly
                bodyRect: root._backRect
                title: root.title
                type: root.type
                source: root.source
                path: root.path
                tint: root.color
                resolution: root.resolution
                fileSize: root.fileSize
                favorite: root.isFavorite
                inPlaylist: root.inPlaylist
                hidden: root.isHidden
                tags: root.tags
                autoTags: root.autoTags
                shown: root.backShown && root.flip > 0.9
                onAction: name => root.backAction(name)
                // Mirrored back to read right from behind
                transform: Scale { origin.x: cardWrapper.width / 2; xScale: root._backMirrored ? -1 : 1 }
            }
        }

        CutShape {
            id: cardMask
            anchors.fill: parent
            // Always enabled — gating breaks cards entering viewport (race
            // with cardWrapper's MultiEffect maskSource)
            layer.enabled: true
            visible: false
            fillColor: "white"
            polygon: root._poly
            // A back seen from behind has its cuts on the other corners in
            // its own frame, so on screen they stay top-left / bottom-right
            cutTopLeft: root._backMirrored ? 0 : 32
            cutBottomRight: root._backMirrored ? 0 : 32
            cutTopRight: root._backMirrored ? 32 : 0
            cutBottomLeft: root._backMirrored ? 32 : 0
        }

        // ── Glitch shader (sibling to content) ──────────────────
        // Loader gated by _glitching — ShaderEffectSource+ShaderEffect are
        // GPU resources, expensive to create. They're only ever needed
        // during the reveal/match glitch burst.
        Loader {
            anchors.fill: parent
            active: root._glitching
            z: 10
            sourceComponent: Item {
                anchors.fill: parent

                ShaderEffectSource {
                    id: cardShaderSource
                    anchors.fill: parent
                    sourceItem: content
                    live: root._glitching
                    hideSource: root._glitching
                }

                ShaderEffect {
                    anchors.fill: parent
                    property var source: cardShaderSource
                    property real iTime: root._glitchITime
                    fragmentShader: "../../shaders/glitch.frag.qsb"
                }
            }
        }
    }

    // Favorite badge
    Item {
        id: favBadge
        anchors.top: cardWrapper.top
        anchors.right: cardWrapper.right
        // Geometric: where the outline is wide enough under its top
        anchors.topMargin: 1 + root._badgeRow[0] * cardWrapper.height
        anchors.rightMargin: 1 + (1 - root._badgeRow[2]) * cardWrapper.width
        width: 24 * _scale
        height: 24 *_scale
        visible: _favVisible
        z: 200

        // The Wall's small cards keep a readable badge
        property real _scale:       cardWrapper.height > 0 ? Math.max(root.flat ? 0.7 : 0, cardWrapper.height / 450) : 1
        property bool _favVisible:  false

        Component.onCompleted: {
            if (root.isFavorite) {
                _favVisible = true
                opacity = 1
            }
        }

        Connections {
            target: root
            function onIsFavoriteChanged() {
                if (root.isFavorite) {
                    favBadge._favVisible = true
                    favExitAnim.stop()
                    favEntryAnim.restart()
                } else {
                    favEntryAnim.stop()
                    favExitAnim.restart()
                }
            }
        }

        // Lazy badge content \u2014 CutShape and the glow-Text (with its own
        // layer FBO) are only allocated for actual favorites, not for all
        // 441 delegates at bulk-load.
        Loader {
            anchors.fill: parent
            opacity: root.cardOpacity * root._poseAlpha * (root.backShown ? 0 : 1)
            active: favBadge._favVisible
            sourceComponent: Item {
                anchors.fill: parent

                CutShape {
                    anchors.fill: parent
                    fillColor: CP.alpha("#000000", 0.75)
                    strokeColor: CP.alpha(Theme.red, 0.8)
                    strokeWidth: 1
                    inset: 0.5
                    cutBottomLeft: playlistBadge.visible ? 0 : 8
                    showTop: false
                    showRight: false
                    showLeft: playlistBadge.visible ? false : true
                }

                Text {
                    anchors.centerIn: parent
                    text: "\uf004"
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 11 * favBadge._scale
                    color: Theme.red

                    transform: Matrix4x4 {
                        matrix: Qt.matrix4x4(
                            1, -root.skewFactor, 0, 0,
                            0, 1, 0, 0,
                            0, 0, 1, 0,
                            0, 0, 0, 1
                        )
                    }

                    layer.enabled: true
                    layer.effect: MultiEffect {
                        shadowEnabled: true
                        shadowColor: Theme.red
                        shadowBlur: 0.8
                        shadowOpacity: 0.6
                        shadowHorizontalOffset: 0
                        shadowVerticalOffset: 0
                    }
                }
            }
        }

        // Entry animation
        SequentialAnimation {
            id: favEntryAnim
            NumberAnimation { target: favBadge; property: "opacity"; to: 0;   duration: 0 }
            PauseAnimation  { duration: 100 }
            NumberAnimation { target: favBadge; property: "opacity"; to: 1.2; duration: 80 }
            NumberAnimation { target: favBadge; property: "opacity"; to: 0.6; duration: 60 }
            NumberAnimation { target: favBadge; property: "opacity"; to: 1.0; duration: 100 }
        }

        // Exit animation
        SequentialAnimation {
            id: favExitAnim
            NumberAnimation { target: favBadge; property: "opacity"; to: 0.3; duration: 60 }
            NumberAnimation { target: favBadge; property: "opacity"; to: 1.0; duration: 40 }
            PauseAnimation  { duration: 20 }
            NumberAnimation { target: favBadge; property: "opacity"; to: 0.2; duration: 30 }
            NumberAnimation { target: favBadge; property: "opacity"; to: 1.0; duration: 30 }
            NumberAnimation { target: favBadge; property: "opacity"; to: 0;   duration: 80 }
            ScriptAction    { script: favBadge._favVisible = false }
        }
    }

    // Playlist position badge
    Item {
        id: playlistBadge
        anchors.top: cardWrapper.top
        anchors.topMargin: 1 + root._badgeRow[0] * cardWrapper.height
        x: favBadge.x - _offset
        // Approximate text width — the actual Text now lives inside the
        // Loader below, so its implicitWidth isn't accessible from here.
        // Estimate ~10px/digit at 16px Oxanium (close enough; badge fits a
        // 24px circle for 1-2 digit numbers anyway).
        width: Math.max(24 * _plScale, _plPos.toString().length * 10 * _plScale + 10)
        height: 24 * _plScale
        visible: root.path !== "" && root.searchPreviewThumb === "" && _plPos > 0
        opacity: _hovered ? 1.0 : 0.7
        z: 200

        property real _plScale: favBadge._scale
        property real _offset:  favBadge._favVisible ? width : (width - favBadge.width)
        property bool _hovered: false
        property int  _plPos:   {
            if (PlaylistState.activeName === "") {
                return PlaylistState.countInAll(root.path)
            } else {
                var arr = PlaylistState.entries
                for (var i = 0; i < arr.length; i++)
                    if (arr[i].path === root.path) return i + 1
                return 0
            }
        }

        Behavior on _offset { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 120 } }

        // Lazy badge content — CutShape, Text, MouseArea only allocated for
        // cards actually in a playlist (most cards aren't).
        Loader {
            anchors.fill: parent
            opacity: root.cardOpacity * root._poseAlpha * (root.backShown ? 0 : 1)
            active: playlistBadge.visible
            sourceComponent: Item {
                anchors.fill: parent

                CutShape {
                    anchors.fill: parent
                    fillColor: CP.alpha(Theme.void2, 0.85)
                    strokeColor: playlistBadge._hovered
                                ? CP.alpha(Theme.yellow, 0.9)
                                : CP.alpha(Theme.yellow, 0.6)
                    strokeWidth: 1; inset: 0.5
                    cutBottomLeft: 8
                    showTop: false
                    showRight: false
                }

                Text {
                    id: _plTxt
                    anchors.centerIn: parent
                    text: playlistBadge._plPos.toString()
                    font.family: Theme.font
                    font.pixelSize: 16 * playlistBadge._plScale
                    color: Theme.yellow

                    transform: Matrix4x4 {
                        matrix: Qt.matrix4x4(
                            1, -root.skewFactor, 0, 0,
                            0, 1, 0, 0,
                            0, 0, 1, 0,
                            0, 0, 0, 1
                        )
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: playlistBadge._hovered = true
                    onExited:  playlistBadge._hovered = false
                    onClicked: {
                        if (PlaylistState.activeName === "")
                            PlaylistState.setHighlightFilter(root.path)
                        else if (playlistBadge._plPos > 0)
                            PlaylistState.highlightEntry(root.path)
                    }
                }
            }
        }
    }
}
