pragma ComponentBehavior: Bound

import "../../common/Colors.js" as CP
import "../../common"
import QtQuick

// The STAGE tab of WpeSettings: a layout's stage (skwd-wall's grid stage
// and flow for the Wall, its hex grid, curve and deforms for Geometric,
// its stack for Collection),
// live on the cards. Presets on top: the built-in ones and the user's,
// saved with a name, apart for each layout.
Item {
    id: root

    property string kind: "wall"            // "wall" | "hex" | "col"

    signal focusReturn()

    readonly property var _stageNow: WallpaperState.stageOf(kind)
    readonly property var builtins: kind === "col" ? [
        { name: "CRATE",   stage: {} },
        { name: "UPRIGHT", stage: { lean: 0, pitch: 14, spacing: 30 } },
        { name: "DEEP",    stage: { count: 11, spacing: 11, lean: 30, pitch: 58 } },
        { name: "WIDE",    stage: { size: 56, count: 5, spacing: 22 } }
    ] : kind === "hex" ? [
        { name: "FLAT",    stage: {} },
        { name: "TILT",    stage: { rotation: -6, perspective: 12, depthAngle: 90 } },
        { name: "LENS",    stage: { lens: 45, lensRadius: 700 } },
        { name: "ORBIT",   stage: { orbit: 70, orbitRadius: 900 } },
        { name: "TWIST",   stage: { twist: 30, orbitRadius: 1200 } },
        { name: "SCATTER", stage: { scatter: 30 } }
    ] : [
        { name: "FLAT",    stage: {} },
        { name: "TILT",    stage: { rotation: -6, perspective: 12, depthAngle: 90 } },
        { name: "SKEW",    stage: { shearX: -18 } },
        { name: "WAVE",    stage: { flowWave: 60, flowFreq: 1.5 } },
        { name: "SCATTER", stage: { scatter: 40, variance: 25 } }
    ]
    readonly property var stageRows: [
        { key: "scale",       label: "SCALE",       min: 25,   max: 250, suffix: "%" },
        { key: "rotation",    label: "ROTATION",    min: -45,  max: 45,  suffix: "°" },
        { key: "offsetX",     label: "OFFSET X",    min: -100, max: 100, suffix: "%" },
        { key: "offsetY",     label: "OFFSET Y",    min: -100, max: 100, suffix: "%" },
        { key: "perspective", label: "PERSPECTIVE", min: -80,  max: 80,  suffix: "%" },
        { key: "depthAngle",  label: "DEPTH ANGLE", min: -180, max: 180, suffix: "°" },
        { key: "shearX",      label: "SHEAR X",     min: -100, max: 100, suffix: "%" },
        { key: "shearY",      label: "SHEAR Y",     min: -100, max: 100, suffix: "%" }
    ]
    readonly property var flowRows: [
        { key: "flowWave", label: "WAVE",           min: -200, max: 200, suffix: "PX" },
        { key: "flowFreq", label: "FREQUENCY",      min: 0.1,  max: 8,   suffix: "", decimals: 1 },
        { key: "scatter",  label: "SCATTER",        min: 0,    max: 150, suffix: "PX" },
        { key: "variance", label: "SCALE VARIANCE", min: 0,    max: 75,  suffix: "%" }
    ]
    // skwd's hex settings and bounds
    readonly property var gridRows: [
        { key: "rows",    label: "ROWS",    min: 1,    max: 6,   suffix: "" },
        { key: "cols",    label: "COLUMNS", min: 3,    max: 15,  suffix: "" },
        { key: "size",    label: "SIZE",    min: 40,   max: 200, suffix: "PX" },
        { key: "aspect",  label: "ASPECT",  min: 50,   max: 200, suffix: "%" },
        { key: "gapX",    label: "GAP X",   min: -100, max: 256, suffix: "PX" },
        { key: "gapY",    label: "GAP Y",   min: -100, max: 256, suffix: "PX" },
        { key: "stagger", label: "STAGGER", min: -100, max: 150, suffix: "%" }
    ]
    readonly property var curveRows: [
        { key: "strength", label: "INTENSITY", min: -3,   max: 3, suffix: "", decimals: 1 },
        { key: "freq",     label: "FREQUENCY", min: 0.25, max: 6, suffix: "", decimals: 2 }
    ]
    readonly property var deformRows: [
        { key: "lens",        label: "LENS",         min: -50,  max: 150,  suffix: "%" },
        { key: "lensRadius",  label: "LENS RADIUS",  min: 100,  max: 2400, suffix: "PX" },
        { key: "orbit",       label: "ORBIT",        min: -100, max: 100,  suffix: "%" },
        { key: "orbitRadius", label: "ORBIT RADIUS", min: 100,  max: 2400, suffix: "PX" },
        { key: "twist",       label: "TWIST",        min: -180, max: 180,  suffix: "°" },
        { key: "scatter",     label: "SCATTER",      min: 0,    max: 160,  suffix: "PX" }
    ]
    // skwd's collection settings and bounds
    readonly property var colRows: [
        { key: "size",    label: "CARD SIZE",     min: 15, max: 70, suffix: "%" },
        { key: "spacing", label: "STACK SPACING", min: 0,  max: 60, suffix: "%" },
        { key: "count",   label: "VISIBLE CARDS", min: 3,  max: 21, suffix: "" },
        { key: "lean",    label: "CARD LEAN",     min: 0,  max: 70, suffix: "°" },
        { key: "pitch",   label: "VIEW ANGLE",    min: 0,  max: 80, suffix: "°" }
    ]
    readonly property var groups: kind === "col" ? [{ label: "STACK", rows: colRows }]
        : kind === "hex"
        ? [{ label: "STAGE", rows: stageRows }, { label: "GRID", rows: gridRows },
           { label: "CURVE", rows: curveRows }, { label: "DEFORM", rows: deformRows }]
        : [{ label: "STAGE", rows: stageRows }, { label: "FLOW", rows: flowRows }]

    function _same(s) {
        var full = Object.assign({}, WallpaperState.stageDefaultsOf(kind), s)
        for (var k in full) if (full[k] !== root._stageNow[k]) return false
        return true
    }
    function _save() {
        var name = nameInput.text.trim().toUpperCase()
        if (!name || root.builtins.some(p => p.name === name)) return
        WallpaperState.saveStagePreset(root.kind, name)
        nameInput.text = ""
        root.focusReturn()
    }

    Flickable {
        id: flick
        anchors.fill: parent
        anchors.margins: 10
        anchors.rightMargin: 14
        clip: true
        contentHeight: col.height
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: col
            width: flick.width
            spacing: 6

            Group { label: "PRESETS" }

            Flow {
                width: col.width
                spacing: 6

                Repeater {
                    model: root.builtins.concat(WallpaperState.stagePresetsOf(root.kind).map(p => ({ name: p.name, stage: p.stage, user: true })))
                    Item {
                        id: chip
                        required property var modelData
                        readonly property bool active: root._same(modelData.stage)
                        width: chipLbl.implicitWidth + (modelData.user ? 34 : 20)
                        height: 20

                        CutShape {
                            anchors.fill: parent
                            fillColor: chip.active ? CP.alpha(Theme.cyan, 0.2)
                                     : chipMa.containsMouse ? CP.alpha(Theme.yellow, 0.12) : "transparent"
                            strokeColor: chip.active ? Colours.accentSecondary : CP.alpha(Theme.yellow, 0.4)
                            strokeWidth: 1; inset: 0.5
                            cutTopLeft: 3; cutBottomRight: 3
                            Behavior on fillColor { ColorAnimation { duration: 120 } }
                        }
                        Text {
                            id: chipLbl
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: chip.modelData.name
                            font.family: Theme.font; font.pixelSize: 9; font.letterSpacing: 1.5
                            color: chip.active ? Colours.accentSecondary : Colours.accentPrimary
                        }
                        MouseArea {
                            id: chipMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: WallpaperState.applyStage(root.kind, chip.modelData.stage)
                        }
                        // The user's presets can go
                        Text {
                            visible: chip.modelData.user === true
                            anchors.right: parent.right
                            anchors.rightMargin: 7
                            anchors.verticalCenter: parent.verticalCenter
                            text: "×"
                            font.family: Theme.font; font.pixelSize: 11
                            color: delMa.containsMouse ? Colours.accentDanger : CP.alpha(Theme.red, 0.55)
                            MouseArea {
                                id: delMa
                                anchors.fill: parent
                                anchors.margins: -4
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: WallpaperState.deleteStagePreset(root.kind, chip.modelData.name)
                            }
                        }
                    }
                }

                // Name + SAVE: the current stage as a preset
                Item {
                    width: 96; height: 20
                    CutShape {
                        anchors.fill: parent
                        fillColor: CP.alpha(Theme.cyan, 0.06)
                        strokeColor: nameInput.activeFocus ? Colours.accentSecondary : CP.alpha(Theme.cyan, 0.3)
                        strokeWidth: 1; inset: 0.5
                        cutTopLeft: 3; cutBottomRight: 3
                    }
                    TextInput {
                        id: nameInput
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        verticalAlignment: TextInput.AlignVCenter
                        clip: true
                        maximumLength: 16
                        font.family: Theme.font; font.pixelSize: 9; font.letterSpacing: 1
                        font.capitalization: Font.AllUppercase
                        color: Colours.accentSecondary
                        selectionColor: CP.alpha(Theme.cyan, 0.35)
                        onAccepted: root._save()
                        // Unhandled keys must not reach the carousel shortcuts behind
                        Keys.priority: Keys.AfterItem
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Escape) root.focusReturn()
                            event.accepted = true
                        }
                        Text {
                            visible: !nameInput.text && !nameInput.activeFocus
                            anchors.verticalCenter: parent.verticalCenter
                            text: "NAME"
                            font: nameInput.font
                            color: Colours.textMuted
                        }
                    }
                }
                Item {
                    width: saveLbl.implicitWidth + 20; height: 20
                    opacity: nameInput.text.trim() ? 1 : 0.4
                    CutShape {
                        anchors.fill: parent
                        fillColor: saveMa.containsMouse ? CP.alpha(Theme.yellow, 0.22) : CP.alpha(Theme.yellow, 0.08)
                        strokeColor: CP.alpha(Theme.yellow, 0.45)
                        strokeWidth: 1; inset: 0.5
                        cutTopLeft: 3; cutBottomRight: 3
                        Behavior on fillColor { ColorAnimation { duration: 120 } }
                    }
                    Text {
                        id: saveLbl
                        anchors.centerIn: parent
                        text: "SAVE"
                        font.family: Theme.font; font.pixelSize: 9; font.letterSpacing: 1.5
                        color: Colours.accentPrimary
                    }
                    MouseArea {
                        id: saveMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root._save()
                    }
                }
            }

            Repeater {
                model: root.groups
                Column {
                    required property var modelData
                    width: col.width
                    spacing: 6
                    Group { label: parent.modelData.label }
                    Sliders { rows: parent.modelData.rows }
                }
            }
        }
    }

    component Group: Text {
        height: 22
        verticalAlignment: Text.AlignBottom
        property string label
        text: "◢ " + label
        font.family: Theme.font; font.pixelSize: 10; font.bold: true; font.letterSpacing: 3
        color: Colours.accentSecondary
    }

    component Sliders: Grid {
        id: grid
        property var rows: []
        columns: 2
        columnSpacing: 16
        rowSpacing: 2
        Repeater {
            model: grid.rows
            Slider {
                required property var modelData
                width: (col.width - grid.columnSpacing) / 2
                label: modelData.label
                suffix: modelData.suffix
                minValue: modelData.min
                maxValue: modelData.max
                isInt: !modelData.decimals
                decimals: modelData.decimals || 0
                value: root._stageNow[modelData.key] ?? 0     // briefly missing while the layout switches
                onValueEdited: v => WallpaperState.setStage(root.kind, modelData.key, v)
            }
        }
    }
}
