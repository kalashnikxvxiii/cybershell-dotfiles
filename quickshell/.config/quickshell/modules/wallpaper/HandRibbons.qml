// HandRibbons.qml - the "ribbon" deal of the Card hand (skwd-wall
// Move::Ribbon): every card is cut into strips that fly off alternately to
// the left and to the right, hinged about their long side, and come back the
// same way. Each strip is a live view of the real card, so cuts, border and
// badges stay; the card itself is hidden while its strips fly. The same
// strips turn a card over (skwd's ribbon flip): their backs are the plate
// of CardBack, which the card shows once they land.
import "../../common"
import "../../common/Colors.js" as CP
import "HandMath.js" as HM
import QtQuick

Item {
    id: root

    // The hand rig, so strips tilt with the cards
    property real rigX: 0
    property real rigY: 0

    // dir 1: the card leaves, -1: it arrives. Returns when its last strip lands (ms).
    function launch(slot, card, dir) {
        var rest = HM.pose(0, 0, 0, 0, 0, 0, 0, 1)
        var ms = dir > 0 ? HM.OUT_MS : HM.IN_MS
        var end = 0
        for (var r = 0; r < HM.RIBBONS; r++) {
            var delay = slot * HM.RIBBON_CARD_STAGGER_MS
                      + (dir > 0 ? r : HM.RIBBONS - 1 - r) * HM.RIBBON_STAGGER_MS
            var flight = HM.ribbonPose(r, dir, card.handK)
            strips.itemAt(slot * HM.RIBBONS + r).fly(card, dir > 0 ? rest : flight, dir > 0 ? flight : rest,
                ms, dir > 0 ? HM.EASE_RIBBON_OUT : HM.EASE_RIBBON_IN, delay, dir)
            end = Math.max(end, delay + ms)
        }
        return end
    }

    // Turns the card in slot over (closing: back to its face), strip by strip:
    // a lift with a staggered start, then a landing. Returns the end (ms).
    function flip(slot, card, closing) {
        var k = card.handK
        var nr = HM.RIBBONS
        var end = 0
        for (var r = 0; r < nr; r++) {
            var st = strips.itemAt(slot * nr + r)
            var dir = closing ? st.flipDir : (Math.random() > 0.5 ? 1 : -1)
            st.flipDir = dir
            var t = HM.flipTiming(r, nr, closing)
            st.flyTwo(card, HM.flipPose(closing ? 2 : 0, r, nr, dir, k),
                      HM.flipPose(closing ? 3 : 1, r, nr, dir, k), t.liftDelay, t.liftMs,
                      HM.EASE_FLIP_LIFT,
                      HM.flipPose(closing ? 4 : 2, r, nr, dir, k), t.landAt, t.landMs,
                      closing ? HM.EASE_FLIP_CLOSE : HM.EASE_FLIP_LAND)
            end = Math.max(end, t.landAt + t.landMs)
        }
        return end
    }

    function clear() {
        for (var i = 0; i < strips.count; i++) strips.itemAt(i).land()
    }

    Repeater {
        id: strips
        model: HM.COUNT * HM.RIBBONS

        delegate: ShaderEffectSource {
            id: strip
            required property int index
            readonly property int r: index % HM.RIBBONS

            property Item card: null
            visible: card !== null
            sourceItem: card
            hideSource: card !== null
            live: true

            readonly property real _band: card ? card.cardHeight / HM.RIBBONS : 0
            width: card ? card.cardWidth : 0
            height: _band + 1           // a pixel of overlap hides the seams
            sourceRect: card ? Qt.rect(0, (card.height - card.cardHeight) / 2 + r * _band - 0.5, width, height)
                             : Qt.rect(0, 0, 0, 0)

            property real hx: 0
            property real hy: 0
            property real hz: 0
            property real hrx: 0
            property real hry: 0
            property real hrz: 0
            property real hs: 1
            property bool _anim: false
            property int  _ms: 0
            property var  _curve: HM.EASE_RIBBON_OUT
            property var  _to: null

            Behavior on hx  { enabled: strip._anim; NumberAnimation { duration: strip._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: strip._curve } }
            Behavior on hy  { enabled: strip._anim; NumberAnimation { duration: strip._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: strip._curve } }
            Behavior on hz  { enabled: strip._anim; NumberAnimation { duration: strip._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: strip._curve } }
            Behavior on hrx { enabled: strip._anim; NumberAnimation { duration: strip._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: strip._curve } }
            Behavior on hry { enabled: strip._anim; NumberAnimation { duration: strip._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: strip._curve } }
            Behavior on hrz { enabled: strip._anim; NumberAnimation { duration: strip._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: strip._curve } }
            Behavior on hs  { enabled: strip._anim; NumberAnimation { duration: strip._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: strip._curve } }

            function _set(p) {
                hx = p.x; hy = p.y; hz = p.z; hrx = p.rx; hry = p.ry; hrz = p.rz; hs = p.s
            }

            // The strips fade into the distance on the way out and out of it on
            // the way back, so the turnaround (and the card swap) is never seen
            property real fadeK: 1
            opacity: fadeK
            SequentialAnimation {
                id: fade
                property int pause: 0
                property int ms: 0
                property real to: 0
                PauseAnimation { duration: fade.pause }
                NumberAnimation { target: strip; property: "fadeK"; to: fade.to; duration: fade.ms; easing.type: Easing.InOutQuad }
            }

            property real flipDir: 1

            // Two legs: to `to` after delay, then on to `to2` at atB (ms from now)
            function flyTwo(c, from, to, delay, ms, curve, to2, atB, msB, curveB) {
                fly(c, from, to, ms, curve, delay, 0)
                _to2 = to2
                _msB = msB
                _curveB = curveB
                legB.interval = Math.max(1, atB)
                legB.restart()
            }
            property var  _to2: null
            property int  _msB: 0
            property var  _curveB: HM.EASE_FLIP_LAND
            Timer {
                id: legB
                onTriggered: {
                    strip._ms = strip._msB
                    strip._curve = strip._curveB
                    strip._set(strip._to2)
                }
            }

            function fly(c, from, to, ms, curve, delay, dir) {
                startTimer.stop()
                legB.stop()
                fade.stop()
                fadeK = dir < 0 ? 0 : 1
                if (dir !== 0) {         // 0: no fade (a flip)
                    fade.pause = dir > 0 ? delay + ms * 0.7 : delay
                    fade.ms = ms * 0.3
                    fade.to = dir > 0 ? 0 : 1
                    fade.start()
                }
                _anim = false
                _set(from)
                card = c
                _ms = ms
                _curve = curve
                _to = to
                _anim = true
                startTimer.interval = Math.max(1, delay)
                startTimer.restart()
            }

            function land() {
                startTimer.stop()
                legB.stop()
                fade.stop()
                fadeK = 1
                _anim = false
                card = null
            }

            Timer { id: startTimer; onTriggered: strip._set(strip._to) }

            // Nearer strips draw on top, across cards too
            z: (card ? card.hz : 0) + hz

            readonly property var _m: {
                var c = strip.card
                if (!c) return null
                return HM.ribbonMatrix(
                    HM.pose(c.hx, c.hy, c.hz, c.hry, c.hrx, c.hrz, c.hrf, c.hs),
                    HM.pose(strip.hx, strip.hy, strip.hz, strip.hry, strip.hrx, strip.hrz, 0, strip.hs),
                    strip.width, c.cardHeight, strip.height, strip.r, HM.RIBBONS,
                    c.camX, c.camY, c.camD, c.camShiftY, root.rigX, root.rigY)
            }
            // Seen from behind: the plate instead of the mirrored card
            readonly property bool _back: _m !== null && HM.facing(_m, width, height) < 0

            transform: Matrix4x4 {
                matrix: {
                    var m = strip._m
                    if (!m) return Qt.matrix4x4()
                    return Qt.matrix4x4(m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7],
                                        m[8], m[9], m[10], m[11], m[12], m[13], m[14], m[15])
                }
            }

            // The plate of CardBack, this strip's band of it. Turned over about
            // the strip's long side the card shows upside down, so its cuts sit
            // top-right / bottom-left here to land top-left / bottom-right.
            Item {
                anchors.fill: parent
                visible: strip._back
                clip: true
                CutShape {
                    y: -(strip.r * strip._band - 0.5)
                    width: strip.width
                    height: strip.card ? strip.card.cardHeight : 0
                    fillColor: CP.alpha(Theme.void_, 0.96)
                    strokeColor: CP.alpha(Theme.cyan, 0.45)
                    strokeWidth: 1
                    inset: 0.5
                    cutTopRight: 32
                    cutBottomLeft: 32
                }
            }
        }
    }
}
