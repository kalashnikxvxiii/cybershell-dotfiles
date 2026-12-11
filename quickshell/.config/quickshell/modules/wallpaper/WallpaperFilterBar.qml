import "../../common/Colors.js" as CP
import "../../common"
import QtQuick.Layouts
import QtQuick

Item {
    id: root
    implicitHeight: 44
    implicitWidth: layout.implicitWidth + 24

    readonly property alias searchInputFocused: wallpaperSearch.inputFocused
    readonly property alias searchExpanded:     wallpaperSearch.expanded
    readonly property alias isLocalFilter:      wallpaperSearch.isLocalFilter
    readonly property alias resultsModel:       wallpaperSearch.resultsModel
    readonly property alias searching:          wallpaperSearch.searching

    property alias  currentSort:                wallpaperSearch.currentSort

    property bool   favoritesOnly:  false
    property int    favCount:       0
    property bool   hiddenShown:    false       // hidden wallpapers back in the carousel
    property int    hiddenCount:    0
    
    signal searchResultClicked(string thumbPath, string fullUrl)
    signal localFilterChanged(string keywords)
    signal searchFirstResult()

    function resubmit() { wallpaperSearch.resubmit() }

    function activateSearch() {
        wallpaperSearch.expanded = true
        wallpaperSearch.focusInput()
    }

    function loadMoreResults() {
        wallpaperSearch.loadMore()
    }

    function closeSearch() {
        wallpaperSearch.closeSearch()
    }

    CutShape {
        anchors.fill: parent
        fillColor: Theme.moduleBg
        strokeColor: CP.alpha(Theme.cyan, 0.3)
        strokeWidth: 1
        inset: 0.5
        cutTopLeft: 8
        cutTopRight: 8
    }

    RowLayout {
        id: layout
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 6
        
        // ── Layout: L or click = next, right click = previous ──────────
        Item {
            id: layoutChip
            // Fixed to the longest name so switching never shifts the bar
            Layout.preferredWidth: layoutMetrics.width + 34
            Layout.preferredHeight: 28

            TextMetrics {
                id: layoutMetrics
                font: layoutLabel.font
                text: "COLLECTION"
            }

            CutShape {
                anchors.fill: parent
                fillColor: CP.alpha(Theme.magenta, layoutMa.containsMouse ? 0.22 : 0.1)
                strokeColor: CP.alpha(Theme.magenta, layoutMa.containsMouse ? 0.9 : 0.55)
                strokeWidth: 1
                inset: 0.5
                cutTopLeft: 4
                cutBottomRight: 4
            }

            Row {
                anchors.centerIn: parent
                spacing: 6
                transform: Translate { id: layoutShift }
                Text {
                    text: "\u25E2"
                    color: Theme.magenta
                    font.pixelSize: 9
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    id: layoutLabel
                    text: WallpaperState.layoutMode.toUpperCase()
                    font.family: Theme.font
                    font.pixelSize: 11
                    font.letterSpacing: 2
                    font.bold: true
                    color: Theme.magenta
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            GlitchAnim {
                id: layoutGlitch
                labelTarget: layoutLabel
                shiftTarget: layoutShift
                baseColor: Theme.magenta
                c1: Theme.cyan
            }
            Connections {
                target: WallpaperState
                function onLayoutModeChanged() { layoutGlitch.restart() }
            }

            MouseArea {
                id: layoutMa
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => WallpaperState.cycleLayout(mouse.button === Qt.RightButton ? -1 : 1)
            }
        }

        // ── The Wall's arrangement or Geometric's curve; click = next, right = previous ──
        Item {
            id: variantChip
            readonly property bool hex: WallpaperState.layoutMode === "geometric"
            readonly property bool shown: WallpaperState.layoutMode === "wall" || hex
            Layout.preferredWidth: shown ? variantMetrics.width + 22 : 0
            Layout.preferredHeight: 28
            Layout.leftMargin: shown ? 0 : -6
            opacity: shown ? 1 : 0
            clip: true

            Behavior on Layout.preferredWidth { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on Layout.leftMargin     { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on opacity               { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

            TextMetrics {
                id: variantMetrics
                font: variantLabel.font
                text: "JUSTIFIED"
            }

            CutShape {
                anchors.fill: parent
                fillColor: CP.alpha(Theme.magenta, variantMa.containsMouse ? 0.16 : 0)
                strokeColor: CP.alpha(Theme.magenta, variantMa.containsMouse ? 0.8 : 0.35)
                strokeWidth: 1
                inset: 0.5
                cutTopRight: 4
                cutBottomLeft: 4
                Behavior on fillColor { ColorAnimation { duration: 120 } }
                Behavior on strokeColor { ColorAnimation { duration: 120 } }
            }

            Text {
                id: variantLabel
                anchors.centerIn: parent
                text: (variantChip.hex ? WallpaperState.hexCurve : WallpaperState.wallVariant).toUpperCase()
                font.family: Theme.font
                font.pixelSize: 10
                font.letterSpacing: 2
                color: CP.alpha(Theme.magenta, 0.85)
                transform: Translate { id: variantShift }
            }

            GlitchAnim {
                id: variantGlitch
                labelTarget: variantLabel
                shiftTarget: variantShift
                baseColor: CP.alpha(Theme.magenta, 0.85)
                c1: Theme.cyan
            }
            Connections {
                target: WallpaperState
                function onWallVariantChanged() { variantGlitch.restart() }
                function onHexCurveChanged() { variantGlitch.restart() }
            }

            MouseArea {
                id: variantMa
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    var step = mouse.button === Qt.RightButton ? -1 : 1
                    if (variantChip.hex) WallpaperState.cycleHexCurve(step)
                    else WallpaperState.cycleWallVariant(step)
                }
            }
        }

        // ── Geometric's card shape; click = next, right = previous ──
        Item {
            id: shapeChip
            readonly property bool shown: WallpaperState.layoutMode === "geometric"
            Layout.preferredWidth: shown ? shapeMetrics.width + 22 : 0
            Layout.preferredHeight: 28
            Layout.leftMargin: shown ? 0 : -6
            opacity: shown ? 1 : 0
            clip: true

            Behavior on Layout.preferredWidth { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on Layout.leftMargin     { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on opacity               { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

            TextMetrics {
                id: shapeMetrics
                font: shapeLabel.font
                text: "TRIANGLE"
            }

            CutShape {
                anchors.fill: parent
                fillColor: CP.alpha(Theme.magenta, shapeMa.containsMouse ? 0.16 : 0)
                strokeColor: CP.alpha(Theme.magenta, shapeMa.containsMouse ? 0.8 : 0.35)
                strokeWidth: 1
                inset: 0.5
                cutTopRight: 4
                cutBottomLeft: 4
                Behavior on fillColor { ColorAnimation { duration: 120 } }
                Behavior on strokeColor { ColorAnimation { duration: 120 } }
            }

            Text {
                id: shapeLabel
                anchors.centerIn: parent
                text: WallpaperState.hexShape.toUpperCase()
                font.family: Theme.font
                font.pixelSize: 10
                font.letterSpacing: 2
                color: CP.alpha(Theme.magenta, 0.85)
                transform: Translate { id: shapeShift }
            }

            GlitchAnim {
                id: shapeGlitch
                labelTarget: shapeLabel
                shiftTarget: shapeShift
                baseColor: CP.alpha(Theme.magenta, 0.85)
                c1: Theme.cyan
            }
            Connections {
                target: WallpaperState
                function onHexShapeChanged() { shapeGlitch.restart() }
            }

            MouseArea {
                id: shapeMa
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => WallpaperState.cycleHexShape(mouse.button === Qt.RightButton ? -1 : 1)
            }
        }

        Rectangle {
            Layout.preferredWidth: 1
            Layout.preferredHeight: 28
            Layout.alignment: Qt.AlignVCenter
            color: CP.alpha(Theme.cyan, 0.25)
        }

        // ── Favorites filter ──────────────────────────────────────────
        Item {
            Layout.preferredWidth: favFilterVisible ? favLabel.implicitWidth + 20 : 0
            Layout.preferredHeight: 28
            Layout.rightMargin: favFilterVisible ? 0 : -6
            opacity: favFilterVisible ? 1 : 0
            clip: true

            property bool favFilterVisible: root.favCount > 0 || root.favoritesOnly

            readonly property bool active: root.favoritesOnly

            Behavior on Layout.preferredWidth   { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on Layout.rightMargin      { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on opacity                 { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

            CutShape {
                anchors.fill: parent
                fillColor: parent.active ? CP.alpha(Theme.red, 0.2) : "transparent"
                strokeColor: parent.active ? Theme.red : CP.alpha(Theme.red, 0.3)
                strokeWidth: 1
                inset: 0.5
                cutTopLeft: 4
                cutBottomRight: 4
            }

            Text {
                id: favLabel
                anchors.centerIn: parent
                text: "\u2665"
                font.pixelSize: 12
                color: parent.active ? Theme.red : Colours.textMuted
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.favoritesOnly = !root.favoritesOnly
            }
        }

        // ── Hidden wallpapers (hidden from a card's back) ──────────
        Item {
            Layout.preferredWidth: hidFilterVisible ? hidLabel.implicitWidth + 20 : 0
            Layout.preferredHeight: 28
            Layout.rightMargin: hidFilterVisible ? 0 : -6
            opacity: hidFilterVisible ? 1 : 0
            clip: true

            property bool hidFilterVisible: root.hiddenCount > 0 || root.hiddenShown

            readonly property bool active: root.hiddenShown

            Behavior on Layout.preferredWidth   { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on Layout.rightMargin      { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on opacity                 { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

            CutShape {
                anchors.fill: parent
                fillColor: parent.active ? CP.alpha(Theme.amber, 0.2) : "transparent"
                strokeColor: parent.active ? Theme.amber : CP.alpha(Theme.amber, 0.3)
                strokeWidth: 1
                inset: 0.5
                cutTopLeft: 4
                cutBottomRight: 4
            }

            Text {
                id: hidLabel
                anchors.centerIn: parent
                text: "\uf070 " + root.hiddenCount
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
                color: parent.active ? Theme.amber : Colours.textMuted
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.hiddenShown = !root.hiddenShown
            }
        }

        // ── Macro filters ──────────────────────────────────────────
        Repeater {
            model: ["all", "awww", "wpe"]
            delegate: Item {
                Layout.preferredWidth: macroLabel.implicitWidth + 20
                Layout.preferredHeight: 28

                required property string modelData
                required property int index

                readonly property bool active: WallpaperState.macroFilter === modelData

                CutShape {
                    anchors.fill: parent
                    fillColor: parent.active ? CP.alpha(Theme.cyan, 0.2) : "transparent"
                    strokeColor: parent.active ? Colours.accentSecondary : CP.alpha(Theme.cyan, 0.2)
                    strokeWidth: 1
                    inset: 0.5
                    cutTopLeft: 4
                    cutBottomRight: 4
                }

                Text {
                    id: macroLabel
                    anchors.centerIn: parent
                    text: modelData.toUpperCase()
                    font.family: Theme.font
                    font.pixelSize: 11
                    font.letterSpacing: 2
                    font.bold: parent.active
                    color: parent.active ? Colours.accentSecondary : Colours.textMuted
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: WallpaperState.macroFilter = modelData
                }
            }
        }

        // ── Sub-Filters (animated expand) ────────────────────────────────────────────────────────────
        Repeater {
            id: subRepeater
            model: {
                if (WallpaperState.macroFilter === "awww") return ["image", "gif"]
                if (WallpaperState.macroFilter === "wpe") return ["scene", "video"]
                return []
            }
            delegate: Item {
                required property string modelData
                Layout.preferredWidth: subVisible ? subLabel.implicitWidth + 16 : 0
                Layout.preferredHeight: 24
                opacity: subVisible ? 1 : 0
                clip: true

                property bool subVisible : WallpaperState.macroFilter !== "all"
                readonly property bool active: WallpaperState.subFilter === modelData

                Behavior on Layout.preferredWidth { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

                CutShape {
                    anchors.fill: parent
                    fillColor: parent.active ? CP.alpha(Theme.yellow, 0.15) : "transparent"
                    strokeColor: parent.active
                                ? Colours.accentPrimary
                                : CP.alpha(Theme.yellow, 0.2)
                    strokeWidth: 1
                    inset: 0.5
                    cutTopLeft: 3
                    cutBottomRight: 3
                }

                Text {
                    id: subLabel
                    anchors.centerIn: parent
                    text: modelData.toUpperCase()
                    font.family: Theme.font
                    font.pixelSize: 10
                    font.letterSpacing: 1
                    color: parent.active ? Colours.accentPrimary : Colours.textMuted
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        WallpaperState.subFilter =
                            WallpaperState.subFilter === modelData ? "" : modelData
                    }
                }
            }
        }

        // ── Separator ────────────────────────────────────────────────
        Rectangle {
            Layout.preferredWidth: 1
            Layout.preferredHeight: 28
            Layout.alignment: Qt.AlignVCenter
            color: CP.alpha(Theme.cyan, 0.25)
        }

        // ── Color circles ──────────────────────────────────────────────
        Repeater {
            model: [
                "#ff0000", "#ff8800", "#ffff00", "#00ff00",
                "#0088ff", "#8800ff", "#ff00ff", "#888888"
            ]
            delegate: Item {
                required property string modelData
                Layout.preferredWidth: 20
                Layout.preferredHeight: 20
                readonly property bool active: WallpaperState.colorFilter === modelData

                CutShape {
                    anchors.centerIn: parent
                    width: 12; height: 12
                    cutBottomRight: 3
                    fillColor: modelData
                    strokeColor: parent.active ? "#ffffff" : "transparent"
                    strokeWidth: 2
                    inset: 0.5
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        WallpaperState.colorFilter =
                            WallpaperState.colorFilter === modelData ? "" : modelData
                    }
                }
            }
        }

        // ── Clear color filter ────────────────────────────────────────────────
        Item {
            Layout.preferredWidth: 20
            Layout.preferredHeight: 20
            visible: WallpaperState.colorFilter !== ""

            Text {
                anchors.centerIn: parent
                text: "\u2715"      // x
                font.pixelSize: 12
                color: Colours.textMuted
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: WallpaperState.colorFilter = ""
            }
        }

        // ── Separator before search ─────────────────────────────────
        Rectangle {
            Layout.preferredWidth: 1
            Layout.preferredHeight: 28
            Layout.alignment: Qt.AlignVCenter
            color: CP.alpha(Theme.cyan, 0.25)
        }

        WallpaperSearch {
            id: wallpaperSearch
            Layout.preferredHeight: 32
            onFirstResultReady: root.searchFirstResult()
            onLocalFilterChanged: keywords => root.localFilterChanged(keywords)
        }
    }
}