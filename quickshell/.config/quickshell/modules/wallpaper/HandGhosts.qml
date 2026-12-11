// HandGhosts.qml - the faded trails behind dealt cards in the Card hand
// layout (skwd-wall GHOST_LEVELS: two copies per card, more transparent and
// slower, so the flight leaves a smear). Lives in the carousel; the picker
// launches a pair per card at every deal.
import "../../common"
import "../../common/Colors.js" as CP
import "HandMath.js" as HM
import QtQuick
import QtQuick.Effects

Item {
    id: root

    // The hand rig, so trails tilt with the cards
    property real rigX: 0
    property real rigY: 0

    // Slots 0..COUNT-1 trail the leaving cards, COUNT..2*COUNT-1 the arriving ones
    function launch(slot, card, ms, curve, to, delay) {
        launchFrom(slot, card, HM.pose(card.hx, card.hy, card.hz, card.hry, card.hrx,
            card.hrz, card.hrf, card.hs), ms, curve, to, delay)
    }

    function launchFrom(slot, card, from, ms, curve, to, delay) {
        cutMask.width = card.cardWidth
        cutMask.height = card.cardHeight
        for (var level = 0; level < HM.GHOSTS.length; level++) {
            var g = ghosts.itemAt(slot * HM.GHOSTS.length + level)
            if (g) g.fly(card, from, ms * HM.GHOSTS[level][1], curve, to, delay, HM.GHOSTS[level][0])
        }
    }

    function clear() {
        for (var i = 0; i < ghosts.count; i++) ghosts.itemAt(i).land()
    }

    // One cut-corner mask shared by every trail: they all have the card's size
    CutShape {
        id: cutMask
        layer.enabled: true
        visible: false
        fillColor: "white"
        cutTopLeft: 32
        cutBottomRight: 32
    }

    Repeater {
        id: ghosts
        model: 2 * HM.COUNT * HM.GHOSTS.length

        delegate: Item {
            id: ghost
            required property int index
            visible: false
            width: 0
            height: 0

            property string thumb: ""
            property real hx: 0
            property real hy: 0
            property real hz: 0
            property real hrx: 0
            property real hry: 0
            property real hrz: 0
            property real hrf: 0
            property real hs: 1
            property real camX: 0
            property real camY: 0
            property real camD: 1700
            property real camShiftY: 0
            property bool _anim: false
            property int  _ms: 0
            property var  _curve: HM.EASE_DEAL_OUT
            property var  _to: null

            Behavior on hx  { enabled: ghost._anim; NumberAnimation { duration: ghost._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: ghost._curve } }
            Behavior on hy  { enabled: ghost._anim; NumberAnimation { duration: ghost._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: ghost._curve } }
            Behavior on hz  { enabled: ghost._anim; NumberAnimation { duration: ghost._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: ghost._curve } }
            Behavior on hrx { enabled: ghost._anim; NumberAnimation { duration: ghost._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: ghost._curve } }
            Behavior on hry { enabled: ghost._anim; NumberAnimation { duration: ghost._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: ghost._curve } }
            Behavior on hrz { enabled: ghost._anim; NumberAnimation { duration: ghost._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: ghost._curve } }
            Behavior on hrf { enabled: ghost._anim; NumberAnimation { duration: ghost._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: ghost._curve } }
            Behavior on hs  { enabled: ghost._anim; NumberAnimation { duration: ghost._ms; easing.type: Easing.BezierSpline; easing.bezierCurve: ghost._curve } }

            function _set(p) {
                hx = p.x; hy = p.y; hz = p.z; hrx = p.rx; hry = p.ry; hrz = p.rz; hrf = p.rf; hs = p.s
            }

            function fly(card, from, ms, curve, to, delay, alpha) {
                startTimer.stop()
                endTimer.stop()
                fadeOut.stop()
                _anim = false
                thumb = card.thumb
                width = card.cardWidth
                height = card.cardHeight
                camX = card.camX
                camY = card.camY
                camD = card.camD
                camShiftY = card.camShiftY
                _set(from)
                _ms = ms
                _curve = curve
                _to = to
                opacity = alpha
                visible = true
                _anim = true
                startTimer.interval = Math.max(1, delay)
                startTimer.restart()
                endTimer.interval = delay + ms
                endTimer.restart()
            }

            function land() {
                startTimer.stop()
                endTimer.stop()
                fadeOut.stop()
                visible = false
            }

            // The trail thins out along the flight, so it is gone by the time it
            // reaches the cards instead of vanishing on top of them
            Timer { id: startTimer; onTriggered: { ghost._set(ghost._to); fadeOut.restart() } }
            NumberAnimation { id: fadeOut; target: ghost; property: "opacity"; to: 0; duration: ghost._ms; easing.type: Easing.InQuad }
            Timer { id: endTimer; onTriggered: ghost.visible = false }

            transform: Matrix4x4 {
                matrix: {
                    if (!ghost.visible) return Qt.matrix4x4()
                    var m = HM.matrix(HM.pose(ghost.hx, ghost.hy, ghost.hz, ghost.hry, ghost.hrx,
                                              ghost.hrz, ghost.hrf, ghost.hs),
                                      ghost.width, ghost.height, ghost.camX, ghost.camY, ghost.camD,
                                      ghost.camShiftY, root.rigX, root.rigY)
                    return Qt.matrix4x4(m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7],
                                        m[8], m[9], m[10], m[11], m[12], m[13], m[14], m[15])
                }
            }

            // Cut like the cards (same mask and border), or the square corners
            // show against the dealt hand
            layer.enabled: ghost.visible
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: cutMask
                maskThresholdMin: 0.3
            }

            Image {
                anchors.fill: parent
                source: ghost.visible && ghost.thumb ? "file://" + ghost.thumb : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
            }
            CutShape {
                anchors.fill: parent
                fillColor: "transparent"
                strokeColor: CP.alpha(Theme.cyan, 0.25)
                strokeWidth: 1
                inset: 0.5
                cutTopLeft: 32
                cutBottomRight: 32
            }
        }
    }
}
