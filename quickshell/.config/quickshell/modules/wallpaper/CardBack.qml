// CardBack.qml - the back of a wallpaper card (skwd-wall's card back, in the
// shell's own language): what the wallpaper is, and what can be done with it.
// Lives inside WallpaperCard; the card turns it over (I or right click) and
// hands every button press to the picker as action(name); a tag travels
// in the name ("tagAdd:neon", "tagRemove:neon").
import "../../common"
import "../../common/Colors.js" as CP
import "../../common/effects"
import QtQuick

Item {
    id: root

    property string title: ""
    property string type: "image"        // image, gif, video, scene
    property string source: "awww"
    property string path: ""
    property string tint: "#000000"
    property string resolution: ""
    property string fileSize: ""
    property bool   favorite: false
    property bool   inPlaylist: false
    property bool   hidden: false
    property var    tags: []             // the user's, removable
    property var    autoTags: []         // read from the wallpaper itself (WPE project.json)
    property bool   shown: false         // the back faces the viewer
    // Geometric: the card's outline, and the box inside it (0..1, left,
    // top, right, bottom) where the content fits
    property var    polygon: []
    property var    bodyRect: [0, 0, 1, 1]
    readonly property real _bodyW: width * (bodyRect[2] - bodyRect[0])
    readonly property real _bodyH: height * (bodyRect[3] - bodyRect[1])
    signal action(string name)

    // Scales with the card: a hand card is ~300 wide, a Slices card three times that
    readonly property real u: Math.max(0.75, Math.min(1.35, Math.min(_bodyW / 300, _bodyH / 430)))

    readonly property color typeColor: type === "gif" ? Theme.magenta
                                     : type === "video" ? Theme.yellow
                                     : type === "scene" ? Theme.neon : Theme.cyan

    // Rises in once the card has landed on its back
    property real rise: 0
    NumberAnimation on rise { id: riseIn; running: false; to: 1; duration: 320; easing.type: Easing.OutCubic }
    onShownChanged: {
        if (shown) { rise = 0; riseIn.restart() }
        else { riseIn.stop(); rise = 0; adder.editing = false }
    }

    // ── Plate ─────────────────────────────────────────────
    CutShape {
        anchors.fill: parent
        fillColor: CP.alpha(Theme.void_, 0.96)
        strokeColor: CP.alpha(Theme.cyan, 0.45)
        strokeWidth: 1
        inset: 0.5
        cutTopLeft: 32
        cutBottomRight: 32
        polygon: root.polygon
    }
    // Faint print of the wallpaper's own colour from the top
    Rectangle {
        anchors.fill: parent
        opacity: 0.18
        gradient: Gradient {
            GradientStop { position: 0.0; color: root.tint }
            GradientStop { position: 0.55; color: "transparent" }
        }
    }
    ScanlineOverlay { anchors.fill: parent; opacity: 0.06 }
    CornerAccents {
        visible: root.polygon.length === 0
        accentColor: CP.alpha(Theme.cyan, 0.55)
        size: Math.round(10 * root.u)
        showTopLeft: false
        showBottomRight: false
    }

    // A right click anywhere on the back turns it face up again
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        onClicked: root.action("flip")
    }

    // ── Content ───────────────────────────────────────────
    Item {
        id: body
        anchors.fill: parent
        anchors.leftMargin: root.bodyRect[0] * root.width + Math.round(16 * root.u)
        anchors.rightMargin: (1 - root.bodyRect[2]) * root.width + Math.round(16 * root.u)
        anchors.topMargin: root.bodyRect[1] * root.height + Math.round(22 * root.u)
        anchors.bottomMargin: (1 - root.bodyRect[3]) * root.height + Math.round(16 * root.u)
        opacity: root.rise
        transform: Translate { y: (1 - root.rise) * 14 * root.u }

        // Masthead: what this panel is, the favourite toggle
        Item {
            id: masthead
            width: parent.width
            height: Math.round(22 * root.u)

            Rectangle {
                id: bar
                width: 5
                height: parent.height
                color: Theme.yellow
            }
            Text {
                anchors.left: bar.right
                anchors.leftMargin: Math.round(8 * root.u)
                anchors.verticalCenter: parent.verticalCenter
                text: "DATA SHARD"
                font.family: Theme.font
                font.pixelSize: Math.round(11 * root.u)
                font.bold: true
                font.letterSpacing: 3
                color: Theme.yellow
            }
            BackToggle {
                anchors.right: favToggle.left
                anchors.rightMargin: Math.round(6 * root.u)
                anchors.verticalCenter: parent.verticalCenter
                on: root.hidden
                glyph: "\uf070"
                accent: Theme.amber
                onClicked: root.action("hide")
            }
            BackToggle {
                id: favToggle
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                on: root.favorite
                glyph: root.favorite ? "" : ""
                accent: Theme.red
                onClicked: root.action("favorite")
            }
        }

        Column {
            id: info
            anchors.top: masthead.bottom
            anchors.topMargin: Math.round(14 * root.u)
            width: parent.width
            spacing: Math.round(10 * root.u)

            Text {
                width: parent.width
                text: (root.title || root.path.split("/").pop()).toUpperCase()
                font.family: Theme.font
                font.pixelSize: Math.round(15 * root.u)
                font.bold: true
                font.letterSpacing: 1.5
                color: Colours.textPrimary
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
            }

            Row {
                spacing: Math.round(6 * root.u)
                BackChip { label: root.type.toUpperCase(); accent: root.typeColor }
                BackChip { label: root.source.toUpperCase(); accent: root.source === "wpe" ? Theme.yellow : Theme.cyan }
            }

            Rectangle { width: parent.width; height: 1; color: CP.alpha(Theme.yellow, 0.25) }

            Grid {
                columns: 2
                columnSpacing: Math.round(12 * root.u)
                rowSpacing: Math.round(5 * root.u)

                BackField { text: "RES" }
                BackValue { text: root.resolution !== "" ? root.resolution.replace("x", "×") : "—" }
                BackField { text: "SIZE" }
                BackValue { text: root.fileSize !== "" ? root.fileSize : "—" }
                BackField { text: "FILE" }
                BackValue {
                    width: info.width - Math.round(60 * root.u)
                    text: root.path.split("/").pop()
                    elide: Text.ElideMiddle
                }
                BackField { text: "TINT" }
                Row {
                    spacing: Math.round(6 * root.u)
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.round(10 * root.u)
                        height: width
                        color: root.tint
                        border.color: CP.alpha(Theme.cyan, 0.4)
                        border.width: 1
                    }
                    BackValue { text: root.tint.toUpperCase() }
                }
            }

            // Tags: the wallpaper's own (dim) and the user's (x removes); the
            // last chip turns into a field, Enter adds, Esc is done
            Flow {
                width: parent.width
                spacing: Math.round(5 * root.u)

                Repeater {
                    model: root.autoTags
                    BackTag { required property string modelData; label: modelData; auto: true }
                }
                Repeater {
                    model: root.tags
                    BackTag {
                        required property string modelData
                        label: modelData
                        onRemove: root.action("tagRemove:" + modelData)
                    }
                }

                Item {
                    id: adder
                    property bool editing: false
                    width: editing ? Math.max(Math.round(90 * root.u), tagInput.contentWidth + Math.round(18 * root.u))
                                   : addText.implicitWidth + Math.round(14 * root.u)
                    height: Math.round(18 * root.u)

                    CutShape {
                        anchors.fill: parent
                        fillColor: adder.editing ? CP.alpha(Theme.cyan, 0.10) : "transparent"
                        strokeColor: CP.alpha(Theme.cyan, adder.editing || addMouse.containsMouse ? 0.8 : 0.35)
                        strokeWidth: 1
                        inset: 0.5
                        cutTopLeft: 3
                        cutBottomRight: 3
                        Behavior on strokeColor { ColorAnimation { duration: 120 } }
                    }
                    Text {
                        id: addText
                        anchors.centerIn: parent
                        visible: !adder.editing
                        text: "+ TAG"
                        font.family: Theme.font
                        font.pixelSize: Math.round(9 * root.u)
                        font.letterSpacing: 2
                        color: CP.alpha(Theme.cyan, addMouse.containsMouse ? 1 : 0.6)
                    }
                    TextInput {
                        id: tagInput
                        anchors.fill: parent
                        anchors.leftMargin: Math.round(7 * root.u)
                        anchors.rightMargin: Math.round(7 * root.u)
                        verticalAlignment: TextInput.AlignVCenter
                        visible: adder.editing
                        font.family: Theme.font
                        font.pixelSize: Math.round(9 * root.u)
                        font.letterSpacing: 1.5
                        font.capitalization: Font.AllUppercase
                        color: Theme.cyan
                        selectionColor: CP.alpha(Theme.cyan, 0.4)
                        maximumLength: 32
                        onAccepted: {
                            var t = text.trim().toLowerCase()
                            if (t !== "") root.action("tagAdd:" + t)
                            text = ""
                        }
                        Keys.onEscapePressed: {
                            text = ""
                            adder.editing = false
                            root.action("tagsDone")
                        }
                    }
                    MouseArea {
                        id: addMouse
                        anchors.fill: parent
                        enabled: !adder.editing
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { adder.editing = true; tagInput.forceActiveFocus() }
                    }
                }
            }
        }

        // Actions at the foot of the card, wrapping on a narrow one
        Column {
            anchors.bottom: parent.bottom
            width: parent.width
            spacing: Math.round(8 * root.u)

            Item {
                width: parent.width
                height: Math.round(16 * root.u)
                Rectangle { id: abar; width: 5; height: parent.height; color: Theme.cyan }
                Text {
                    anchors.left: abar.right
                    anchors.leftMargin: Math.round(8 * root.u)
                    anchors.verticalCenter: parent.verticalCenter
                    text: "ACTIONS"
                    font.family: Theme.font
                    font.pixelSize: Math.round(10 * root.u)
                    font.bold: true
                    font.letterSpacing: 3
                    color: Theme.cyan
                }
            }

            Flow {
                width: parent.width
                spacing: Math.round(6 * root.u)

                BackButton { label: "APPLY"; accent: Theme.yellow; primary: true; onClicked: root.action("apply") }
                BackButton {
                    label: root.inPlaylist ? "− PLAYLIST" : "+ PLAYLIST"
                    accent: Theme.magenta
                    onClicked: root.action("playlist")
                }
                BackButton { label: "COPY PATH"; done: "COPIED"; accent: Theme.cyan; onClicked: root.action("copyPath") }
                BackButton {
                    visible: root.type === "image" || root.type === "gif"
                    label: "COPY IMAGE"; done: "COPIED"; accent: Theme.cyan
                    onClicked: root.action("copyImage")
                }
                BackButton {
                    visible: root.type === "scene"
                    label: "SCENE PROPS"; accent: Theme.neon
                    onClicked: root.action("sceneProps")
                }
                BackButton { label: "DELETE"; accent: Theme.red; onClicked: root.action("delete") }
            }

            Text {
                text: "I · FLIP BACK"
                font.family: Theme.font
                font.pixelSize: Math.round(8 * root.u)
                font.letterSpacing: 2
                color: CP.alpha(Theme.cyan, 0.4)
            }
        }
    }

    // ── Pieces ────────────────────────────────────────────
    component BackField: Text {
        font.family: Theme.font
        font.pixelSize: Math.round(9 * root.u)
        font.letterSpacing: 2
        color: CP.alpha(Theme.cyan, 0.55)
    }

    component BackValue: Text {
        font.family: Theme.hudFont
        font.pixelSize: Math.round(11 * root.u)
        font.letterSpacing: 1
        color: Colours.textPrimary
    }

    component BackChip: Item {
        id: chip
        property string label: ""
        property color accent: Theme.cyan
        width: chipText.implicitWidth + Math.round(12 * root.u)
        height: Math.round(18 * root.u)
        CutShape {
            anchors.fill: parent
            fillColor: CP.alpha(chip.accent, 0.12)
            strokeColor: CP.alpha(chip.accent, 0.6)
            strokeWidth: 1
            inset: 0.5
            cutTopLeft: 3
            cutBottomRight: 3
        }
        Text {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            font.family: Theme.font
            font.pixelSize: Math.round(9 * root.u)
            font.bold: true
            font.letterSpacing: 2
            color: chip.accent
        }
    }

    component BackTag: Item {
        id: tag
        property string label: ""
        property bool auto: false
        signal remove()
        width: tagText.implicitWidth + Math.round((auto ? 12 : 26) * root.u)
        height: Math.round(18 * root.u)
        CutShape {
            anchors.fill: parent
            fillColor: tag.auto ? "transparent" : CP.alpha(Theme.magenta, tagMouse.containsMouse ? 0.22 : 0.12)
            strokeColor: tag.auto ? CP.alpha(Theme.cyan, 0.3) : CP.alpha(Theme.magenta, 0.6)
            strokeWidth: 1
            inset: 0.5
            cutTopLeft: 3
            cutBottomRight: 3
            Behavior on fillColor { ColorAnimation { duration: 120 } }
        }
        Text {
            id: tagText
            x: Math.round(6 * root.u)
            anchors.verticalCenter: parent.verticalCenter
            text: "#" + tag.label.toUpperCase()
            font.family: Theme.font
            font.pixelSize: Math.round(9 * root.u)
            font.letterSpacing: 1.5
            color: tag.auto ? CP.alpha(Theme.cyan, 0.6) : Theme.magenta
        }
        Text {
            visible: !tag.auto
            anchors.right: parent.right
            anchors.rightMargin: Math.round(6 * root.u)
            anchors.verticalCenter: parent.verticalCenter
            text: "\u00d7"
            font.pixelSize: Math.round(11 * root.u)
            color: tagMouse.containsMouse ? Theme.red : CP.alpha(Theme.magenta, 0.6)
        }
        MouseArea {
            id: tagMouse
            anchors.fill: parent
            enabled: !tag.auto
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tag.remove()
        }
    }

    component BackButton: Item {
        id: btn
        property string label: ""
        property string done: ""          // shown for a moment after a press
        property color accent: Theme.cyan
        property bool primary: false
        property bool _done: false
        signal clicked()
        width: Math.ceil(btnText.implicitWidth + 18 * root.u)
        height: Math.round(26 * root.u)

        CutShape {
            anchors.fill: parent
            fillColor: btnMouse.containsMouse || btn.primary
                ? CP.alpha(btn.accent, btn.primary ? (btnMouse.containsMouse ? 0.28 : 0.16) : 0.12)
                : "transparent"
            strokeColor: CP.alpha(btn.accent, btnMouse.containsMouse ? 0.9 : 0.45)
            strokeWidth: btnMouse.containsMouse ? 1.5 : 1
            inset: 0.5
            cutTopLeft: 4
            cutBottomRight: 4
            Behavior on fillColor { ColorAnimation { duration: 120 } }
            Behavior on strokeColor { ColorAnimation { duration: 120 } }
        }
        Text {
            id: btnText
            anchors.centerIn: parent
            text: btn._done ? btn.done : btn.label
            font.family: Theme.font
            font.pixelSize: Math.round(10 * root.u)
            font.bold: btn.primary
            font.letterSpacing: 1.5
            color: btnMouse.containsMouse || btn.primary || btn._done ? btn.accent : CP.alpha(btn.accent, 0.7)
            Behavior on color { ColorAnimation { duration: 120 } }
        }
        Timer { id: doneTimer; interval: 1200; onTriggered: btn._done = false }
        MouseArea {
            id: btnMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (btn.done !== "") { btn._done = true; doneTimer.restart() }
                btn.clicked()
            }
        }
    }

    component BackToggle: Item {
        id: tog
        property bool on: false
        property string glyph: ""
        property color accent: Theme.red
        signal clicked()
        width: Math.round(24 * root.u)
        height: width
        CutShape {
            anchors.fill: parent
            fillColor: tog.on ? CP.alpha(tog.accent, 0.18) : "transparent"
            strokeColor: CP.alpha(tog.accent, togMouse.containsMouse || tog.on ? 0.85 : 0.4)
            strokeWidth: 1
            inset: 0.5
            cutTopRight: 4
            cutBottomLeft: 4
            Behavior on fillColor { ColorAnimation { duration: 120 } }
            Behavior on strokeColor { ColorAnimation { duration: 120 } }
        }
        Text {
            anchors.centerIn: parent
            text: tog.glyph
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: Math.round(11 * root.u)
            color: tog.on || togMouse.containsMouse ? tog.accent : CP.alpha(tog.accent, 0.6)
        }
        MouseArea {
            id: togMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tog.clicked()
        }
    }
}
