// HandReveal.qml - the Card hand's reveal (skwd-wall, key V): the hand leaves
// the fan and lines up as slats that turn over one after the other; their
// backs together show the current wallpaper whole, in a row (a column of
// slats on their side for a tall image). Moving the selection turns them
// again onto the new wallpaper; V or Esc turns them back into the hand.
// While the slats are out the real cards are hidden (each card face is a
// live view of its card, so slat and card match exactly at the fan). The
// wallpaper side plays like the current card does: GIF, video (with its
// sound, in place of the card's) and WPE scene.
import "../../common"
import "../../common/Colors.js" as CP
import "HandMath.js" as HM
import QtQuick
import QtQuick.Effects
import QtMultimedia
import Quickshell.Io
import WpePreview 1.0

Item {
    id: root

    property var    cards: []        // the hand, in slot order
    property var    entry: null      // the current wallpaper's catalog entry
    property real   videoVolume: 0
    property real   rigX: 0
    property real   rigY: 0
    property real   k: 1
    signal kick(real dy, real dx)    // a jolt for the hand rig, like skwd's

    property bool   active: false    // slats on screen, cards hidden
    property bool   open: false
    property bool   turning: false
    property int    turnsDone: 0
    property int    len: 0
    property string from: "fan"
    property string to: "fan"
    property var    faces: [null, null]  // per side: null = the card, else { src, tall, type, file }
    property real   clock: 0             // ms into the current turn

    // A still to decode first (and to tell a tall image apart): the file for
    // an image, the thumbnail for the rest
    readonly property string want: entry
        ? "file://" + (entry.type === "image" ? entry.path : entry.thumb) : ""

    readonly property real gap: HM.REVEAL_GAP * k
    readonly property int  decodeW: Math.round(HM.revealFrame(width, height, false)[0])

    function toggle() {
        if (!active) {
            if (cards.length === 0) return
            active = true
            open = true
            turnsDone = 0
            from = "fan"
            to = "fan"
            faces = [null, null]
            len = cards.length
        } else {
            open = !open
        }
        kick(open ? 5 : -5, -2)
        _tick()
    }

    function close() {
        if (!active || !open) return
        open = false
        kick(-5, -2)
        _tick()
    }

    // Gone at once: a deal, a layout change, the picker closing
    function reset() {
        turning = false
        turnAnim.stop()
        active = false
        open = false
        turnsDone = 0
        from = "fan"
        to = "fan"
        faces = [null, null]
        clock = 0
    }

    // skwd's hand_reveal_clock: what the slats should turn to next
    function _tick() {
        if (!active || turning) return
        var shown = faces[turnsDone % 2]
        if (open) {
            if (!_ready) return
            if (shown && shown.src === want) return
            // Read here, not through a binding: this runs while _ready is changing
            var tall = probe.implicitHeight > probe.implicitWidth
            var type = entry ? entry.type : "image"
            _turn({ src: want, tall: tall, type: type,
                    file: type === "scene" ? entry.path : (entry ? entry.videoFile : "") },
                  tall ? "column" : "row")
        } else if (turnsDone === 0) {
            reset()
        } else {
            _turn(null, "fan")
        }
    }

    function _turn(face, dest) {
        var f = faces.slice()
        f[(turnsDone + 1) % 2] = face
        faces = f
        len = cards.length
        to = dest
        turning = true
        turnAnim.duration = HM.revealEnd(len)
        turnAnim.to = turnAnim.duration
        turnAnim.restart()
        kick(HM.revealDir(0, turnsDone) * 1.5, 0.75)
    }

    function _landed() {
        if (!turning) return
        turning = false
        turnsDone++
        from = to
        _fixVolume()
        if (to === "fan" && !open) { reset(); return }
        _tick()
    }

    NumberAnimation {
        id: turnAnim
        target: root
        property: "clock"
        from: 0
        onFinished: root._landed()
    }

    onWantChanged: _tick()

    // Decodes the wallpaper before the turn, and tells a tall one apart
    Image {
        id: probe
        visible: false
        source: root.active && root.open ? root.want : ""
        sourceSize.width: root.decodeW
        asynchronous: true
    }
    readonly property bool _ready: probe.status === Image.Ready && probe.source.toString() === want
    on_ReadyChanged: _tick()

    // Size and pose of a slat in one of the three layouts
    function _layout(kind, card, n) {
        if (kind === "fan")
            return { pose: HM.pose(card.hx, card.hy, card.hz, card.hry, card.hrx, card.hrz, card.hrf, card.hs),
                     w: card.cardWidth, h: card.cardHeight }
        var tall = kind === "column"
        var half = HM.slatHalf(len, HM.revealFrame(width, height, tall), gap, tall)
        return { pose: tall ? HM.columnPose(n, half[0] * 2, gap) : HM.rowPose(n, half[0] * 2, gap),
                 w: half[0] * 2, h: half[1] * 2 }
    }

    // Everything a slat needs at clock ms - lag
    function slatState(slot, lag) {
        var card = cards[slot]
        if (!card) return null
        var n = HM.slotN(slot, len)
        var order = HM.revealOrder(slot, len, turnsDone)
        var t = turning ? HM.revealT(clock - lag, order) : 0
        var a = _layout(from, card, n), b = _layout(to, card, n)
        var u = from === to ? 1 : HM.bez(HM.EASE_REVEAL_TRAVEL, t)
        var pose = HM.mixPose(a.pose, b.pose, u)
        var w = a.w + (b.w - a.w) * u, h = a.h + (b.h - a.h) * u
        var dir = HM.revealDir(slot, turnsDone)
        var turn = HM.slatTurn(t, dir, k)
        var side = HM.revealFace(turnsDone, turn.e)
        var m = HM.slatMatrix(pose, turn.pose, 180 * turnsDone * dir, side === 1, w, h,
                              card.camX, card.camY, card.camD, card.camShiftY, rigX, rigY)
        return { m: m, w: w, h: h, face: faces[side], side: side, card: card, z: pose.z + turn.pose.z,
                 t: t, tMain: turning ? HM.revealT(clock, order) : 0 }
    }

    // Final geometry of a slice face: slat size [along, across] and frame
    function _sliceGeo(tall) {
        var frame = HM.revealFrame(width, height, tall)
        var half = HM.slatHalf(len, frame, gap, tall)
        return { w: half[0] * 2, h: half[1] * 2, fw: frame[0], fh: frame[1] }
    }

    // The picture of each side, whole frame size, drawn only through the
    // slats (hideSource). Players run only for a side that can be seen.
    Repeater {
        id: medias
        model: 2

        delegate: Item {
            id: media
            required property int index
            readonly property var face: root.faces[index]
            readonly property bool live: root.active && face !== null
                                         && (root.turning || root.turnsDone % 2 === index)
            readonly property bool heard: live && !root.turning && root.turnsDone % 2 === index
            readonly property var geo: face ? root._sliceGeo(face.tall) : null
            width: geo ? geo.fw : 0
            height: geo ? geo.fh : 0
            x: -20000       // off screen: only the slats show it, wherever it sits

            Image {
                anchors.fill: parent
                source: media.face ? media.face.src : ""
                sourceSize.width: root.decodeW
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
            }

            Loader {
                anchors.fill: parent
                active: media.live && media.face.type === "gif" && media.face.file !== ""
                sourceComponent: AnimatedImage {
                    source: "file://" + media.face.file
                    fillMode: Image.PreserveAspectCrop
                    playing: true
                }
            }

            Loader {
                anchors.fill: parent
                active: media.live && media.face.type === "video" && media.face.file !== ""
                sourceComponent: Item {
                    MediaPlayer {
                        source: "file://" + media.face.file
                        videoOutput: out
                        audioOutput: AudioOutput { volume: media.heard ? root.videoVolume : 0 }
                        loops: MediaPlayer.Infinite
                        Component.onCompleted: { play(); root._fixVolume() }
                    }
                    VideoOutput {
                        id: out
                        anchors.fill: parent
                        fillMode: VideoOutput.PreserveAspectCrop
                    }
                }
            }

            Loader {
                anchors.fill: parent
                active: media.live && media.face.type === "scene"
                sourceComponent: WpePreviewItem {
                    scenePath: media.face.file
                    fps: 15
                    opacity: ready ? 1 : 0
                }
            }
        }
    }

    // Qt's audio output ignores a volume set after play(): the card nudges the
    // stream through wpctl, and so does the slat side that took its place
    Timer {
        id: volumeFix
        interval: 500
        onTriggered: {
            fixProc.command = ["bash", "-c",
                "wpctl status 2>/dev/null | awk 'quickshell/{id=$1; sub(/\\.$/,\"\",id)} END{if(id) system(\"wpctl set-volume \" id \" " + root.videoVolume.toFixed(2) + "\")}'"]
            fixProc.running = true
        }
    }
    Process { id: fixProc; command: ["true"] }
    function _fixVolume() {
        var f = faces[turnsDone % 2]
        if (active && f && f.type === "video") volumeFix.restart()
    }
    onVideoVolumeChanged: _fixVolume()

    // One slat per slot, then its two trails (skwd REVEAL_GHOST_LAG)
    Repeater {
        model: HM.COUNT * (1 + HM.REVEAL_GHOSTS.length)

        delegate: Item {
            id: slat
            required property int index
            readonly property int slot: index % HM.COUNT
            readonly property int level: Math.floor(index / HM.COUNT)
            readonly property var ghost: level > 0 ? HM.REVEAL_GHOSTS[level - 1] : null
            readonly property var st: root.active && slot < root.len
                                      ? root.slatState(slot, ghost ? ghost[0] : 0) : null
            readonly property var face: st ? st.face : null
            readonly property var geo: face ? root._sliceGeo(face.tall) : null

            // A trail only mid-turn, and only where it lags behind its slat
            visible: st !== null && (!ghost || (st.tMain > 0 && st.tMain < 1 && st.t > 0
                                                && Math.abs(st.t - st.tMain) > 1e-4))
            opacity: ghost ? ghost[1] : 1
            width: st ? st.w : 0
            height: st ? st.h : 0
            z: st ? st.z - level : 0

            transform: Matrix4x4 {
                matrix: {
                    var m = slat.st ? slat.st.m : null
                    if (!m) return Qt.matrix4x4()
                    return Qt.matrix4x4(m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7],
                                        m[8], m[9], m[10], m[11], m[12], m[13], m[14], m[15])
                }
            }

            // The card side: the real card, stretched to the slat
            ShaderEffectSource {
                anchors.fill: parent
                visible: slat.st !== null && slat.face === null
                sourceItem: slat.st ? slat.st.card : null
                hideSource: root.active
                live: true
                sourceRect: slat.st ? Qt.rect(0, (slat.st.card.height - slat.st.card.cardHeight) / 2,
                                              slat.st.card.cardWidth, slat.st.card.cardHeight)
                                    : Qt.rect(0, 0, 0, 0)
            }

            // The wallpaper side: this slat's band of the picture, cut at the
            // outer corners of the whole frame like a card
            Item {
                id: slice
                anchors.fill: parent
                visible: slat.face !== null

                readonly property bool tall: slat.face ? slat.face.tall : false
                readonly property bool first: slat.slot === 0
                readonly property bool last: slat.slot === root.len - 1

                layer.enabled: visible
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: sliceMask
                    maskThresholdMin: 0.3
                    blurEnabled: slat.ghost !== null
                    blurMax: 32
                    blur: slat.ghost ? slat.ghost[2] : 0
                }

                // Upright on screen: a column slat lies rotated -90
                ShaderEffectSource {
                    anchors.centerIn: parent
                    width: slice.tall ? parent.height : parent.width
                    height: slice.tall ? parent.width : parent.height
                    rotation: slice.tall ? 90 : 0
                    sourceItem: slat.face ? medias.itemAt(slat.st.side) : null
                    hideSource: true
                    live: true
                    sourceRect: {
                        var g = slat.geo
                        if (!g) return Qt.rect(0, 0, 0, 0)
                        var at = slat.slot * (g.w + root.gap)
                        return slice.tall ? Qt.rect(0, at, g.fw, g.w) : Qt.rect(at, 0, g.w, g.fh)
                    }
                }

                // Outer corners of the frame: top-left and bottom-right on
                // screen, which a column slat has at top-right / bottom-left
                CutShape {
                    id: sliceMask
                    anchors.fill: parent
                    layer.enabled: true
                    visible: false
                    fillColor: "white"
                    cutTopLeft: !slice.tall && slice.first ? 32 : 0
                    cutBottomRight: !slice.tall && slice.last ? 32 : 0
                    cutTopRight: slice.tall && slice.first ? 32 : 0
                    cutBottomLeft: slice.tall && slice.last ? 32 : 0
                }
                CutShape {
                    anchors.fill: parent
                    visible: slat.ghost === null
                    fillColor: "transparent"
                    strokeColor: CP.alpha(Theme.cyan, 0.35)
                    strokeWidth: 1
                    inset: 0.5
                    cutTopLeft: sliceMask.cutTopLeft
                    cutBottomRight: sliceMask.cutBottomRight
                    cutTopRight: sliceMask.cutTopRight
                    cutBottomLeft: sliceMask.cutBottomLeft
                }
            }
        }
    }
}
