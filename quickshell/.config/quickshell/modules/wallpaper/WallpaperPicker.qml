import "../../common/Colors.js" as CP
import "./WallpaperConst.js" as WC
import "HandMath.js" as HM
import "StackMath.js" as SM
import "../../common/effects"
import "../../common"
import Quickshell.Wayland
import Quickshell.Io
import Quickshell
import QtQuick.Layouts
import QtQuick.Effects
import QtQuick
import WpePreview 1.0

Scope {
    id: root

    readonly property string scriptsDir: "/home/kalashnikxv/.config/quickshell/scripts"
    readonly property string themerDir: "/home/kalashnikxv/.config/hypr/scripts"
    readonly property string wpeBaseDir: "/home/kalashnikxv/.config/steamcmd-isolated/.steam/SteamApps/workshop/content/431960"
    // Where steamcmd assembles an item before moving it into place.
    readonly property string wpeStagingDir:
        root.wpeBaseDir.replace("/content/", "/downloads/")
    readonly property bool isActiveScreen:
        WallpaperState.pickerOpen && screen.name === WallpaperState.activeScreen

    // Card hand: the picker fades in and out instead of popping; the window
    // stays mapped until the fade-out is over. Other layouts snap as before.
    readonly property bool handFade: WallpaperState.layoutMode === "hand"
    property real fade: isActiveScreen ? 1 : 0
    Behavior on fade {
        enabled: root.handFade
        NumberAnimation { duration: 260; easing.type: Easing.InOutQuad }
    }
    
    required property var screen

    property string _pendingDownloadTitle:  ""
    property string _playlistPreviewPath:   ""
    property string localFilterKeywords:    ""
    property string _pendingDownloadUrl:    ""
    property string originalWallpaper:      ""
    property string downloadingTitle:       ""
    property string _searchFileSize:        ""
    property string downloadingUrl:         ""
    property string _currentSize:           ""
    property string _currentRes:            ""
    property bool   searchPreviewLoading:   false
    property bool   wpePreviewActive:       false
    property bool   deleteDialogOpen:       false
    property bool   previewShown:           false
    // Why the last WPE preview or download did not happen. Every failure
    // along that path used to be silent: the shell script's output was
    // discarded and a steamcmd failure only cleared state, so a broken
    // preview looked exactly like one that had never been asked for.
    property string previewError:           ""
    // A preview asked for with the arrow keys leaves the pointer wherever
    // it was -- usually over the results panel or the preview card, which
    // are exactly the items that keep the picker opaque. The preview then
    // runs behind a UI that never dims, and looks like it never started.
    property bool   _previewKeyboard:       false
    property bool   downloading:            false
    property bool   _skipInit:              false
    property real   downloadProgress:       0
    property var    searchResultsModel:     null
    property var    localBasenames:         ({})
    property var    allEntries:             []
    property var    favorites:              ({})
    property int    _carouselPreviewIdx:    -1
    property int    _searchPreviewIdx:      -1
    property int    _previewMsgIdx:         0
    property int    downloadCount:          0
    property int    favCount:               0
    // From a card's back: wallpapers hidden from the carousel and the user's
    // tags, both keyed by path
    property var    hidden:                 ({})
    property int    hiddenCount:            0
    property var    tags:                   ({})

    // Phase 2: WPE trial downloads from search preview
    // Map of wpeId → true for WPEs downloaded just to preview (not promoted to catalog).
    // Cleaned up on picker close unless promoted via apply (Enter).
    property var    _trialDownloads:           ({})
    property string _currentTrialId:           ""
    property string _pendingTrialWpeId:        ""
    property bool   _trialDownloading:         false
    property real   _trialDownloadProgress:    0

    ListModel { id: wallpaperModel }

    Process {
        id: searchPreviewProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: line => {
                line = line.trim()
                if (line.startsWith("OK:")) {
                    var path = line.substring(3)
                    // Rotate: delete the previous /tmp download (never delete cache paths)
                    if (root._lastSearchPreviewTmp !== "" && root._lastSearchPreviewTmp !== path
                        && root._lastSearchPreviewTmp.startsWith("/tmp/")) {
                        Quickshell.execDetached(["rm", "-f", root._lastSearchPreviewTmp])
                    }
                    if (path.startsWith("/tmp/")) root._lastSearchPreviewTmp = path
                    WallpaperState.setScreenWallpaper(root.screen.name, path)
                    WallpaperState.setScreenKind(root.screen.name, "static")
                }
            }
        }
        onRunningChanged: if (!running) root.searchPreviewLoading = false
    }

    property string _lastSearchPreviewTmp: ""

    Process {
        id: searchSizeProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                var bytes = parseInt(data.trim())
                root._searchFileSize = isNaN(bytes) ? "" : root.formatSize(bytes)
            }
        }
    }

    Process {
        id: sizeProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                var bytes = parseInt(data.trim())
                root._currentSize = isNaN(bytes) ? "" : root.formatSize(bytes)
            }
        }
    }

    function formatSize(bytes) {
        if (!bytes || bytes <= 0) return ""
        if (bytes >= 1073741824) return (bytes / 1073741824).toFixed(1) + " GB"
        if (bytes >= 1048576) return (bytes / 1048576).toFixed(1) + " MB"
        return Math.round(bytes / 1024) + " KB"
    }

    function updateCurrentSize() {
        var idx = carousel.currentIndex
        if (idx < 0 || idx >= wallpaperModel.count) {
            _currentSize = ""
            return
        }
        var entry = wallpaperModel.get(idx)
        if (entry.source === "wpe" && entry.videoFile !== "") {
            sizeProc.command = ["bash", "-c",
                "stat -c%s '" + entry.videoFile + "' 2>/dev/null"]
        } else if (entry.source === "wpe") {
            sizeProc.command = ["bash", "-c",
                "du -sb '" + entry.path + "' 2>/dev/null | awk '{print $1}'"]
        } else {
            sizeProc.command = ["bash", "-c",
                "stat -c%s '" + entry.path + "' 2>/dev/null"]
        }
        sizeProc.running = false
        sizeProc.running = true
    }

    Process {
        id: favLoadProc
        command: ["bash", "-c", "cat $HOME/.cache/wallpaper-picker/favorites.json 2>/dev/null || echo '{}'"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                try {
                    root.favorites = JSON.parse(data)
                    var c = 0; for (var k in root.favorites) c++
                    root.favCount = c
                } catch(e) {}
            }
        }
    }

    // Buttons on the back of the current card (CardBack.qml)
    function cardBackAction(name) {
        var i = carousel.currentIndex
        if (i < 0 || i >= wallpaperModel.count) return
        var e = wallpaperModel.get(i)
        switch (name) {
        case "flip":      carousel.closeFlip(); break
        case "apply":     root.applyWallpaper(); break
        case "favorite":  root.toggleFavorite(); break
        case "playlist":  PlaylistState.toggleEntry(e.path, e.type, e.title || "", e.source, e.thumb || e.path); break
        case "copyPath":  Quickshell.execDetached(["wl-copy", "--", e.path]); break
        case "copyImage":
            Quickshell.execDetached(["sh", "-c", 'wl-copy --type "$(file -b --mime-type "$1")" < "$1"', "sh", e.path])
            break
        case "delete":    root.deleteDialogOpen = true; break
        case "hide":      root.toggleHidden(); break
        case "sceneProps": wpeSettings.tab = "wpe"; wpeSettings.open = true; break
        case "tagsDone":  mainLayout.forceActiveFocus(); break
        default:
            if (name.indexOf("tagAdd:") === 0) root.setTag(name.substring(7), true)
            else if (name.indexOf("tagRemove:") === 0) root.setTag(name.substring(10), false)
        }
    }

    function toggleFavorite() {
        var idx = carousel.currentIndex
        if (idx < 0 || idx >= wallpaperModel.count) return
        var path = wallpaperModel.get(idx).path
        var f = root.favorites
        if (f[path]) {
            delete f[path]
        } else {
            f[path] = true
        }
        root.favorites = f
        var c = 0; for (var k in f) c++
        root.favCount = c
        favFile.setText(JSON.stringify(f))
    }

    // favorites.json used to be written by a placeholder command that never
    // ran ("| ..."): toggles were lost on restart. Written here instead.
    FileView {
        id: favFile
        path: Quickshell.env("HOME") + "/.cache/wallpaper-picker/favorites.json"
        printErrors: false
    }

    FileView {
        id: hiddenFile
        path: Quickshell.env("HOME") + "/.cache/wallpaper-picker/hidden.json"
        printErrors: false
        onLoaded: {
            try { root.hidden = JSON.parse(text()) } catch (e) { root.hidden = {} }
            root.hiddenCount = Object.keys(root.hidden).length
        }
    }

    FileView {
        id: tagsFile
        path: Quickshell.env("HOME") + "/.cache/wallpaper-picker/tags.json"
        printErrors: false
        onLoaded: { try { root.tags = JSON.parse(text()) } catch (e) { root.tags = {} } }
    }

    function _currentPath() {
        var i = carousel.currentIndex
        return i >= 0 && i < wallpaperModel.count ? wallpaperModel.get(i).path : ""
    }

    // Out of the carousel, or, with the hidden filter on (only hidden ones
    // shown), back in it; the carousel moves to the nearest card still visible
    function toggleHidden() {
        var path = _currentPath()
        if (path === "") return
        var h = Object.assign({}, root.hidden)
        if (h[path]) delete h[path]
        else h[path] = true
        root.hidden = h
        root.hiddenCount = Object.keys(h).length
        hiddenFile.setText(JSON.stringify(h))
        if (filterBar.hiddenShown && root.hiddenCount === 0) filterBar.hiddenShown = false
        else Qt.callLater(carousel.updateCards)
    }

    function setTag(tag, on) {
        var path = _currentPath()
        if (path === "" || tag === "") return
        var t = Object.assign({}, root.tags)
        var list = (t[path] || []).filter(x => x !== tag)
        if (on) list.push(tag)
        if (list.length > 0) t[path] = list
        else delete t[path]
        root.tags = t
        tagsFile.setText(JSON.stringify(t))
    }

    // Tags a WPE item brings along (project.json), for the card that is turned
    property var flipAutoTags: []
    FileView {
        id: wpeProjectFile
        path: {
            var i = carousel.flippedIndex
            if (i < 0 || i >= wallpaperModel.count) return ""
            var e = wallpaperModel.get(i)
            return e.source === "wpe" ? e.path + "/project.json" : ""
        }
        printErrors: false
        onLoaded: {
            try { root.flipAutoTags = (JSON.parse(text()).tags || []).map(t => String(t).toLowerCase()) }
            catch (e) { root.flipAutoTags = [] }
        }
        onPathChanged: if (path === "") root.flipAutoTags = []
    }

    Process {
        id: steamAuthProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                if (data.indexOf("Waiting for confirmation") !== -1) {
                    steamAuthDialog.step = "confirming"
                } else if (data.indexOf("Unloading Steam API") !== -1 && steamAuthDialog.step === "confirming") {
                    steamAuthDialog.step = "success"
                } else if (data.indexOf("Invalid Password") !== -1) {
                    steamAuthDialog.step = "error"
                    steamAuthDialog.errorText = "INVALID PASSWORD"
                } else if (data.indexOf("Rate Limit") !== -1) {
                    steamAuthDialog.step = "error"
                    steamAuthDialog.errorText = "RATE LIMITED — WAIT"
                }
            }
        }
    }


    Process {
        id: resProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                root._currentRes = data.trim()
            }
        }
    }

    function updateCurrentRes() {
        var idx = carousel.currentIndex
        if (idx < 0 || idx >= wallpaperModel.count) {
            _currentRes = ""
            return
        }
        var entry = wallpaperModel.get(idx)
        if (entry.source === "wpe" && entry.videoFile !== "") {
            resProc.command = ["bash", "-c",
                "ffprobe -v quiet -show_entries stream=width,height -of csv=p=0 '" +entry.videoFile + "' 2>/dev/null | head -1 | tr ',' 'x'"]
        } else if (entry.source === "wpe") {
            _currentRes = ""
            return
        } else {
            resProc.command = ["bash", "-c",
                "identify -ping -format '%wx%h\\n' '" + entry.path + "' 2>/dev/null | head -1"]
        }
        resProc.running = false
        resProc.running = true
    }

    // Batching state for catalog streaming. Catalog (~441 entries) arrives in
    // ~5ms but Repeater delegate creation per entry is synchronous and slow.
    // Strategy: first N entries go directly to the model (visible at open),
    // the rest are queued and flushed in small batches per frame.
    property var _catalogPending: []
    property bool _carouselInitialized: false
    readonly property int _catalogFirstBatch: 25
    // Per-frame batch size kept low — each delegate creation is ~5ms of QML
    // work; with 16ms per frame budget, large batches cause animations to lag.
    readonly property int _catalogBatchSize: 3

    // Set true when the picker opens before WallpaperState's catalog pre-load
    // has finished. The Connections below kicks the bulk-load as soon as the
    // shared cache is ready.
    property bool _waitingForCatalog: false

    function _bulkLoadFromCache() {
        var cached = WallpaperState.catalogEntries
        var lb = root.localBasenames
        // Build the basename map without touching the carousel
        for (var i = 0; i < cached.length; i++) {
            var entry = cached[i]
            root.allEntries.push(entry)
            var bn = entry.path.substring(entry.path.lastIndexOf("/") + 1)
            lb[bn] = true
        }
        root.localBasenames = lb
        // ListModel.append accepts an array — single rowsInserted signal
        // instead of 441 individual ones, which means Repeater builds the
        // delegate set in one shot (large win vs per-entry append).
        wallpaperModel.append(cached)
        root._carouselInitialized = true
        initTimer.stop()
        carousel.initCards()
        _waitingForCatalog = false
    }

    Connections {
        target: WallpaperState
        function onCatalogReadyChanged() {
            if (root._waitingForCatalog
                && WallpaperState.catalogReady
                && WallpaperState.catalogEntries.length > 0
                && root.isActiveScreen) {
                root._bulkLoadFromCache()
            }
        }
    }

    Process {
        id: catalogProc
        command: ["bash", "-c", root.scriptsDir + "/wallpaper-picker.sh catalog"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                try {
                    var entry = JSON.parse(data)
                    root.allEntries.push(entry)
                    var bn = entry.path.substring(entry.path.lastIndexOf("/") + 1)
                    var lb = root.localBasenames
                    lb[bn] = true
                    root.localBasenames = lb

                    if (wallpaperModel.count < root._catalogFirstBatch) {
                        // First batch: immediate append so picker shows content fast
                        wallpaperModel.append(entry)
                        // First batch complete → init carousel NOW, skipping the
                        // 100ms initTimer debounce. Subsequent batches won't
                        // restart initTimer (guarded by _carouselInitialized).
                        if (wallpaperModel.count >= root._catalogFirstBatch
                            && !root._carouselInitialized) {
                            root._carouselInitialized = true
                            initTimer.stop()
                            carousel.initCards()
                        }
                    } else {
                        // Rest: queue for batched flush
                        root._catalogPending.push(entry)
                        if (!catalogBatchTimer.running) catalogBatchTimer.start()
                    }
                } catch(e) {}
            }
        }
    }

    Timer {
        id: catalogBatchTimer
        interval: 16  // one frame at 60Hz — flush per frame
        repeat: true
        onTriggered: {
            var batch = root._catalogPending.splice(0, root._catalogBatchSize)
            for (var i = 0; i < batch.length; i++) {
                wallpaperModel.append(batch[i])
            }
            // animEnabled=true is now set in Repeater.onItemAdded, which has
            // the delegate ready synchronously after append.
            if (root._catalogPending.length === 0 && !catalogProc.running) {
                stop()
            }
        }
    }

    Connections {
        target: catalogProc
        function onRunningChanged() {
            if (!catalogProc.running)
                root.localBasenames = Object.assign({}, root.localBasenames)
        }
    }

    Process {
        id: bgRefreshProc
        command: ["bash", "-c", root.scriptsDir + "/wallpaper-picker.sh generate > /dev/null"]
        running: false
        // Regeneration only rewrites the file; the picker reads the in-memory
        // copy, so it has to be reloaded or the next open shows the old list.
        // A change requested mid-run gets one more pass instead of being lost:
        // setting running = true on a running process does nothing, and a
        // download finishing then would never reach the file.
        onExited: {
            if (root._catalogDirty) {
                root._catalogDirty = false
                Qt.callLater(function () { bgRefreshProc.running = true })
                return
            }
            WallpaperState.reloadCatalog()
        }
    }

    property bool _catalogDirty: false

    function _requestCatalogRefresh() {
        if (bgRefreshProc.running) { root._catalogDirty = true; return }
        bgRefreshProc.running = true
    }

    Timer {
        id: previewTimer
        interval: 50
        repeat: false
        onTriggered: {
            if (!root.isActiveScreen) return
            var idx = carousel.currentIndex
            if (idx < 0 || idx >= wallpaperModel.count) return
            var entry = wallpaperModel.get(idx)
            root.previewShown = true
            Quickshell.execDetached(["bash", "-c",
                root.scriptsDir + "/wallpaper-picker.sh preview "
                + root.screen.name + " '" + entry.path + "'"])
        }
    }

    Timer {
        id: _panelReadyTimer
        interval: 100
        onTriggered: panelSlider._panelAnim = true
    }

    Timer {
        id: _jumpTimer
        interval: 15
        repeat: true
        
        property int direction:    1
        property int targetIdx:     -1

        onTriggered: {
            if (carousel.currentIndex === targetIdx) {
                stop()
                carousel.fastMode = false
                for (var i = 0; i < repeater.count; i++) {
                    var it = repeater.itemAt(i)
                    if (it) it.animEnabled = true
                }
                carousel.updateCards()
                return
            }
            if (direction > 0) root.nextVisible()
            else root.prevVisible()
        }
    }

    Timer {
        id: _prewarmTimer
        interval: 300
        repeat: false
        property string path: ""
        onTriggered: {
            if (!path) return
            Quickshell.execDetached(["bash", "-c",
                root.scriptsDir + "/wallpaper-picker.sh prepare-composite "
                + root.screen.name + " '" + path + "'"])
        }
    }

    Connections {
        target: carousel
        function onCurrentIndexChanged() {
            var idx = carousel.currentIndex
            if (idx < 0 || idx >= wallpaperModel.count) return
            var entry = wallpaperModel.get(idx)
            // Only for local GIF (not WPE, not static images already fast)
            if (entry.source === "wpe") return
            var p = entry.path.toLowerCase()
            if (!p.endsWith(".gif")) return
            _prewarmTimer.path = entry.path
            _prewarmTimer.restart()
        }
    }

    // Find the wallpaperModel index matching a basename or WPE id
    function findLocalIndex(identifier, isWpe) {
        for (var i = 0; i < wallpaperModel.count; i++) {
            var entry = wallpaperModel.get(i)
            if (isWpe) {
                // For WPE, compare the workshop ID (basename of path)
                var entryId = entry.path.substring(entry.path.lastIndexOf("/") + 1)
                if (entry.source === "wpe" && entryId === identifier) return i
            } else {
                // For regular wallpapres, compare the filename
                var entryBn = entry.path.substring(entry.path.lastIndexOf("/") + 1)
                if (entryBn === identifier) return i
            }
        }
        return -1
    }

    function applyWallpaper() {
        var idx = carousel.currentIndex
        if (idx < 0 || idx >= wallpaperModel.count) return
        var card = repeater.itemAt(idx)

        // If search preview is active, download and add to carousel
        if (carousel.searchFocused && carousel.selectedSearchUrl !== "") {
            var sr = filterBar.resultsModel.get(carousel.selectedSearchIdx)
            var dlTitle = sr ? sr.fname : ""
            var dlSource = sr ? sr.source : ""

            // Guard: check if alreay downloaded and navigate to it instead
            var identifier
            var isWpe = (dlSource === "wpe")
            if (isWpe) {
                identifier = carousel.selectedSearchUrl // WPE id
            } else {
                identifier = carousel.selectedSearchUrl.substring(
                    carousel.selectedSearchUrl.lastIndexOf("/") + 1
                )
            }

            if (root.localBasenames[identifier] === true)  {
                var localIdx = root.findLocalIndex(identifier, isWpe)
                if (localIdx >= 0) {
                    // Close search panel, navigate to the existing card
                    filterBar.closeSearch()
                    carousel.searchFocused = false
                    carousel.selectedSearchIdx = -1
                    carousel.selectedSearchUrl = ""
                    carousel.currentIndex = localIdx
                    carousel.updateCards()
                    // Trigger glitch animation on the matched card for visual feedback
                    var matchedCard = repeater.itemAt(localIdx)
                    if (matchedCard && matchedCard.reveal) matchedCard.reveal()
                    return
                }
            }

            // Phase 2: if WPE is trial-downloaded, promote to permanent catalog entry.
            // Mirrors the awww SAVED: flow — search stays open, focus retained,
            // completion glitch confirms the add. No re-download, no wallpaper apply.
            if (isWpe && root._trialDownloads[identifier] === true) {
                var wpeDir = root.wpeBaseDir + "/" + identifier
                root._skipInit = true
                var promotedEntry = {
                    path:       wpeDir,
                    thumb:      wpeDir,
                    title:      dlTitle || identifier,
                    source:     "wpe",
                    type:       "scene",
                    color:      "#888888",
                    videoFile:  ""
                }
                wallpaperModel.append(promotedEntry)
                WallpaperState.addCatalogEntry(promotedEntry)
                root._skipInit = false
                for (var ai = 0; ai < repeater.count; ai++) {
                    var ait = repeater.itemAt(ai)
                    if (ait) ait.animEnabled = false
                }
                carousel.updateCards()
                for (var ai2 = 0; ai2 < repeater.count; ai2++) {
                    var ait2 = repeater.itemAt(ai2)
                    if (ait2) ait2.animEnabled = true
                }
                var lb = root.localBasenames
                lb[identifier] = true
                root.localBasenames = lb
                var td = Object.assign({}, root._trialDownloads)
                delete td[identifier]
                root._trialDownloads = td
                root.downloadCount++
                completionGlitch.start()
                // Regen catalog so the new WPE persists across restarts
                // Unmarked and rebuilt by one command, so the rebuild cannot
                // run first and skip the item that was just added. Kept off
                // bgRefreshProc, whose command is shared with three other
                // callers that must keep the plain rebuild.
                Quickshell.execDetached(["bash", "-c",
                    "rm -f '" + wpeDir + "/.qs-trial'; "
                    + root.scriptsDir + "/wallpaper-picker.sh generate > /dev/null"])
                return
            }

            downloadAndAdd(carousel.selectedSearchUrl, "", dlTitle, dlSource)
            return
        }

        var entry = wallpaperModel.get(idx)

        // If WPE preview is already active, just adopt the running process
        if (root.wpePreviewActive && entry.source === "wpe") {
            Quickshell.execDetached(["bash", "-c",
                root.themerDir + "/wallpaper-themer.sh adopt-wpe "
                + root.screen.name + " '" + entry.path + "'"])
            root.originalWallpaper = entry.path
            root.previewShown = false
            root.wpePreviewActive = false
            return
        }
        Quickshell.execDetached(["bash", "-c",
            root.themerDir + "/wallpaper-themer.sh set "
            + root.screen.name + " '" + entry.path + "'"])
        root.originalWallpaper = entry.path
        root.previewShown = false
    }

    function restoreWallpaper() {
        if (root.wpePreviewActive) {
            Quickshell.execDetached(["bash", "-c",
                root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe "
                + root.screen.name])
        }
        if (root.previewShown) {
            _applyOriginalState()
        }
        root.previewShown = false
        root.wpePreviewActive = false
    }

    function _isWpePath(path) {
        return path && path.indexOf("/steamcmd-isolated/") !== -1
    }

    function _applyOriginalState() {
        var sn = root.screen.name
        var path = ""
        // Prefer the live cycle snapshot (playingEntries) so we restore what
        // the cycle actually advanced to, not entries[0] from the editable
        // playlist. In indep mode the shared currentIndex is never advanced —
        // each screen tracks its own index in _screenIndexes[sn] — so we
        // resolve the screen-specific index for this monitor.
        if (PlaylistState.isPlaying) {
            var pl = PlaylistState.playingEntries.length > 0
                ? PlaylistState.playingEntries
                : PlaylistState.entries
            if (pl.length > 0) {
                var indep = (PlaylistState.playingScreenMode === "both"
                    && !PlaylistState.playingSync
                    && Quickshell.screens.length > 1)
                var idx = indep
                    ? (PlaylistState._screenIndexes[sn] !== undefined
                        ? PlaylistState._screenIndexes[sn] : -1)
                    : PlaylistState.currentIndex
                if (idx >= 0 && idx < pl.length) path = pl[idx].path
            }
        }
        if (!path && root.originalWallpaper) path = root.originalWallpaper
        if (!path) return

        if (_isWpePath(path)) {
            WallpaperState.setScreenWallpaper(sn, "")
            WallpaperState.setScreenKind(sn, "wpe")
            Quickshell.execDetached(["bash", "-c",
                // A restore is not a preview: going through the themer puts the
                // pid in pid_<screen>, which is where everything else looks.
                root.themerDir + "/wallpaper-themer.sh restore-screen "
                + sn + " '" + path + "'"])
        } else {
            WallpaperState.setScreenWallpaper(sn, path)
            WallpaperState.setScreenKind(sn, "static")
        }
    }

    Process {
        id: downloadProc
        command: ["bash", "-c", "true"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                if (data.startsWith("ERROR:")) {
                    root.downloading = false
                    root.downloadProgress = 0
                    if (data === "ERROR:STEAM_AUTH") {
                        root._pendingDownloadUrl = root.downloadingUrl
                        root._pendingDownloadTitle = root.downloadingTitle
                        root.downloadingUrl = ""
                        root.previewError = "STEAM LOGIN REQUIRED"
                        steamAuthDialog.step = "password"
                        steamAuthDialog.open = true
                    } else {
                        root.downloadingUrl = ""
                        if (data === "ERROR:NO_PROJECT")
                            root.previewError = "DOWNLOAD INCOMPLETE - NO PROJECT.JSON"
                        else if (data.startsWith("ERROR:STEAM_FAIL:"))
                            root.previewError = data.substring(17).toUpperCase()
                        else
                            root.previewError = "DOWNLOAD FAILED"
                    }
                    return
                }

                if (data.startsWith("PROGRESS:")) {
                    root.downloadProgress = parseInt(data.substring(9)) / 100
                } else if (data.startsWith("SAVED_WPE:")) {
                    var wpeParts = data.substring(10).split("|")
                    var wpePath = wpeParts[0]
                    var wpeType = wpeParts.length >= 2 ? wpeParts[1] : "scene"
                    var wpeVideoFile = wpeParts.length >= 3 ? wpeParts[2] : ""
                    var wpeThumb = wpeParts.length >= 4 ? wpeParts[3] : wpePath + "/preview.jpg"
                    // Read title from project.json
                    root._skipInit = true
                    var wpeId = wpePath.substring(wpePath.lastIndexOf("/") + 1)
                    if (root._trialDownloads[wpeId] === true) {
                        var tdDone = Object.assign({}, root._trialDownloads)
                        delete tdDone[wpeId]
                        root._trialDownloads = tdDone
                    }
                    var wpeEntry = {
                        path: wpePath,
                        thumb: wpePath,
                        title: root.downloadingTitle || wpeId,
                        source: "wpe",
                        type: wpeType,
                        color: "#888888",
                        videoFile: wpeVideoFile
                    }
                    wallpaperModel.append(wpeEntry)
                    WallpaperState.addCatalogEntry(wpeEntry)
                    root._skipInit = false
                    for (var i = 0; i < repeater.count; i++) {
                        var it = repeater.itemAt(i)
                        if (it) it.animEnabled = false
                    }
                    carousel.updateCards()
                    for (var i = 0; i < repeater.count; i++) {
                        var it = repeater.itemAt(i)
                        if (it) it.animEnabled = true
                    }
                    root.downloading = false
                    root.downloadProgress = 0
                    root.downloadingUrl = ""
                    root.downloadCount++
                    completionGlitch.start()
                    // Regenerate catalog in background so new WPE persists
                    root._requestCatalogRefresh()
                } else if (data.startsWith("SAVED:")) {
                    var savedPath = data.substring(6)
                    // Add to catalog and carousel
                    var fname = savedPath.substring(savedPath.lastIndexOf("/") + 1)
                    var title = root.downloadingTitle !== ""
                                ? root.downloadingTitle
                                : fname.substring(0, fname.lastIndexOf("."))
                    root._skipInit = true
                    var savedEntry = {
                        path: savedPath,
                        thumb: savedPath,
                        title: title,
                        source: "awww",
                        type: "image",
                        color: "#888888",
                        videoFile: ""
                    }
                    wallpaperModel.append(savedEntry)
                    // Into the in-memory catalog too, or the next open drops
                    // it; and a regeneration, which static downloads never
                    // asked for, so the file catches up as well.
                    WallpaperState.addCatalogEntry(savedEntry)
                    root._requestCatalogRefresh()
                    root._skipInit = false
                    for (var i = 0; i < repeater.count; i++) {
                        var it = repeater.itemAt(i)
                        if (it) it.animEnabled = false
                    }
                    carousel.updateCards()
                    for (var i = 0; i < repeater.count; i++) {
                        var it = repeater.itemAt(i)
                        if (it) it.animEnabled = true
                    }
                    var bn = savedPath.substring(savedPath.lastIndexOf("/") + 1)
                    var lb = root.localBasenames
                    lb[bn] = true
                    root.localBasenames = lb
                    root.downloadCount++
                    if (root.downloadingTitle !== "") {
                        var bn = savedPath.substring(savedPath.lastIndexOf("/") + 1)
                        var metaKey = bn.substring(0, bn.lastIndexOf("."))
                        metadataProc.command = ["bash", "-c",
                            "jq --arg k '" + metaKey + "' --arg v '" + root.downloadingTitle.replace(/'/g, "'\\''") + "' '. + {($k): $v}' " +
                            "\"$HOME/.cache/wallpaper-picker/metadata.json\" > /tmp/meta_tmp.json && " +
                            "mv /tmp/meta_tmp.json \"$HOME/.cache/wallpaper-picker/metadata.json\""]
                        metadataProc.running = true
                    }
                    root.downloading = false
                    completionGlitch.start()
                    root.downloadProgress = 0
                    root.downloadingUrl = ""
                }
            }
        }
    }

    function downloadAndAdd(url, thumbPath, title, source) {
        root.downloadingTitle   = title || ""
        root.downloadProgress   = 0
        root.downloadingUrl     = url
        root.downloading        = true

        if (source === "wpe") {
            downloadProc.command = ["bash", "-c",
                "REAL_HOME=\"$HOME\"; " +
                "printf 'PROGRESS:10\\n'; " +
                "HOME=$REAL_HOME/.config/steamcmd-isolated steamcmd +login \"$(cat \"$REAL_HOME/.config/steamcmd-isolated/steam-user\")\" " +
                "+workshop_download_item 431960 " + url + " +quit > /tmp/steamcmd_out.txt 2>&1; " +
                "if grep -q 'Invalid Password\\|Cached credentials not found\\|Steam Guard\\|Two-factor' /tmp/steamcmd_out.txt; then " +
                "  printf 'ERROR:STEAM_AUTH\\n'; exit 1; fi; " +
                "if ! grep -q 'Success. Downloaded' /tmp/steamcmd_out.txt; then " +
                "  R=$(sed 's/\\x1b\\[[0-9;]*m//g' /tmp/steamcmd_out.txt " +
                "     | grep -oE 'ERROR![^.]{0,80}' | head -1); " +
                "  printf 'ERROR:STEAM_FAIL:%s\\n' \"${R:-unknown reason}\"; exit 1; fi; " +
                "printf 'PROGRESS:100\\n'; " +
                "WPE_DIR=\"$REAL_HOME/.config/steamcmd-isolated/.steam/SteamApps/workshop/content/431960/" + url + "\"; " +
                "if [ -d \"$WPE_DIR\" ] && [ -f \"$WPE_DIR/project.json\" ]; then " +
                "  TYPE=$(jq -r '.type // \"scene\"' \"$WPE_DIR/project.json\" 2>/dev/null | tr '[:upper:]' '[:lower:]'); " +
                "  VFILE=''; " +
                "  if [ \"$TYPE\" = \"video\" ]; then " +
                "    VFILE=$(jq -r '.file // \"\"' \"$WPE_DIR/project.json\" 2>/dev/null); " +
                "    [ -n \"$VFILE\" ] && VFILE=\"$WPE_DIR/$VFILE\"; " +
                "  fi; " +
                "  THUMB=\"$REAL_HOME/.cache/wallpaper-picker/thumbs/" + url + ".jpg\"; " +
                "  PREV=$(find \"$WPE_DIR\" -name 'preview.*' -type f 2>/dev/null | head -1); " +
                "  [ -n \"$PREV\" ] && { magick \"${PREV}[0]\" -resize x420 -quality 70 \"$THUMB\" 2>/dev/null || " +
                "    ffmpeg -y -i \"$PREV\" -vframes 1 -q:v 2 -vf 'scale=-1:420' \"$THUMB\" 2>/dev/null; }; " +
                "  rm -f \"$WPE_DIR/.qs-trial\"; " +
                "  printf 'SAVED_WPE:%s|%s|%s|%s\\n' \"$WPE_DIR\" \"$TYPE\" \"$VFILE\" \"$THUMB\"; " +
                "else printf 'ERROR:NO_PROJECT\\n'; fi"]
            downloadProc.running = true
            return
        }
        downloadProc.command    = ["bash", "-c",
            "URL='" + url + "'; " +
            "DEST=\"$HOME/Pictures/wallpapers/$(basename \"$URL\")\"; " +
            "SIZE=$(curl -sI -L --max-time 10 \"$URL\" | grep -i content-length | tail -1 | awk '{print $2}' | tr -d '\\r'); " +
            "curl -sL --max-time 30 -o \"$DEST\" \"$URL\" & PID=$!; " +
            "while kill -0 $PID 2>/dev/null; do "+
            "  if [ -f \"$DEST\" ] && [ -n \"$SIZE\" ] && [ \"$SIZE\" -gt 0 ]; then " +
            "    CUR=$(stat -c%s \"$DEST\" 2>/dev/null || echo 0); " +
            "    echo \"PROGRESS:$((CUR * 100 / SIZE))\"; " +
            "  fi; " +
            "  sleep 0.2; " +
            "done; " +
            "wait $PID && echo \"SAVED:$DEST\""]
        downloadProc.running = true
    }

    // Phase 2: trial download process (steamcmd, doesn't add to catalog)
    Process {
        id: trialWpeDlProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                if (data.startsWith("ERROR:")) {
                    root._trialDownloading = false
                    root._trialDownloadProgress = 0
                    if (data === "ERROR:STEAM_AUTH") {
                        root._pendingTrialWpeId = root._currentTrialId
                        root._currentTrialId = ""
                        root.previewError = "STEAM LOGIN REQUIRED"
                        steamAuthDialog.step = "password"
                        steamAuthDialog.open = true
                    } else {
                        root._currentTrialId = ""
                        if (data === "ERROR:NO_PROJECT")
                            root.previewError = "DOWNLOAD INCOMPLETE - NO PROJECT.JSON"
                        else if (data.startsWith("ERROR:STEAM_FAIL:"))
                            root.previewError = data.substring(17).toUpperCase()
                        else
                            root.previewError = "STEAM DOWNLOAD FAILED"
                    }
                    return
                }
                if (data.startsWith("PROGRESS:")) {
                    root._trialDownloadProgress = parseInt(data.substring(9)) / 100
                } else if (data.startsWith("SAVED_WPE:")) {
                    var wpeId = root._currentTrialId
                    var td = Object.assign({}, root._trialDownloads)
                    td[wpeId] = true
                    root._trialDownloads = td
                    root._trialDownloading = false
                    root._trialDownloadProgress = 0
                    root._currentTrialId = ""
                    // If user is still on this result, activate the real preview
                    if (carousel.searchFocused
                        && carousel.selectedSearchIdx >= 0
                        && filterBar.resultsModel
                        && carousel.selectedSearchIdx < filterBar.resultsModel.count) {
                        var sr = filterBar.resultsModel.get(carousel.selectedSearchIdx)
                        if (sr && sr.fullUrl === wpeId) _activateWpePreview(wpeId)
                    }
                }
            }
        }
    }

    // The retry after a Steam login carries only the id, and a download with
    // no known total reports no progress at all.
    function _sizeForResult(fullUrl) {
        var m = filterBar.resultsModel
        if (!m) return 0
        for (var i = 0; i < m.count; i++) {
            var r = m.get(i)
            if (r && r.fullUrl === fullUrl) return r.fileSize || 0
        }
        return 0
    }

    function _startTrialDownload(wpeId, sizeBytes) {
        // Cancel any in-progress trial first
        trialWpeDlProc.running = false
        root._currentTrialId = wpeId
        root.previewError = ""
        root._trialDownloading = true
        root._trialDownloadProgress = 0
        trialWpeDlProc.command = ["bash", "-c",
            "REAL_HOME=\"$HOME\"; " +
            "printf 'PROGRESS:2\\n'; " +
            "TOTAL=" + (sizeBytes > 0 ? sizeBytes : 0) + "; " +
            "STAGE=\"$REAL_HOME/.config/steamcmd-isolated/.steam/SteamApps/workshop/" +
            "downloads/431960/" + wpeId + "\"; " +
            "HOME=$REAL_HOME/.config/steamcmd-isolated steamcmd +login \"$(cat \"$REAL_HOME/.config/steamcmd-isolated/steam-user\")\" " +
            "+workshop_download_item 431960 " + wpeId + " +quit > /tmp/steamcmd_out.txt 2>&1 & " +
            "SC=$!; " +
            // steamcmd reports no percentage of its own, so the staging
            // directory is the only honest source. Held below 100 so the bar
            // does not claim completion before the item is in place.
            "while kill -0 $SC 2>/dev/null; do " +
            "  if [ \"$TOTAL\" -gt 0 ]; then " +
            "    CUR=$(du -sb \"$STAGE\" 2>/dev/null | cut -f1); " +
            "    if [ -n \"$CUR\" ]; then " +
            "      P=$((CUR * 96 / TOTAL)); [ \"$P\" -gt 96 ] && P=96; " +
            "      printf 'PROGRESS:%s\\n' \"$P\"; " +
            "    fi; " +
            "  fi; " +
            "  sleep 0.5; " +
            "done; " +
            "wait $SC; " +
            "if grep -q 'Invalid Password\\|Cached credentials not found\\|Steam Guard\\|Two-factor' /tmp/steamcmd_out.txt; then " +
            "  printf 'ERROR:STEAM_AUTH\\n'; exit 1; fi; " +
            "if ! grep -q 'Success. Downloaded' /tmp/steamcmd_out.txt; then " +
            // Carries steamcmd's own line up to the banner. Pointing at a log
            // file is no better than the silence it replaced.
            "  R=$(sed 's/\\x1b\\[[0-9;]*m//g' /tmp/steamcmd_out.txt " +
            "     | grep -oE 'ERROR![^.]{0,80}' | head -1); " +
            "  printf 'ERROR:STEAM_FAIL:%s\\n' \"${R:-unknown reason}\"; exit 1; fi; " +
            "printf 'PROGRESS:100\\n'; " +
            "WPE_DIR=\"$REAL_HOME/.config/steamcmd-isolated/.steam/SteamApps/workshop/content/431960/" + wpeId + "\"; " +
            "if [ -d \"$WPE_DIR\" ] && [ -f \"$WPE_DIR/project.json\" ]; then " +
            // Marks it as preview-only, so a catalogue rebuild skips it.
            "  touch \"$WPE_DIR/.qs-trial\"; " +
            "  printf 'SAVED_WPE:%s\\n' \"$WPE_DIR\"; " +
            "else printf 'ERROR:NO_PROJECT\\n'; fi"]
        trialWpeDlProc.running = true
    }

    // An interrupted fetch leaves a partial payload in steamcmd's staging
    // directory plus the empty content directory it had made for the move.
    // steamcmd cleans up neither, and nothing ever reads them again.
    //
    // Its .acf bookkeeping is deliberately left alone: that file is shared
    // state for every wallpaper on disk, and a later download of the same
    // item completes normally with the stale entry still in it -- verified.
    function _discardTrialLeftovers(wpeId) {
        // Never touch an item the catalogue owns.
        if (!wpeId) return
        // A rebuild that ran while the preview was up may have catalogued it,
        // which is what puts the "in library" tick on a search result.
        if (root.localBasenames[wpeId] === true) {
            var lb = Object.assign({}, root.localBasenames)
            delete lb[wpeId]
            root.localBasenames = lb
        }
        // steamcmd may outlive the shell that started it, so it is killed
        // here before the directories go, or it would write them back. The
        // bracket keeps the pattern from matching this very command line,
        // which would otherwise kill the cleanup before it deletes anything.
        var pat = "workshop_download_item 431960 ["
                + wpeId.charAt(0) + "]" + wpeId.substring(1)
        var dir = root.wpeBaseDir + "/" + wpeId
        Quickshell.execDetached(["bash", "-c",
            // A complete item without the marker was promoted to the library
            // and has to survive; an incomplete one has no project.json yet
            // and is always safe to drop.
            "if [ -f '" + dir + "/project.json' ] "
            + "&& [ ! -f '" + dir + "/.qs-trial' ]; then exit 0; fi; "
            + "pkill -f '" + pat + "' 2>/dev/null; sleep 0.6; "
            + "rm -rf '" + dir + "' '" + root.wpeStagingDir + "/" + wpeId + "'"])
    }

    function _activateWpePreview(wpeId) {
        var sn = root.screen.name
        var wpeDir = root.wpeBaseDir + "/" + wpeId
        // Selecting the result posted "not downloaded yet"; leaving that up
        // once the preview actually starts reports a failure that is over.
        root.previewError = ""
        root._previewKeyboard = true
        root.previewShown = true
        root.wpePreviewActive = true
        root._searchPreviewIdx = carousel.selectedSearchIdx
        // Overlay (search preview card) shows real WPE
        root._wpeOverlayPath = wpeDir
        // Desktop preview: plugin transparent + spawn linux-wallpaperengine
        WallpaperState.setScreenWallpaper(sn, "")
        WallpaperState.setScreenKind(sn, "wpe")
        // Through a Process rather than execDetached: the script now reports
        // why a launch failed, and discarding that was what made this path
        // impossible to diagnose.
        wpePreviewProc.running = false
        wpePreviewProc.command = ["bash", "-c",
            root.scriptsDir + "/wallpaper-picker.sh preview-wpe "
            + sn + " '" + wpeDir + "'"]
        wpePreviewProc.running = true
    }

    Process {
        id: wpePreviewProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                if (!data.startsWith("ERROR:")) return
                root.wpePreviewActive = false
                if (data === "ERROR:NO_DIR")
                    root.previewError = "WALLPAPER FILES NOT FOUND ON DISK"
                else if (data === "ERROR:NO_PROJECT")
                    root.previewError = "DOWNLOAD INCOMPLETE - NO PROJECT.JSON"
                else if (data === "ERROR:NO_ENGINE")
                    root.previewError = "LINUX-WALLPAPERENGINE NOT INSTALLED"
                else if (data.startsWith("ERROR:WPE_EXIT:"))
                    root.previewError = "ENGINE QUIT: " + data.substring(15).toUpperCase()
                else
                    root.previewError = data.substring(6).toUpperCase()
            }
        }
    }

    Process {
        id: deleteProc
        command: ["true"]
        running: false
    }

    Process {
        id: metadataProc
        command: ["true"]
        running: false
    }

    function deleteCurrentWallpaper() {
        var idx = carousel.currentIndex
        if (idx < 0 || idx >= wallpaperModel.count) return
        var entry = wallpaperModel.get(idx)
        var path = entry.path

        // Remove file
        deleteProc.command = ["rm", "-rf", path]
        deleteProc.running = true

        // Remove from model
        root._skipInit = true
        wallpaperModel.remove(idx)
        root._skipInit = false
        // And from the in-memory catalog: left there, the next open rebuilt
        // the carousel with it, pointing at a file that no longer exists.
        WallpaperState.removeCatalogEntry(path)
        
        // Remove from localBasenames
        var bn = path.substring(path.lastIndexOf("/") + 1)
        var lb = root.localBasenames
        delete lb[bn]
        root.localBasenames = lb

        // Snap index
        if (carousel.currentIndex >= wallpaperModel.count)
            carousel.currentIndex = wallpaperModel.count - 1
        carousel.updateCards()

        // Regenerate catalog to persist deletion
        root._requestCatalogRefresh()

        root.deleteDialogOpen = false
    }

    function currentVisiblePosition() {
        var pos = 0
        for (var i = 0; i <= carousel.currentIndex && i < wallpaperModel.count; i++) {
            if (WallpaperState.matchesFilter(wallpaperModel.get(i))) pos++
        }
        return pos
    }

    function jumpToFraction(n) {
        // n in [0..9] -> fractionary position in the visible list
        var vis = []
        var count = wallpaperModel.count
        for (var i = 0; i < count; i++) {
            var entry = wallpaperModel.get(i)
            if (!WallpaperState.matchesFilter(entry)) continue
            if (filterBar.favoritesOnly && root.favorites[entry.path] !== true) continue
            if ((root.hidden[entry.path] === true) !== filterBar.hiddenShown) continue
            if (root.localFilterKeywords !== "") {
                var kws = root.localFilterKeywords.toLowerCase().split(" ")
                var t = entry.title.toLowerCase()
                var ok = true
                for (var k = 0; k < kws.length; k++) {
                    if (kws[k] !== "" && t.indexOf(kws[k]) === -1) { ok = false; break }
                }
                if (!ok) continue
            }
            vis.push(i)
        }
        if (vis.length === 0) return

        var targetVisIdx = Math.max(0, Math.min(vis.length - 1, Math.floor((n / 9) * (vis.length - 1))))
        var targetIdx = vis[targetVisIdx]
        if (targetIdx === carousel.currentIndex) return

        var curVisIdx = vis.indexOf(carousel.currentIndex)
        if (curVisIdx === -1) {
            carousel.currentIndex = targetIdx
            carousel.updateCards()
            return
        }

        var rightSteps = (targetVisIdx - curVisIdx + vis.length) % vis.length
        var leftSteps = (curVisIdx - targetVisIdx + vis.length) % vis.length

        // Active fastMode smooth scroll
        if (!carousel.fastMode) {
            carousel.fastMode = true
            for (var i = 0; i < repeater.count; i++) {
                var it = repeater.itemAt(i)
                if (it) it.animEnabled = false
            }
        }

        _jumpTimer.targetIdx = targetIdx
        _jumpTimer.direction = rightSteps <= leftSteps ? 1 : -1
        _jumpTimer.start()
    }

    function nextVisible() {
        carousel._userHasScrolled = true
        var count = wallpaperModel.count
        if (count === 0) return
        var idx = carousel.currentIndex
        for (var i = 0; i < count; i++) {
            idx = (idx + 1) % count
            var entry = wallpaperModel.get(idx)
            if (WallpaperState.matchesFilter(entry)
                && (!filterBar.favoritesOnly || root.favorites[entry.path] === true)
                && (root.hidden[entry.path] === true) === filterBar.hiddenShown
                && (root.localFilterKeywords === "" || (function() {
                    var kws = root.localFilterKeywords.toLowerCase().split(" ")
                    var t = entry.title.toLowerCase()
                    for (var k = 0; k < kws.length; k++) {
                        if (kws[k] !== "" && t.indexOf(kws[k]) === -1) return false
                    }
                    return true
                })())) {
                carousel.currentIndex = idx
                carousel.updateCards()
                return
            }
        }
    }

    function prevVisible() {
        carousel._userHasScrolled = true
        var count = wallpaperModel.count
        if (count === 0) return
        var idx = carousel.currentIndex
        for (var i = 0; i < count; i++) {
            idx = (idx - 1 + count) % count
            var entry = wallpaperModel.get(idx)
            if (WallpaperState.matchesFilter(entry)
                && (!filterBar.favoritesOnly || root.favorites[entry.path] === true)
                && (root.hidden[entry.path] === true) === filterBar.hiddenShown
                && (root.localFilterKeywords === "" || (function() {
                    var kws = root.localFilterKeywords.toLowerCase().split(" ")
                    var t = entry.title.toLowerCase()
                    for (var k = 0; k < kws.length; k++) {
                        if (kws[k] !== "" && t.indexOf(kws[k]) === -1) return false
                    }
                    return true
                })())) {
                carousel.currentIndex = idx
                carousel.updateCards()
                return
            }
        }
    }

    // Delayed GIF preview state (carousel-style: animate after settling ~1.5s)
    property string _pendingGifLocalPath: ""
    property string _pendingGifRemoteUrl: ""
    // WPE scene preview in overlay (Phase 1: only for already-downloaded WPEs)
    property string _pendingWpeScenePath: ""
    property string _wpeOverlayPath: ""

    Timer {
        id: gifPreviewDelay
        interval: 1500
        repeat: false
        onTriggered: {
            if (root._pendingGifLocalPath !== "") {
                searchPreviewGif.source = "file://" + root._pendingGifLocalPath
            } else if (root._pendingGifRemoteUrl !== "") {
                gifDlProc.running = false
                gifDlProc.command = ["bash", "-c",
                    "F=/tmp/qs-search-gif-$$-$RANDOM.gif; " +
                    "curl -sL -A 'Mozilla/5.0' --max-time 15 -o \"$F\" '" + root._pendingGifRemoteUrl + "' " +
                    "&& [ -s \"$F\" ] && echo \"OK:$F\""]
                gifDlProc.running = true
            }
            // If a WPE scene is downloaded locally, activate the real WPE preview
            // in the overlay alongside the gif. The gif acts as fallback while
            // WpePreviewItem spins up.
            if (root._pendingWpeScenePath !== "") {
                root._wpeOverlayPath = root._pendingWpeScenePath
            }
        }
    }

    property string _lastGifDlPath: ""

    Process {
        id: gifDlProc
        command: ["true"]
        running: false
        stdout: SplitParser {
            onRead: line => {
                line = line.trim()
                if (line.startsWith("OK:")) {
                    var p = line.substring(3)
                    // Rotate: delete the previous gif (only after the new one is ready)
                    if (root._lastGifDlPath !== "" && root._lastGifDlPath !== p
                        && root._lastGifDlPath.startsWith("/tmp/")) {
                        Quickshell.execDetached(["rm", "-f", root._lastGifDlPath])
                    }
                    root._lastGifDlPath = p
                    searchPreviewGif.source = "file://" + p
                }
            }
        }
    }

    function updateSearchPreview(thumbPath, fullUrl) {
        root.previewError = ""
        var isGif = fullUrl.toLowerCase().endsWith(".gif")
        var isWpe = /^\d+$/.test(fullUrl)

        // Cancel any pending GIF/WPE load — rapid scrolling shouldn't queue downloads
        gifPreviewDelay.stop()
        gifDlProc.running = false
        root._pendingGifLocalPath = ""
        root._pendingGifRemoteUrl = ""
        root._pendingWpeScenePath = ""
        root._wpeOverlayPath = ""

        // Static thumb shown immediately
        searchPreviewThumb.source = thumbPath ? "file://" + thumbPath : ""
        searchPreviewGif.source = ""

        if (isWpe) {
            // WPE has an animated .gif thumbnail cached locally
            searchPreviewImage.source = ""
            var gifPath = thumbPath.replace(".jpg", ".gif")
            if (gifPath) {
                root._pendingGifLocalPath = gifPath
            }
            // If WPE is already on disk (catalog or trial), schedule real WPE scene preview
            if (root.localBasenames[fullUrl] === true
                || root._trialDownloads[fullUrl] === true) {
                root._pendingWpeScenePath = root.wpeBaseDir + "/" + fullUrl
            } else {
                // Selecting alone never downloads: only the arrow key starts
                // the steamcmd trial. Saying so beats a card that just sits
                // there showing the thumbnail.
                root.previewError = "NOT DOWNLOADED YET - PRESS DOWN TO FETCH"
            }
            gifPreviewDelay.restart()
        } else if (isGif) {
            // Remote GIF — download to /tmp, then AnimatedImage plays from file://
            searchPreviewImage.source = ""
            root._pendingGifRemoteUrl = fullUrl
            gifPreviewDelay.restart()
        } else {
            searchPreviewImage.source = fullUrl ? fullUrl : ""
        }
    }

    onIsActiveScreenChanged: {
        if (isActiveScreen) {
            originalWpReader.path = "/home/kalashnikxv/.cache/wallpaper-themer/current_" + screen.name
            originalWpReader.reload()
            allEntries = []
            wallpaperModel.clear()
            // Reset catalog batching state
            root._catalogPending = []
            root._carouselInitialized = false
            catalogBatchTimer.stop()
            carousel.currentIndex = 0
            carousel._userHasScrolled = false

            // Fast path: WallpaperState pre-loaded the catalog at QS startup.
            // Bulk-append every entry in one shot so the Repeater builds the
            // full delegate set before initCards() runs — currentIndex maps
            // straight onto originalWallpaper, prev/next are the real
            // adjacent entries, no later "reload" pop-in.
            if (WallpaperState.catalogReady
                && WallpaperState.catalogEntries.length > 0) {
                _bulkLoadFromCache()
            } else {
                // Catalog not yet pre-loaded (rare: user opens picker
                // within the first ~50ms of QS startup). Wait for it
                // instead of falling back to streaming — streaming
                // brings back the "wallpapers appearing on scroll" bug
                // because the carousel positions itself before the
                // full model is known.
                _waitingForCatalog = true
            }
            favLoadProc.running = true
            filterBar.favoritesOnly = false
            filterBar.hiddenShown = false
            // Refresh cache in background for next open
            root._requestCatalogRefresh()
            WallpaperState.resetFilters()
            root.previewShown = false
            panelSlider._panelAnim = false
            PlaylistState.panelOpen = false
            _panelReadyTimer.restart()
        } else {
            // Stop all video/audio on close
            carousel.audioEnabled = false
            // Stop catalog batching if still running
            catalogBatchTimer.stop()
            root._catalogPending = []
            for (var i = 0; i < repeater.count; i++) {
                var item = repeater.itemAt(i)
                if (item) item.videoPlaying = false
            }
            // Phase 2: clean up trial WPE downloads that were not promoted to catalog
            var trialIds = Object.keys(root._trialDownloads)
            for (var t = 0; t < trialIds.length; t++)
                root._discardTrialLeftovers(trialIds[t])
            root._trialDownloads = ({})
            // Cancel any in-flight trial download. Its id is not in
            // _trialDownloads yet, so the loop above cannot have cleaned it.
            root._discardTrialLeftovers(root._currentTrialId)
            trialWpeDlProc.running = false
            root._trialDownloading = false
            root._trialDownloadProgress = 0
            root._currentTrialId = ""
            root._pendingTrialWpeId = ""
        }
    }

    FileView {
        id: originalWpReader
        path: ""
        onLoaded: {
            root.originalWallpaper = text().trim()
            // Race: at first picker open after QS restart, this FileView
            // load lands AFTER _bulkLoadFromCache → initCards() already ran
            // with originalWallpaper still empty, so currentIndex defaulted
            // to 0 (wrong card). Re-center now that we know the real path.
            if (root.isActiveScreen
                && root._carouselInitialized
                && !carousel._userHasScrolled
                && root.originalWallpaper !== "") {
                for (var j = 0; j < wallpaperModel.count; j++) {
                    var e = wallpaperModel.get(j)
                    if (e && e.path === root.originalWallpaper) {
                        if (carousel.currentIndex !== j) {
                            carousel.currentIndex = j
                            carousel.updateCards()
                        }
                        break
                    }
                }
            }
        }
    }

    PanelWindow {
        id: win

        screen: root.screen
        WlrLayershell.namespace: "wallpaper-picker"
        WlrLayershell.layer: WlrLayer.Overlay
        // Full screen, over the bar's reserved strip too: the Card hand
        // backdrop has to reach the top edge
        exclusiveZone: -1
        WlrLayershell.keyboardFocus: root.isActiveScreen
            ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        color: "transparent"
        visible: root.isActiveScreen || root.fade > 0

        MouseArea {
            id: hoverTracker
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            // Reaching for the mouse means wanting the interface back, so
            // hover governs again from here on.
            onPositionChanged: root._previewKeyboard = false
        }

        Item {
            id: mainLayout
            anchors.fill: parent
            focus: true
            opacity: root.fade * (root.previewShown
                    && (root._previewKeyboard || !_hoveringElement) ? 0.2 : 1.0)

            // Off while the open/close fade drives the opacity, or it would lag it
            Behavior on opacity { enabled: root.fade === 1; NumberAnimation { duration: 300 } }

            // The pointer for the parallax and the hand tilt. hoverTracker
            // (a MouseArea underneath) stops hearing it as soon as the pointer
            // is over a card or a bar; a HoverHandler on the parent of them
            // all keeps getting it.
            HoverHandler { id: pointer }

            property real _mx: hoverTracker.mouseX
            property real _my: hoverTracker.mouseY
            property bool _hoveringElement: {
                if (!hoverTracker.containsMouse) return false
                var mx = _mx
                var my = _my
                var items = [
                    filterBar,
                    carousel,
                    infoBar,
                    searchResultsPanel,
                    searchPreviewCard,
                    deleteDialog,
                    playlistPanel,
                    wpeSettings,
                ]
                for (var i = 0; i < items.length; i++) {
                    var item = items[i]
                    if (!item.visible) continue
                    var p = mapToItem(item, mx, my)
                    if (p.x >= 0 && p.x <= item.width && p.y >=0 && p.y <= item.height)
                        return true
                }
                return false
            }

            // Card hand: the current wallpaper fills the back, blurred and
            // dimmed, crossfading as the selection moves (skwd's hand backdrop)
            Item {
                id: handBackdrop
                anchors.fill: parent
                visible: WallpaperState.layoutMode === "hand" && win.visible
                opacity: visible ? 1 : 0

                readonly property string wanted: {
                    var i = carousel.currentIndex
                    if (!visible || i < 0 || i >= wallpaperModel.count) return ""
                    var e = wallpaperModel.get(i)
                    return e && e.thumb ? "file://" + e.thumb : ""
                }
                property bool _showA: true
                // Load into the hidden image; once decoded it fades in on top of
                // the old one, so the desktop never shows through mid-fade
                onWantedChanged: {
                    var hidden = _showA ? backB : backA
                    if (hidden.source.toString() === wanted) _reveal(hidden)
                    else hidden.source = wanted
                }
                function _reveal(img) {
                    if (img.z === 1 && img.opacity === 1) return
                    backA.z = img === backA ? 1 : 0
                    backB.z = img === backB ? 1 : 0
                    _showA = img === backA
                    backFade.target = img
                    backFade.restart()
                }
                NumberAnimation { id: backFade; property: "opacity"; from: 0; to: 1; duration: 420; easing.type: Easing.InOutQuad }

                layer.enabled: visible
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blurMax: 64
                    blur: 1.0
                    brightness: -0.35
                    saturation: -0.15
                }

                Image {
                    id: backA
                    anchors.fill: parent
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 960
                    onStatusChanged: if (status === Image.Ready) handBackdrop._reveal(backA)
                }
                Image {
                    id: backB
                    anchors.fill: parent
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 960
                    onStatusChanged: if (status === Image.Ready) handBackdrop._reveal(backB)
                }
            }

            WallpaperFilterBar {
                id: filterBar
                z: carousel.pointerPicks || carousel.collectionMode ? 1 : 0   // over a layout that leaves the band
                anchors.top: parent.top
                anchors.topMargin: root.isActiveScreen || root.handFade ? 230 : -100
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, parent.width - 80)

                favCount: root.favCount
                hiddenCount: root.hiddenCount

                Behavior on anchors.topMargin {
                    NumberAnimation { duration: 600; easing.type: Easing.OutExpo }
                }
            }

            Item {
                id: fractionBar
                z: carousel.pointerPicks || carousel.collectionMode ? 1 : 0   // over a layout that leaves the band
                anchors.top: filterBar.bottom
                anchors.topMargin: 8
                anchors.horizontalCenter: filterBar.horizontalCenter
                width: filterBar.width - 40
                height: 16
                visible: filterBar.visible && carousel.visibleCount > 0

                readonly property int currentFraction: {
                    var pos = root.currentVisiblePosition()
                    var total = carousel.visibleCount
                    if (total <= 1) return 0
                    return Math.max(0, Math.min(9, Math.round(((pos - 1) / (total - 1)) * 9)))
                }

                Repeater {
                    model: 10
                    delegate: Item {
                        required property int index
                        width: fractionBar.width / 10
                        height: fractionBar.height
                        x: index * width

                        readonly property bool active: index === fractionBar.currentFraction

                        CutShape {
                            anchors.centerIn: parent
                            width: active ? 12 : 5
                            height: active ? 12 : 5
                            fillColor: active ? Theme.cyan : CP.alpha(Theme.cyan, 0.3)
                            strokeColor: active ? CP.alpha(Theme.cyan, 0.9) : "transparent"
                            strokeWidth: 1; inset: 0.5
                            cutTopLeft: 2; cutBottomRight: 2

                            Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                            Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                            Behavior on fillColor { ColorAnimation { duration: 220 } }
                            Behavior on strokeColor { ColorAnimation { duration: 220 } }
                        }
                    }
                }
            }

            // ── Carousel ────────────────────────────────────────
            Item {
                id: carousel
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                height: 460
                // The hand leans out of the band in perspective
                // and so do Geometric's curves and a turned or stretched Wall
                clip: WallpaperState.layoutMode !== "hand" && WallpaperState.layoutMode !== "geometric"
                      && WallpaperState.layoutMode !== "collection"
                      && !(WallpaperState.layoutMode === "wall" && !_stageFlat)

                // Wall and Geometric: the selection follows the pointer, WASD
                // moves it, the wheel scrolls
                readonly property bool pointerPicks: WallpaperState.layoutMode === "wall"
                                                  || WallpaperState.layoutMode === "geometric"

                // The Wall scrolls a row per wheel notch (touchpads add up to
                // one), the selection then follows the pointer. The cards'
                // MouseAreas call it too: a wheel they reject never reaches
                // this area.
                property real _wallWheelAcc: 0
                function wallWheel(dy) {
                    _wallWheelAcc += dy
                    var rows = 0
                    while (_wallWheelAcc >= 120)  { _wallWheelAcc -= 120; rows-- }
                    while (_wallWheelAcc <= -120) { _wallWheelAcc += 120; rows++ }
                    if (rows === 0) return
                    if (WallpaperState.layoutMode === "geometric") {
                        if (!_hexLast) return
                        _hexCam += rows * _hexLast.stepX
                    } else {
                        if (!_wallLast) return
                        _wallCam += rows * _wallLast.rowH
                    }
                    _wallKeepCam = true
                    updateCards()
                    // The card that lands under the pointer: no hover tells,
                    // as the pointer did not move
                    if (!pointer.hovered || flippedIndex >= 0) return
                    var pp = pointer.point.position
                    var q = mapFromItem(mainLayout, pp.x, pp.y)
                    var R = _pickRects
                    for (var k = R.length - 1; k >= 0; k--) {
                        var r = R[k]
                        if (!_inCard(r, q)) continue
                        if (r[0] !== currentIndex) {
                            _wallKeepCam = true
                            currentIndex = r[0]
                            updateCards()
                        }
                        break
                    }
                    _wallPtr = pp
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: carousel.pointerPicks || carousel.collectionMode
                    acceptedButtons: Qt.NoButton
                    onWheel: wheel => {
                        if (carousel.collectionMode) carousel.collectionWheel(wheel.angleDelta.y)
                        else carousel.wallWheel(wheel.angleDelta.y)
                    }
                }

                // Collection's shelf: a small tilted stack of covers per pile
                Item {
                    id: colShelfView
                    anchors.fill: parent
                    visible: carousel.collectionShelf
                    z: 2000
                    readonly property real pileW: 300
                    readonly property real gap: 48
                    readonly property real total: carousel.colShelf.length * (pileW + gap) - gap
                    readonly property real selX: carousel._colShelfIdx * (pileW + gap) + pileW / 2

                    Row {
                        id: shelfRow
                        spacing: colShelfView.gap
                        anchors.verticalCenter: parent.verticalCenter
                        x: colShelfView.total <= colShelfView.width - 80
                           ? (colShelfView.width - colShelfView.total) / 2
                           : Math.max(colShelfView.width - 40 - colShelfView.total,
                                      Math.min(40, colShelfView.width / 2 - colShelfView.selX))
                        Behavior on x { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }

                        Repeater {
                            model: carousel.colShelf
                            Item {
                                id: pile
                                required property var modelData
                                required property int index
                                readonly property bool sel: index === carousel._colShelfIdx
                                width: colShelfView.pileW
                                height: 420
                                opacity: sel ? 1 : 0.55
                                Behavior on opacity { NumberAnimation { duration: 120 } }

                                // The covers in a small crate, the same camera as the stack;
                                // back to front, the first card is the nearest
                                Item {
                                    id: stackBox
                                    width: parent.width
                                    height: 330
                                    y: pile.sel ? -14 : 0
                                    Behavior on y { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                                    readonly property int n: Math.max(1, pile.modelData.thumbs.length)
                                    readonly property real side: 200
                                    readonly property var cam: SM.camera(WallpaperState.colStage.pitch, side * 2.0)
                                    // The whole small crate fitted in the box
                                    readonly property var fitT: {
                                        var all = []
                                        for (var k = 0; k < n; k++) {
                                            var o = SM.slot(cam, side, WallpaperState.colStage.lean, (n - 1) / 2 - k, side * 0.3, side * 0.04)
                                            all.push(o.quad, o.edge)
                                        }
                                        return SM.fit(all, 10, 10, width - 10, height - 6)
                                    }
                                    function m4(m) {
                                        var a = SM.to4(m)
                                        return Qt.matrix4x4(a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7],
                                                            a[8], a[9], a[10], a[11], a[12], a[13], a[14], a[15])
                                    }
                                    Repeater {
                                        model: stackBox.n
                                        Item {
                                            id: cover
                                            required property int index
                                            readonly property int k: stackBox.n - 1 - index      // 0 = the nearest
                                            readonly property var sl: {
                                                var o = SM.slot(stackBox.cam, stackBox.side, WallpaperState.colStage.lean,
                                                                (stackBox.n - 1) / 2 - k, stackBox.side * 0.3, stackBox.side * 0.04)
                                                return { quad: SM.place(stackBox.fitT, o.quad), edge: SM.place(stackBox.fitT, o.edge) }
                                            }
                                            // The thickness first, under the face
                                            Item {
                                                width: 100; height: 10
                                                transform: Matrix4x4 { matrix: stackBox.m4(SM.rectToQuad3(0, 0, 100, 10, cover.sl.edge)) }
                                                Rectangle { anchors.fill: parent; color: Qt.darker(Theme.void2, 1.1) }
                                                Rectangle { anchors.fill: parent; color: CP.alpha(cover.k === 0 && pile.sel ? Theme.cyan : Theme.yellow, cover.k === 0 && pile.sel ? 0.45 : 0.16) }
                                                Rectangle { width: parent.width; height: 1.5; color: CP.alpha(Theme.cyan, 0.4) }
                                            }
                                            Item {
                                                width: stackBox.side; height: stackBox.side
                                                transform: Matrix4x4 { matrix: stackBox.m4(SM.rectToQuad3(0, 0, stackBox.side, stackBox.side, cover.sl.quad)) }
                                                Rectangle {
                                                    anchors.fill: parent
                                                    color: Theme.void_
                                                }
                                                Image {
                                                    anchors.fill: parent
                                                    anchors.margins: 1
                                                    visible: cover.k < pile.modelData.thumbs.length
                                                    source: visible ? "file://" + pile.modelData.thumbs[cover.k] : ""
                                                    fillMode: Image.PreserveAspectCrop
                                                    sourceSize.width: 256
                                                    asynchronous: true
                                                }
                                                Text {
                                                    anchors.centerIn: parent
                                                    visible: pile.modelData.thumbs.length === 0
                                                    text: "EMPTY"
                                                    font.family: Theme.font; font.pixelSize: 12; font.letterSpacing: 3
                                                    color: Colours.textMuted
                                                }
                                                // Further back darker, in the shadow of the one in front
                                                Rectangle {
                                                    anchors.fill: parent
                                                    gradient: Gradient {
                                                        GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, cover.k * 0.12) }
                                                        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, cover.k > 0 ? 0.55 + cover.k * 0.1 : 0) }
                                                    }
                                                }
                                                Rectangle {
                                                    anchors.fill: parent
                                                    color: "transparent"
                                                    border.width: cover.k === 0 && pile.sel ? 2 : 1
                                                    border.color: cover.k === 0 && pile.sel ? Theme.cyan : CP.alpha(Theme.cyan, 0.25)
                                                }
                                            }
                                        }
                                    }
                                }

                                Column {
                                    anchors.top: stackBox.bottom
                                    anchors.topMargin: 6
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    spacing: 4
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: (pile.modelData.playing ? "▶ " : "◢ ") + pile.modelData.label
                                        font.family: Theme.font; font.pixelSize: 15; font.bold: true; font.letterSpacing: 3
                                        color: pile.sel ? Theme.cyan : Colours.accentPrimary
                                    }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: pile.modelData.count + (pile.modelData.count === 1 ? " CARD" : " CARDS")
                                              + " · " + (pile.modelData.kind === "playlist" ? "PLAYLIST" : "SET")
                                        font.family: Theme.font; font.pixelSize: 10; font.letterSpacing: 2
                                        color: pile.modelData.kind === "playlist" ? CP.alpha(Theme.magenta, 0.85) : Colours.textMuted
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onContainsMouseChanged: if (containsMouse) carousel._colShelfIdx = pile.index
                                    onClicked: { carousel._colShelfIdx = pile.index; carousel.openPile() }
                                    onWheel: wheel => carousel.collectionWheel(wheel.angleDelta.y)
                                }
                            }
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: shelfRow.bottom
                        anchors.topMargin: 18
                        text: "A/D · WHEEL  MOVE    ENTER · CLICK  OPEN"
                        font.family: Theme.font; font.pixelSize: 10; font.letterSpacing: 3
                        color: Colours.textMuted
                    }
                }

                // Collection: the open pile's name, left of the stack
                Column {
                    visible: carousel.collectionMode && !carousel.collectionShelf
                    x: 96
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6
                    z: 2000
                    Text {
                        text: "◢ " + carousel._colPileLabel
                        font.family: Theme.font; font.pixelSize: 26; font.bold: true; font.letterSpacing: 4
                        color: Theme.cyan
                    }
                    Text {
                        text: (carousel._colLast.indexOf(carousel.currentIndex) + 1) + " / " + carousel._colLast.length
                        font.family: Theme.font; font.pixelSize: 12; font.letterSpacing: 3
                        color: Colours.accentPrimary
                    }
                    Text {
                        visible: carousel._colLast.length === 0
                        text: "EMPTY: NOTHING HERE PASSES THE FILTERS"
                        font.family: Theme.font; font.pixelSize: 10; font.letterSpacing: 3
                        color: Colours.accentWarn
                    }
                    Text {
                        text: "ESC ◂ SHELF"
                        font.family: Theme.font; font.pixelSize: 10; font.letterSpacing: 3
                        color: Colours.textMuted
                    }
                }

                readonly property real  cardSpacing:        -12
                // Cards within this distance from current get their wallpaper
                // pre-loaded (image source set) without being positioned, so
                // they're ready when the user scrolls and don't "reload"
                // visibly. Must be >= WallpaperCard.inBuffer threshold.
                readonly property int   preloadRange:       25
                property string         selectedSearchUrl:  ""
                property bool           searchFocused:      false
                property bool           audioEnabled:       false
                property bool           fastMode:           false
                // True once the user navigates manually. Until then, if a
                // late-arriving catalog batch contains originalWallpaper,
                // we re-center on it so the wrap-around doesn't kick in
                // from currentIndex=0 (which would shift prev cards as the
                // catalog grows — visible as "wallpapers appearing on
                // scroll").
                property bool           _userHasScrolled:   false
                property real           savedVolume:        0.5
                property int            selectedSearchIdx:  -1
                property int            currentIndex:       0
                property int            visibleCount:       0
                property int            rapidCount:         0
                // Card back: the card turned over (-1: none). In the hand its
                // face switches only once the flipping strips land (_flipFace).
                property int            flippedIndex:       -1
                property bool           _flipFace:          false

                onCurrentIndexChanged: {
                    metaUpdateTimer.restart()
                    if (flippedIndex >= 0 && flippedIndex !== currentIndex) _flipReset()
                }

                onSelectedSearchIdxChanged: {
                    if (selectedSearchIdx >= 0 && filterBar.resultsModel && filterBar.resultsModel.count > 0) {
                        searchResultsPanel.positionAtIndex(selectedSearchIdx)
                        // Load more when near the end
                        if (selectedSearchIdx >= filterBar.resultsModel.count - 3) {
                            filterBar.loadMoreResults()
                        }
                        var sr = filterBar.resultsModel.get(selectedSearchIdx)
                        if (sr.fileSize > 0) {
                            root._searchFileSize = root.formatSize(sr.fileSize)
                        } else {
                            var bn = sr.fullUrl.substring(sr.fullUrl.lastIndexOf("/") + 1)
                            if (root.localBasenames[bn] === true) {
                                searchSizeProc.command = ["bash", "-c",
                                    "stat -c%s \"$HOME/Pictures/wallpapers/" + bn + "\" 2>/dev/null"]
                                searchSizeProc.running = true
                            } else if (sr.source !== "wpe" && sr.fullUrl.startsWith("http")) {
                                searchSizeProc.command = ["bash", "-c",
                                    "curl -sIL --max-time 5 '" + sr.fullUrl + "' 2>/dev/null | grep -i '^content-length:' | tail -1 | awk '{print $2}' | tr -d '\\r'"]
                                searchSizeProc.running = true
                            } else if (sr.source === "wpe") {
                                searchSizeProc.command = ["bash", "-c",
                                    "curl -s --max-time 10 -X POST " +
                                    "'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/' " +
                                    "-d 'itemcount=1&publishedfileids[0]=" + sr.fullUrl + "' 2>/dev/null | " +
                                    "python3 -c \"import sys,json; d=json.load(sys.stdin); " +
                                    "print(d['response']['publishedfiledetails'][0].get('file_size','0'))\" 2>/dev/null"]
                                searchSizeProc.running = true
                            } else {
                                root._searchFileSize = ""
                            }
                        }
                    } else {
                        root._searchFileSize = ""
                    }
                }

                Timer {
                    id: fastModeTimer
                    interval: 400
                    onTriggered: {
                        if (!carousel.fastMode) return
                        carousel.fastMode = false
                        carousel.rapidCount = 0
                        carousel.updateCards()
                    }
                }

                function widthForDist(dist) {
                    if (dist === 0) return 600
                    return Math.max(40, 200 - dist * 22)
                }

                function heightForDist(dist) {
                    if (dist === 0) return 450
                    return Math.max(160, 420 - dist * 28)
                }

                function centerXFor(idx) {
                    var center = width / 2 + 40
                    if (idx === currentIndex) return center

                    var dir = idx > currentIndex ? 1 : -1
                    var pos = center

                    for (var i = currentIndex; i !== idx; i += dir) {
                        var d1 = Math.abs(i - currentIndex)
                        var d2 = d1 + 1
                        var w1 = widthForDist(d1)
                        var w2 = widthForDist(d2)
                        pos += dir * (w1 / 2 + cardSpacing + w2 / 2)
                    }

                    return pos
                }

                // -- Layouts (WallpaperState.layoutMode) ---------------
                // Every layout but "slices" lives in its own function. They only
                // place cards (x, size, distance, opacity): loading, previews,
                // glitch and filters stay the card's business.
                function _customLayout() {
                    switch (WallpaperState.layoutMode) {
                        case "depth": layoutDepth(); return true
                        case "hand":  layoutHand();  return true
                        case "wall":  layoutWall();  return true
                        case "geometric": layoutHex(); return true
                        case "collection": layoutCollection(); return true
                    }
                    return false
                }

                // Visible card indices; snaps currentIndex onto one of them
                function _visibleIndices() {
                    var vis = []
                    for (var i = 0; i < repeater.count; i++) {
                        var it = repeater.itemAt(i)
                        if (it && it.isVisible) vis.push(i)
                    }
                    visibleCount = vis.length
                    if (vis.length > 0 && vis.indexOf(currentIndex) === -1) {
                        var best = vis[0]
                        for (var j = 1; j < vis.length; j++)
                            if (Math.abs(vis[j] - currentIndex) < Math.abs(best - currentIndex)) best = vis[j]
                        currentIndex = best
                    }
                    return vis
                }

                // Signed shortest distance from position cur to v on a ring of n
                function _ringOffset(v, cur, n) {
                    var r = (v - cur + n) % n
                    var l = (cur - v + n) % n
                    return r <= l ? r : -l
                }

                // Off screen; the image stays warm within preloadRange
                function _park(item, dist) {
                    // Collection: a card drawn onto its quad goes at once, or its
                    // shrinking box would blow its badges up over the quad
                    if (item.quadOn) {
                        var was = item.animEnabled
                        item.animEnabled = false
                        item.cardWidth = 0
                        item.cardHeight = 0
                        item.quadOn = false
                        item.poseOn = false
                        item.animEnabled = was
                    }
                    item.distFromCurrent = dist <= preloadRange ? dist : 9999
                    item.cardWidth = 0
                    item.cardHeight = 0
                    item.isPreload = false
                }

                // Moves a card, without animating the jump when it wraps around
                function _place(item, x, w, h) {
                    if (Math.abs(x - item.x) > width) {
                        item.animEnabled = false
                        item.cardWidth = w
                        item.cardHeight = h
                        item.x = x
                        item.animEnabled = true
                    } else {
                        item.cardWidth = w
                        item.cardHeight = h
                        item.x = x
                    }
                }

                // Depth parallax: each card is a window and the pointer is the
                // eye. A card pans by its distance from the pointer, so the one
                // under it shows its centre and the others look away from it.
                // Until the pointer moves the eye is the row centre, which is
                // skwd's own position parallax. Only placed cards are updated
                property var _parallaxCards:    []     // [{ item, center }]
                property real _parallaxRange:   1
                property real _eyeX:            NaN

                function _parallaxFor(center, rowCenter) {
                    var eye = isNaN(_eyeX) ? rowCenter : _eyeX
                    return Math.max(-1, Math.min(1, (center - eye) / _parallaxRange))
                }

                Connections {
                    target: pointer
                    enabled: WallpaperState.layoutMode === "depth"
                    function onPointChanged() {
                        if (!pointer.hovered) return
                        carousel._eyeX = carousel.mapFromItem(mainLayout, pointer.point.position.x, 0).x
                        var cards = carousel._parallaxCards
                        for (var i = 0; i < cards.length; i++)
                            cards[i].item.parallax = carousel._parallaxFor(cards[i].center, 0)
                    }
                }

                function _resetLayoutProps() {
                    _parallaxCards = []
                    for (var i = 0; i < repeater.count; i++) {
                        var it = repeater.itemAt(i)
                        if (!it) continue
                        it.handFadeStop()
                        it.cardOpacity = 1
                        it.parallaxEnabled = false
                        it.parallax = 0
                        it.parallaxY = 0
                        it.parallaxZoom = 1.6
                        it.handEnabled = false
                        it.flat = false
                        it.polyShape = ""
                        it.wa = 1; it.wb = 0; it.wc = 0; it.wd = 1
                        it.quadOn = false
                        it.poseOn = false
                        it.crate = null
                        it.shade = 0
                        it.shadeLow = 0
                        it.stackZ = -1
                        it.stopPirouette()
                        it.y = 0
                        it.poseMs = HM.SELECT_MS
                        it.poseCurve = HM.EASE_SELECT
                    }
                }

                // ── Card hand (skwd-wall "Card hand", geometry in HandMath.js) ──
                // Five cards fanned in perspective. The current one is pulled
                // out of the fan; moving past the hand deals the next five with
                // one of skwd's moves, the old cards flying out and the new ones
                // flying in, each trailed by two ghosts. The whole hand tilts
                // with the pointer and the current wallpaper fills the back.
                property var  _handCards:   []     // items of the hand on screen
                property int  _handOffset:  -1     // first visible position of the hand
                property bool _handDealing: false
                property int  _handMove:    -1
                property var  _handIncoming: []
                property real _rigTargetX:  0
                property real _rigTargetY:  0
                property real _rigKickX:    0
                property real _rigKickY:    0
                // skwd's stage scale, capped so the pulled-out card fits the band
                // (lifted, scaled 1.02 and brought forward ~9 % by the perspective)
                readonly property real _handK: Math.min(HM.stageScale(width, win.height),
                                                        height * 0.92 / (HM.CARD_H * 1.2))

                // Springy rig: follows the pointer, kicked a little on every deal
                property real handRigX: _rigTargetX + _rigKickX
                property real handRigY: _rigTargetY + _rigKickY
                Behavior on handRigX { enabled: WallpaperState.layoutMode === "hand"; SpringAnimation { spring: 3.2; damping: 0.28; epsilon: 0.01 } }
                Behavior on handRigY { enabled: WallpaperState.layoutMode === "hand"; SpringAnimation { spring: 3.2; damping: 0.28; epsilon: 0.01 } }
                onHandRigXChanged: _pushRig()
                onHandRigYChanged: _pushRig()

                Timer {
                    id: rigKickReset
                    interval: 90
                    onTriggered: { carousel._rigKickX = 0; carousel._rigKickY = 0 }
                }

                Connections {
                    target: pointer
                    enabled: WallpaperState.layoutMode === "hand"
                    function onPointChanged() {
                        if (!pointer.hovered) return
                        var t = HM.tiltTarget(pointer.point.position.x, pointer.point.position.y,
                                                mainLayout.width, mainLayout.height)
                        carousel._rigTargetX = t[0]
                        carousel._rigTargetY = t[1]
                    }
                }

                function _pushRig() {
                    var shift = HM.rigShift(handRigX, handRigY, _handK)
                    for (var i = 0; i < _handCards.length; i++) {
                        var it = _handCards[i]
                        it.rigX = handRigX
                        it.rigY = handRigY
                        _handImageShift(it, shift)
                    }
                }

                // skwd crops the image 1.1x and slides it with the rig, less on
                // the outer cards
                function _handImageShift(it, shift) {
                    var df = 1 - 0.16 * Math.abs(it._handN || 0)
                    var mx = Math.max(1, (HM.CROP_ZOOM - 1) * it.cardWidth / 2)
                    var my = Math.max(1, (HM.CROP_ZOOM - 1) * it.cardHeight / 2)
                    it.parallax = Math.max(-1, Math.min(1, shift[0] * df / mx))
                    it.parallaxY = Math.max(-1, Math.min(1, shift[1] * df / my))
                }

                function _handSetPose(it, p) {
                    it.hx = p.x; it.hy = p.y; it.hz = p.z
                    it.hrx = p.rx; it.hry = p.ry; it.hrz = p.rz; it.hrf = p.rf
                    it.hs = p.s
                }

                // Turns a card into a hand card: size, camera, rig, image crop
                function _handAdopt(it, n) {
                    var k = _handK
                    it._handN = n
                    it.cardWidth = HM.CARD_W * k
                    it.cardHeight = HM.CARD_H * k
                    it.x = 0
                    it.handK = k
                    it.camX = width / 2 + 40
                    it.camY = height / 2 + (HM.ANCHOR_Y - 0.5) * height
                    it.camD = HM.PERSPECTIVE * k
                    it.camShiftY = HM.PERSPECTIVE_DROP * win.height
                    it.handFadeStop()
                    it.cardOpacity = 1
                    it.parallaxEnabled = true
                    it.parallaxZoom = HM.CROP_ZOOM
                    it.rigX = handRigX
                    it.rigY = handRigY
                    if (it.opacity < 0.5) it.opacity = 1
                    it.handEnabled = true
                }

                // Rest poses: the current card out of the fan, the rest spread
                function _handRestPose(slot, len, sel, k) {
                    if (slot === sel) return HM.selPose(k)
                    var n = HM.fanSlot(slot, len, sel)
                    var push = sel >= 0 ? 1 : 0
                    return HM.fanPose(n, k, 1 + 0.24 * push, 0, -150 * k * push, 1)
                }

                function layoutHand() {
                    var vis = _visibleIndices()
                    var n = vis.length
                    if (n === 0) return
                    var pos = {}
                    for (var q = 0; q < n; q++) pos[vis[q]] = q
                    var cur = pos[currentIndex]
                    var offset = HM.handWindow(cur, n, HM.COUNT)
                    // A hidden picker just takes its places; opening it deals afresh
                    if (!root.isActiveScreen) {
                        _handStop()
                        _handOffset = offset
                        _handArrange(vis, pos, cur, 0, HM.EASE_SELECT)
                        return
                    }
                    if (_handDealing) return        // the deal picks up the new offset when done
                    if (offset !== _handOffset) {
                        _handDeal(vis, pos, offset)
                        return
                    }
                    _handArrange(vis, pos, cur, HM.SELECT_MS, HM.EASE_SELECT)
                }

                // Places the hand at rest; every other card is parked
                function _handArrange(vis, pos, cur, ms, curve) {
                    var n = vis.length
                    var k = _handK
                    var len = HM.handLen(_handOffset, n, HM.COUNT)
                    var sel = cur - _handOffset
                    var cards = []
                    for (var i = 0; i < repeater.count; i++) {
                        var item = repeater.itemAt(i)
                        if (!item) continue
                        var p = pos[i]
                        var slot = p === undefined ? -1 : p - _handOffset
                        if (slot < 0 || slot >= len) {
                            var d = p === undefined ? 9999 : Math.abs(p - cur)
                            item.handEnabled = false
                            _park(item, d)
                            continue
                        }
                        var wasHand = item.handEnabled
                        if (!wasHand) item.animEnabled = false
                        _handAdopt(item, HM.slotN(slot, len))
                        item.distFromCurrent = Math.abs(slot - sel)
                        item.isPreload = false
                        item.poseMs = ms
                        item.poseCurve = curve
                        item.handHoverable = true
                        var rp = _handRestPose(slot, len, sel, k)
                        if (item.index === flippedIndex && _flipFace) rp = HM.twisted(rp, 2, k)
                        _handSetPose(item, rp)
                        if (!wasHand) item.animEnabled = true
                        cards.push(item)
                    }
                    _handCards = cards
                    _pushRig()
                }

                function _handKick() {
                    var r1 = Math.random() - 0.5, r2 = Math.random() - 0.5
                    // skwd adds velocity; a short target jolt makes the spring do the same
                    _rigKickY = r1 * 620 / 60
                    _rigKickX = r2 * 280 / 60
                    rigKickReset.restart()
                }

                function _handDeal(vis, pos, offset) {
                    var n = vis.length
                    var k = _handK
                    _handMove = (_handMove + 1) % HM.MOVES.length
                    var mv = HM.MOVES[_handMove]
                    var leaving = _handCards
                    _handDealing = true
                    handReveal.reset()
                    _handKick()
                    var ribbonEnd = 0
                    for (var s = 0; s < leaving.length; s++) {
                        var it = leaving[s]
                        it.handHoverable = false
                        // Ribbon: the strips fly, the card behind them barely moves
                        if (mv === "ribbon")
                            ribbonEnd = Math.max(ribbonEnd, handRibbons.launch(s, it, 1))
                        else
                            handGhosts.launch(s, it, HM.OUT_MS, HM.EASE_DEAL_OUT,
                                              HM.movePose(mv, it._handN, 1, k), s * HM.CARD_STAGGER_MS)
                    }
                    handDealStep.start(leaving, mv, 1, HM.OUT_MS, HM.EASE_DEAL_OUT)
                    var outMs = leaving.length > 0
                        ? Math.max((leaving.length - 1) * HM.CARD_STAGGER_MS + HM.OUT_MS, ribbonEnd)
                          : 0      // no gap: the cards (or strips) are already faded out
                    handSwapTimer.offset = offset
                    handSwapTimer.mv = mv
                    handSwapTimer.interval = Math.max(1, outMs)
                    handSwapTimer.restart()
                }

                // Staggers a deal: one card every CARD_STAGGER_MS
                Timer {
                    id: handDealStep
                    interval: HM.CARD_STAGGER_MS
                    repeat: true
                    property var cards: []
                    property string mv: ""
                    property real dir: 1
                    property int ms: 0
                    property var curve: []
                    property var targets: null
                    property int next: 0
                    function start(list, move, d, duration, ease, poses) {
                        cards = list; mv = move; dir = d; ms = duration; curve = ease
                        targets = poses || null
                        next = 0
                        stop()
                        if (list.length > 0) { _step(); if (next < cards.length) restart() }
                    }
                    function _step() {
                        var it = cards[next]
                        it.poseMs = ms
                        it.poseCurve = curve
                        // Out of the last 30 % of the flight, into the first: no card
                        // stops dead at the far end or appears from nowhere. The
                        // ribbon's strips fade on their own.
                        if (mv !== "ribbon")
                            it.handFade(dir > 0 ? 0 : 1, dir > 0 ? ms * 0.7 : 0, ms * 0.3)
                        carousel._handSetPose(it, targets ? targets[next]
                            : HM.movePose(mv, it._handN, dir, carousel._handK))
                        next++
                    }
                    onTriggered: { if (next < cards.length) _step(); if (next >= cards.length) stop() }
                }

                Timer {
                    id: handSwapTimer
                    property int offset: 0
                    property string mv: ""
                    onTriggered: carousel._handSwap(offset, mv)
                }

                Timer {
                    id: handLandTimer
                    onTriggered: {
                        handRibbons.clear()
                        carousel._handDealing = false
                        carousel.layoutHand()
                    }
                }

                // Old hand gone: park it, bring the new one in from the far side
                function _handSwap(offset, mv) {
                    var vis = _visibleIndices()
                    var n = vis.length
                    if (n === 0) { _handDealing = false; return }
                    var pos = {}
                    for (var q = 0; q < n; q++) pos[vis[q]] = q
                    var k = _handK
                     // Only the cards that change are touched: walking all ~700 of
                    // them here cost a dropped frame mid-flight. The rest are
                    // parked already; layoutHand sets the preload window right
                    // once the hand has landed.
                    // The leaving cards drop out of sight before their strips let
                    // go of them, and shrink at once: an animated shrink would
                    // resize their layers every frame.
                    // The first hand (a layout switch, the picker opening): what the
                    // previous layout left on screen goes at once
                    if (_handCards.length === 0) {
                        for (var j = 0; j < repeater.count; j++) {
                            var other = repeater.itemAt(j)
                            if (!other) continue
                            var op = pos[j]
                            other.animEnabled = false
                            other.handEnabled = false
                            _park(other, op === undefined ? 9999 : Math.abs(op - pos[currentIndex]))
                            other.animEnabled = true
                        }
                    }
                    for (var o = 0; o < _handCards.length; o++) {
                        var gone = _handCards[o]
                        var gp = pos[gone.index]
                        gone.animEnabled = false
                        gone.cardOpacity = 0
                        gone.handEnabled = false
                        _park(gone, gp === undefined ? 9999 : Math.abs(gp - pos[currentIndex]))
                        gone.animEnabled = true
                    }
                    handRibbons.clear()
                    _handOffset = Math.min(offset, Math.max(0, n - 1))
                    var len = HM.handLen(_handOffset, n, HM.COUNT)
                    var cards = [], targets = []
                    for (var slot = 0; slot < len; slot++) {
                        var item = repeater.itemAt(vis[_handOffset + slot])
                        if (!item) continue
                        var nn = HM.slotN(slot, len)
                        item.animEnabled = false
                        _handAdopt(item, nn)
                        if (mv !== "ribbon") item.cardOpacity = 0     // fades in as it starts (handDealStep)
                        item.handHoverable = false
                        item.distFromCurrent = slot
                        item.isPreload = false
                        _handSetPose(item, HM.movePose(mv, nn, -1, k))
                        item.animEnabled = true
                        cards.push(item)
                        targets.push(HM.fanPose(nn, k, 1, 0, 0, 1))
                    }
                    _handCards = cards
                    _pushRig()
                    var ribbonEnd = 0
                    for (var s = 0; s < cards.length; s++) {
                        if (mv === "ribbon")
                            ribbonEnd = Math.max(ribbonEnd, handRibbons.launch(s, cards[s], -1))
                        else
                            handGhosts.launchFrom(s + HM.COUNT, cards[s], HM.movePose(mv, cards[s]._handN, -1, k),
                                                  HM.IN_MS, HM.EASE_DEAL_IN, targets[s], s * HM.CARD_STAGGER_MS)
                    }
                    handDealStep.start(cards, mv, -1, HM.IN_MS, HM.EASE_DEAL_IN, targets)
                    handLandTimer.interval = Math.max(1, (cards.length - 1) * HM.CARD_STAGGER_MS + HM.IN_MS,
                                                ribbonEnd)
                    handLandTimer.restart()
                }

                // Leaving the hand layout: nothing may keep running
                function _handStop() {
                    handDealStep.stop()
                    handSwapTimer.stop()
                    handLandTimer.stop()
                    handGhosts.clear()
                    handRibbons.clear()
                    handReveal.reset()
                    _flipReset()
                    _handDealing = false
                    _handOffset = -1
                    _handCards = []
                }

                // ── Card back ──
                // I or a right click turns the current card over. Off the hand
                // the card turns about its upright axis (WallpaperCard.flip);
                // in the hand it turns as strips (HandRibbons.flip) while the
                // card twists, as in skwd.
                function toggleFlip(idx) {
                    if (idx < 0 || idx >= repeater.count || _handDealing || handReveal.active) return
                    if (idx !== currentIndex) {
                        _userHasScrolled = true
                        currentIndex = idx
                        updateCards()
                    }
                    if (WallpaperState.layoutMode === "hand") {
                        if (!handFlipTimer.running) _handFlip(idx, flippedIndex === idx)
                        return
                    }
                    flippedIndex = flippedIndex === idx ? -1 : idx
                    // The Wall's and Geometric's cells are too small for a back: it comes forward
                    if (pointerPicks) updateCards()
                }

                function closeFlip() {
                    if (flippedIndex >= 0) toggleFlip(flippedIndex)
                }

                // At once: navigation, deals, layout changes, closing the picker
                function _flipReset() {
                    handFlipTimer.stop()
                    handTwistTimer.stop()
                    if (flippedIndex >= 0 && WallpaperState.layoutMode === "hand") handRibbons.clear()
                    flippedIndex = -1
                    _flipFace = false
                }

                function _handFlip(idx, closing) {
                    var it = repeater.itemAt(idx)
                    var slot = _handCards.indexOf(it)
                    if (!it || slot < 0) return
                    var k = _handK
                    var rest = _handRestPose(slot, _handCards.length, slot, k)
                    it.poseMs = HM.TWIST_MS
                    it.poseCurve = HM.EASE_TWIST
                    _handSetPose(it, HM.twisted(rest, closing ? 3 : 1, k))
                    handTwistTimer.card = it
                    handTwistTimer.pose = HM.twisted(rest, closing ? 0 : 2, k)
                    handTwistTimer.interval = closing ? HM.FLIP_CLOSE_LIFT_MS : HM.FLIP_LIFT_MS
                    handTwistTimer.restart()
                    if (!closing) flippedIndex = idx
                    _flipFace = false          // the strips show the face; the plate is theirs
                    handFlipTimer.closing = closing
                    handFlipTimer.interval = handRibbons.flip(slot, it, closing)
                    handFlipTimer.restart()
                }

                Timer {
                    id: handTwistTimer
                    property var card: null
                    property var pose: null
                    onTriggered: carousel._handSetPose(card, pose)
                }

                Timer {
                    id: handFlipTimer
                    property bool closing: false
                    onTriggered: {
                        handRibbons.clear()
                        if (closing) carousel.flippedIndex = -1
                        else carousel._flipFace = true
                    }
                }

                // Two trails per dealt card (skwd GHOST_LEVELS), out and in
                HandGhosts {
                    id: handGhosts
                    anchors.fill: parent
                    z: 0      // under every hand card (z >= ~400): a trail runs behind
                    rigX: carousel.handRigX
                    rigY: carousel.handRigY
                }

                // Ribbon deal: the cards cut into flying strips
                HandRibbons {
                    id: handRibbons
                    anchors.fill: parent
                    z: 1500
                    rigX: carousel.handRigX
                    rigY: carousel.handRigY
                }

                // Reveal (V): the hand turns into slats showing the current wallpaper
                HandReveal {
                    id: handReveal
                    anchors.fill: parent
                    z: 1600
                    cards: carousel._handCards
                    k: carousel._handK
                    rigX: carousel.handRigX
                    rigY: carousel.handRigY
                    entry: {
                        var i = carousel.currentIndex
                        return i >= 0 && i < wallpaperModel.count ? wallpaperModel.get(i) : null
                    }
                    videoVolume: carousel.audioEnabled ? carousel.savedVolume : 0
                    onKick: (dy, dx) => {
                        carousel._rigKickY = dy
                        carousel._rigKickX = dx
                        rigKickReset.restart()
                    }
                }

                // Depth (skwd-wall): a row of tall cards shrinking with distance
                // on a log curve; one more card each side waits faded out, so
                // the row slides in and out instead of popping
                readonly property var depth: ({ width: 280, height: 520, spacing: 280, count: 5, falloff: 0.05 })

                function _depthOffset(n, f) {
                    return (n < 0 ? -1 : 1) * Math.log(1 + f * Math.abs(n)) / f
                }

                function layoutDepth() {
                    var vis = _visibleIndices()
                    var n = vis.length
                    if (n === 0) return
                    var d = depth
                    var pos = {}
                    for (var k = 0; k < n; k++) pos[vis[k]] = k
                    var cur = pos[currentIndex]
                    var radius = (Math.max(3, Math.min(21, d.count)) - 1) / 2
                    var span = _depthOffset(radius, d.falloff) * d.spacing + d.width / 2
                    var fit = Math.min((width / 2 - 36) / span, height / d.height, 1)
                    var cx = width / 2 + 40
                    // Full pan on the outermost visible cards (skwd reaches it only
                    // on the hidden ones, which makes the effect barely visible)
                    _parallaxRange = _depthOffset(radius, d.falloff) * d.spacing * fit
                    var placed = []

                    for (var i = 0; i < repeater.count; i++) {
                        var item = repeater.itemAt(i)
                        if (!item) continue
                        if (pos[i] === undefined) { _park(item, 9999); continue }
                        var off = _ringOffset(pos[i], cur, n)
                        var a = Math.abs(off)
                        if (a > radius + 1) { _park(item, a); continue }
                        var scale = 1 / (1 + d.falloff * a)
                        var w = d.width * fit * scale
                        var h = d.height * fit * scale
                        var o = _depthOffset(off, d.falloff)
                        var t = Math.max(0, Math.min(1, radius + 1 - a))
                        item.distFromCurrent = a
                        item.isPreload = false
                        if (item.opacity < 0.5) item.opacity = 1
                        item.cardOpacity = t * t * (3 - 2 * t)
                        var center = cx + o * d.spacing * fit
                        item.parallaxEnabled = true
                        item.parallax = _parallaxFor(center, cx)
                        placed.push({ item: item, center: center })
                        _place(item, center - w / 2, w, h)
                    }
                    _parallaxCards = placed
                }

                // ── Wall (skwd-wall Wall: a scrolling grid) ──
                // Three rows of 16:9 cells fill the band; as many columns as
                // fit. The arrangement (WallpaperState.wallVariant) follows
                // skwd's grid_placements; the camera keeps the current row in
                // the middle, and each card glides there with its own x/y.
                readonly property var wall: ({ rows: 3, gap: 16, aspect: 16 / 9, fill: 0.92, stagger: 0.5,
                                               bend: 0.65, radius: 720 })   // cylinder, skwd's defaults
                property var _wallLast: null        // last placements, for row steps
                property var _pickRects: []         // [index, x, y, w, h] of placed cards, for wheel picks

                // q in a placed card r: its box, or Geometric's outline in it
                function _inCard(r, q) {
                    // Back through the card's linear map (Geometric), if any
                    var a = r[5] ?? 1, b = r[6] ?? 0, c = r[7] ?? 0, dd = r[8] ?? 1
                    var det = a * dd - b * c || 1
                    var qx = q.x - r[1] - r[3] / 2, qy = q.y - r[2] - r[4] / 2
                    var u = (dd * qx - b * qy) / det / Math.max(1, r[3]) + 0.5
                    var v = (a * qy - c * qx) / det / Math.max(1, r[4]) + 0.5
                    if (u < 0 || u > 1 || v < 0 || v > 1) return false
                    var it = repeater.itemAt(r[0])
                    var P = it ? it._poly : []
                    var inside = P.length === 0
                    for (var k = 0, j = P.length - 1; k < P.length; j = k++) {
                        if ((P[k][1] > v) !== (P[j][1] > v)
                            && u < (P[j][0] - P[k][0]) * (v - P[k][1]) / (P[j][1] - P[k][1]) + P[k][0])
                            inside = !inside
                    }
                    return inside
                }
                property real _wallCam: 0           // scroll, px from the top of the grid
                // A pick by the pointer (hover, click, wheel) keeps the wall
                // where it is: re-centring would move the card away from it
                property bool _wallKeepCam: false
                property point _wallPtr: Qt.point(-1, -1)   // the pointer at the last pick

                // The card under the pointer (p, in mainLayout) becomes the
                // current one. Only a real move counts: cards gliding under a
                // still pointer (after a key) report a hover too.
                function wallHover(index, p) {
                    if (!pointerPicks || flippedIndex >= 0 || index === currentIndex) return
                    if (Math.abs(p.x - _wallPtr.x) < 1 && Math.abs(p.y - _wallPtr.y) < 1) return
                    _wallPtr = p
                    _userHasScrolled = true
                    _wallKeepCam = true
                    currentIndex = index
                    updateCards()
                }

                function _wallAspect(i) {
                    var e = wallpaperModel.get(i)
                    return e && e.w > 0 && e.h > 0 ? e.w / e.h : wall.aspect
                }

                // [x, y, w, h] per visible position, from the top-left of the grid
                function _wallPlacements(vis, g, variant) {
                    var n = vis.length, out = new Array(n)
                    var cellW = g.tw + g.gap, cellH = g.th + g.gap
                    var k
                    if (variant === "masonry") {
                        var bottoms = []
                        for (var c = 0; c < g.cols; c++) bottoms.push(0)
                        for (k = 0; k < n; k++) {
                            var col = 0
                            for (var b = 1; b < g.cols; b++) if (bottoms[b] < bottoms[col]) col = b
                            var hgt = Math.max(g.th * 0.55, Math.min(g.th * 1.8, g.tw / Math.max(0.15, _wallAspect(vis[k]))))
                            out[k] = [col * cellW, bottoms[col], g.tw, hgt]
                            bottoms[col] += hgt + g.gap
                        }
                    } else if (variant === "justified") {
                        var y = 0
                        for (var start = 0; start < n; start += g.cols) {
                            var end = Math.min(start + g.cols, n), sum = 0, asp = []
                            for (k = start; k < end; k++) {
                                var a = Math.max(0.45, Math.min(2.5, _wallAspect(vis[k])))
                                asp.push(a); sum += a
                            }
                            var rowH = Math.max(g.th * 0.58, Math.min(g.th * 1.5,
                                (g.totalW - g.gap * (asp.length - 1)) / Math.max(0.1, sum)))
                            var x = 0
                            for (k = start; k < end; k++) {
                                var wdt = asp[k - start] * rowH
                                out[k] = [x, y, wdt, rowH]
                                x += wdt + g.gap
                            }
                            y += rowH + g.gap
                        }
                    } else if (variant === "editorial" && g.cols > 1) {
                        // Blocks two rows tall: a hero and two rows of small
                        // cards beside it, the hero swapping sides each block
                        var sideCols = Math.max(1, g.cols - 2)
                        var per = 1 + sideCols * 2
                        var blockH = g.th * 2 + g.gap
                        var heroW = g.totalW * Math.max(0.35, Math.min(0.72, 2 / g.cols + 0.16 * wall.stagger))
                        var sideW = g.totalW - heroW - g.gap
                        var smallW = (sideW - g.gap * (sideCols - 1)) / sideCols
                        var smallH = (blockH - g.gap) / 2
                        for (k = 0; k < n; k++) {
                            var blk = Math.floor(k / per), step = k % per
                            var by = blk * (blockH + g.gap)
                            var heroRight = blk % 2 === 1
                            if (step === 0) {
                                out[k] = [heroRight ? sideW + g.gap : 0, by, heroW, blockH]
                            } else {
                                var slot = step - 1
                                out[k] = [(heroRight ? 0 : heroW + g.gap) + (slot % sideCols) * (smallW + g.gap),
                                          by + Math.floor(slot / sideCols) * (smallH + g.gap), smallW, smallH]
                            }
                        }
                    } else {
                        // uniform, brick, cylinder: odd rows of the brick shift half a cell
                        // (both ways by a quarter, so the wall stays centred)
                        var shift = variant === "brick" ? cellW * wall.stagger / 2 : 0
                        for (k = 0; k < n; k++) {
                            var row = Math.floor(k / g.cols)
                            out[k] = [(k % g.cols) * cellW + (row % 2 ? shift : -shift), row * cellH, g.tw, g.th]
                        }
                    }
                    // skwd's flow wave, scatter and scale variance, per position
                    var S = WallpaperState.wallStage
                    var span = g.th * wall.rows + g.gap * (wall.rows - 1)
                    var vari = S.variance / 100
                    for (k = 0; k < n; k++) {
                        var o = out[k]
                        if (S.flowWave !== 0)
                            o[0] += Math.sin((o[1] + o[3] / 2) / span * 2 * Math.PI * S.flowFreq) * S.flowWave
                        if (S.scatter > 0) {
                            o[0] += _hash(k, 0xc2b2ae35) * S.scatter
                            o[1] += _hash(k, 0x27d4eb2f) * S.scatter
                        }
                        if (vari > 0) {
                            var f = Math.max(0.3, Math.min(2, 1 + _hash(k, 0x165667b1) * vari))
                            o[0] += o[2] * (1 - f) / 2
                            o[1] += o[3] * (1 - f) / 2
                            o[2] *= f
                            o[3] *= f
                        }
                    }
                    return out
                }

                // skwd's signed_hash: a steady -1..1 per index and salt
                function _hash(i, salt) {
                    var v = (i + salt) >>> 0
                    v = (v ^ (v >>> 16)) >>> 0
                    v = Math.imul(v, 0x7feb352d) >>> 0
                    v = (v ^ (v >>> 15)) >>> 0
                    v = Math.imul(v, 0x846ca68b) >>> 0
                    v = (v ^ (v >>> 16)) >>> 0
                    return v / 4294967295 * 2 - 1
                }

                // Nothing that moves the wall as a whole is set
                readonly property bool _stageFlat: {
                    var S = WallpaperState.wallStage
                    return S.scale === 100 && S.offsetX === 0 && S.offsetY === 0 && S.rotation === 0
                        && S.perspective === 0 && S.shearX === 0 && S.shearY === 0
                }

                // skwd's StageParams.transform of a card centre about the
                // band's middle; the screen is the viewport. S: the stage,
                // the Wall's if none. Returns [x, y, scale].
                function _stageAt(x, y, S) {
                    S = S || WallpaperState.wallStage
                    var vw = width, vh = parent.height
                    var sc = S.scale / 100
                    var lx = (x - width / 2) * sc, ly = (y - height / 2) * sc
                    var sx = lx + S.shearX / 100 * ly, sy = ly + S.shearY / 100 * lx
                    var r = S.rotation * Math.PI / 180, cs = Math.cos(r), sn = Math.sin(r)
                    var rx = sx * cs - sy * sn, ry = sx * sn + sy * cs
                    var da = S.depthAngle * Math.PI / 180
                    var depth = Math.max(0.35, Math.min(2, 1 + S.perspective / 100
                                * (rx * Math.sin(da) + ry * Math.cos(da)) / Math.max(1, vh / 2)))
                    return [width / 2 + S.offsetX / 100 * vw / 2 + rx * depth,
                            height / 2 + S.offsetY / 100 * vh / 2 + ry, sc * depth]
                }

                function layoutWall() {
                    var vis = _visibleIndices()
                    var n = vis.length
                    if (n === 0) return
                    var pos = {}
                    for (var q = 0; q < n; q++) pos[vis[q]] = q
                    var cur = pos[currentIndex]
                    var gap = wall.gap
                    var th = (height - gap * (wall.rows - 1)) / wall.rows
                    var tw = th * wall.aspect
                    var cols = Math.max(1, Math.floor((width * wall.fill + gap) / (tw + gap)))
                    var g = { tw: tw, th: th, gap: gap, cols: cols, totalW: cols * tw + (cols - 1) * gap }
                    var P = _wallPlacements(vis, g, WallpaperState.wallVariant)
                    _wallLast = { vis: vis, pos: pos, P: P, rowH: th + gap }
                    _pickRects = []
                    var contentH = 0
                    for (var j = 0; j < n; j++) contentH = Math.max(contentH, P[j][1] + P[j][3])
                    var p0 = P[cur]
                    var cam = Math.max(0, Math.min(Math.max(0, contentH - height),
                                                   _wallKeepCam ? _wallCam : p0[1] + p0[3] / 2 - height / 2))
                    if (!_wallKeepCam) _wallPtr = pointer.point.position
                    _wallKeepCam = false
                    _wallCam = cam
                    var left = (width - g.totalW) / 2
                    var flipped = flippedIndex >= 0 && pos[flippedIndex] !== undefined ? flippedIndex : -1
                    var y0 = carousel.y                 // the band's top on the screen

                    for (var i = 0; i < repeater.count; i++) {
                        var item = repeater.itemAt(i)
                        if (!item) continue
                        var p = pos[i]
                        if (p === undefined) { _park(item, 9999); continue }
                        var d = Math.abs(p - cur)
                        var c = P[p]
                        var x = left + c[0], y = c[1] - cam, w = c[2], h = c[3]
                        if (WallpaperState.wallVariant === "cylinder") {
                            // skwd's cylinder_transform: columns wrap round a
                            // drum, the far ones closer together and smaller
                            var lx = x + w / 2 - width / 2
                            var ang = Math.max(-1.35, Math.min(1.35, lx / wall.radius))
                            var cx = lx + (Math.sin(ang) * wall.radius - lx) * wall.bend
                            var sc = Math.max(0.35, Math.min(2, 1 - wall.bend * (1 - Math.cos(ang))))
                            x = width / 2 + cx - w * sc / 2
                            y += h * (1 - sc) / 2
                            w *= sc
                            h *= sc
                        }
                        if (!_stageFlat) {
                            var t = _stageAt(x + w / 2, y + h / 2)
                            w *= t[2]
                            h *= t[2]
                            x = t[0] - w / 2
                            y = t[1] - h / 2
                        }
                        if (i === flipped) {
                            // Forward and big enough for its back
                            h = height * 0.96
                            w = Math.min(width * 0.42, h * 1.25)
                            x = (width - w) / 2
                            y = (height - h) / 2
                        } else if (_stageFlat ? (y + h < -th || y > height + th)
                                            : (y + h < -y0 || y > parent.height - y0 || x + w < 0 || x > width)) {
                            _park(item, d)
                            continue
                        }
                        item.flat = true
                        item.distFromCurrent = d
                        item.isPreload = false
                        if (item.opacity < 0.5) item.opacity = 1
                        item.cardOpacity = 1
                        item.parallaxEnabled = false
                        _wallPlace(item, x, y, w, h)
                        _pickRects.push([i, x, y, w, h])
                    }
                }

                // Like _place, with y; a card coming out of the park lands
                // where it belongs instead of flying in from its old spot
                function _wallPlace(item, x, y, w, h) {
                    var cy = y + h / 2 - item.height / 2       // the card is centred in its 460 px item
                    if (item.cardWidth === 0) {
                        item.animEnabled = false
                        item.cardWidth = w
                        item.cardHeight = h
                        item.x = x
                        item.y = cy
                        item.animEnabled = true
                    } else {
                        item.cardWidth = w
                        item.cardHeight = h
                        item.x = x
                        item.y = cy
                    }
                }

                // Shift+Up/Down: the nearest card a row up or down
                function wallStep(dir) {
                    var L = _wallLast
                    if (!L || L.pos[currentIndex] === undefined) return
                    var c = L.P[L.pos[currentIndex]]
                    var cx = c[0] + c[2] / 2, cy = c[1] + c[3] / 2
                    var best = -1, bestScore = Infinity
                    for (var k = 0; k < L.vis.length; k++) {
                        var o = L.P[k]
                        var oy = o[1] + o[3] / 2
                        if (dir > 0 ? oy <= cy + 1 : oy >= cy - 1) continue
                        var score = Math.abs(oy - (cy + dir * L.rowH)) * 2 + Math.abs(o[0] + o[2] / 2 - cx)
                        if (score < bestScore) { bestScore = score; best = k }
                    }
                    if (best < 0) return
                    _userHasScrolled = true
                    currentIndex = L.vis[best]
                    updateCards()
                }

                // ── Geometric (skwd-wall Hex: shapes in columns) ──
                // Shapes (WallpaperState.hexShape) fill columns top to bottom;
                // the columns scroll sideways and follow a curve
                // (WallpaperState.hexCurve). Off the curve's band the columns
                // fade, as in skwd. Every shape is sized to the hexagons'
                // height, and the band is the hexagons' width. Sizes, curve,
                // deforms and stage: WallpaperState.hexStage.

                // Where the flat grid's point (x, y) of the card at position
                // idx goes, as skwd's chain: the curve's bend (hex_offsets,
                // here along x instead of per column), HexParams.deform
                // (orbit: the plane wrapped round a ring below, or above when
                // negative, the cylinder curve being a full one; twist;
                // scatter) and the stage. Unlike skwd the rows keep their
                // order on the ring.
                function _hexMap(x, y, g, idx) {
                    var nrm = (x - g.cx) / Math.max(1, g.cx)
                    var ph = nrm * Math.PI * g.freq
                    y += (g.curve === "arc" ? -nrm * nrm * g.r
                        : g.curve === "wave" ? Math.sin(ph) * g.r
                        : g.curve === "s" ? nrm * nrm * nrm * g.r : 0) * g.strength
                    var lx = x - g.cx, ly = y - g.cy
                    var mix = Math.min(1, Math.abs(g.orbit))
                    if (mix > 0) {
                        var sg = g.orbit < 0 ? -1 : 1
                        var a = lx / g.R
                        var ring = Math.max(g.R - sg * ly, g.R * 0.08)
                        lx += (Math.sin(a) * ring - lx) * mix
                        ly += (sg * (g.R - Math.cos(a) * ring) - ly) * mix
                    }
                    if (g.twist !== 0) {
                        var t = g.twist * Math.PI / 180 * Math.sqrt(lx * lx + ly * ly) / g.R
                        var ct = Math.cos(t), st = Math.sin(t)
                        var tx = lx * ct - ly * st
                        ly = lx * st + ly * ct
                        lx = tx
                    }
                    if (g.scatter > 0) {
                        lx += _hash(idx, 0x4f1bbcdd) * g.scatter
                        ly += _hash(idx, 0x9e3779b9) * g.scatter
                    }
                    if (g.flatStage) return [g.cx + lx, g.cy + ly]
                    var s = _stageAt(g.cx + lx, g.cy + ly, g.S)
                    return [s[0], s[1]]
                }
                property real _hexCam: 0            // px along the columns, at the screen's centre
                property var _hexLast: null         // last layout's sizes, for wheel and keys

                function layoutHex() {
                    var vis = _visibleIndices()
                    var n = vis.length
                    if (n === 0) return
                    var pos = {}
                    for (var q = 0; q < n; q++) pos[vis[q]] = q
                    var cur = pos[currentIndex]
                    var H = WallpaperState.hexStage, rows = Math.max(1, Math.round(H.rows))
                    var shape = WallpaperState.hexShape
                    var curve = WallpaperState.hexCurve
                    var asp = H.aspect / 100, stagger = H.stagger / 100
                    // skwd's sizes per shape (item_half_w/h, step_x), with r
                    // set so that the columns are as tall as the hexagons'
                    var staggered = shape !== "triangle"
                    var k = 0.866 * (2 * (rows - 1) + 2 + (staggered ? 1 : 0))
                    if (shape === "diamond") k *= 2
                    var r = H.size * 0.866 * (2 * rows + 1) / k
                    var hexH = r * 1.73205
                    var ra = r * asp
                    var hw = shape === "rhombus" ? 2 * ra : ra
                    var hh = shape === "diamond" ? hexH : hexH / 2
                    var stepX = (shape === "hexagon" ? 1.5 * ra : shape === "triangle" ? ra : hw) + H.gapX
                    var stepY = hh * 2 + H.gapY
                    var tail = staggered ? stepY * stagger : 0
                    var contentH = (rows - 1) * stepY + hh * 2 + Math.abs(tail)
                    var lastCol = Math.ceil(n / rows) - 1
                    var cx = width / 2, cy = height / 2
                    var S = WallpaperState.hexStage
                    var flatStage = S.scale === 100 && S.offsetX === 0 && S.offsetY === 0 && S.rotation === 0
                                 && S.perspective === 0 && S.shearX === 0 && S.shearY === 0
                    var R = Math.max(1, H.orbitRadius)
                    var g = { cx: cx, cy: cy, r: r, curve: curve, strength: H.strength, freq: H.freq,
                              orbit: curve === "cylinder" ? Math.max(-1, Math.min(1, H.strength)) : H.orbit / 100,
                              R: R, twist: H.twist, scatter: H.scatter, S: S, flatStage: flatStage }
                    // The curve's band: cols hexagon columns in the middle
                    var fade = Math.max(0, (width - ((H.cols - 1) * (1.5 * H.size * asp + H.gapX) + 2 * H.size * asp)) / 2)
                    var left = fade, right = width - fade
                    var cam = _wallKeepCam ? _hexCam : Math.floor(cur / rows) * stepX + hw
                    cam = Math.max(Math.min(hw, lastCol * stepX + hw), Math.min(cam, Math.max(hw, lastCol * stepX + hw)))
                    if (!_wallKeepCam) _wallPtr = pointer.point.position
                    _wallKeepCam = false
                    _hexCam = cam
                    _hexLast = { vis: vis, pos: pos, rows: rows, stepX: stepX }
                    _pickRects = []
                    var flipped = flippedIndex >= 0 && pos[flippedIndex] !== undefined ? flippedIndex : -1
                    // Columns worth mapping: a shrunk stage brings far ones in,
                    // an orbit wraps them round (skwd's orbit_window)
                    var reach = (width / 2 + stepX * 2) * 1.5 / Math.max(0.25, S.scale / 100)
                    if (curve !== "cylinder" && g.orbit !== 0) reach = Math.min(reach, Math.max(R * Math.PI * 1.25, width * 1.75))
                    var lens = H.lens / 100, lensR = Math.max(1, H.lensRadius)
                    var lc = flatStage ? [cx, cy] : _stageAt(cx, cy, S)
                    var y0 = carousel.y                 // the band's top on the screen
                    var guard = 2 * (hw + hh)

                    for (var i = 0; i < repeater.count; i++) {
                        var item = repeater.itemAt(i)
                        if (!item) continue
                        var p = pos[i]
                        if (p === undefined) { _park(item, 9999); continue }
                        var d = Math.abs(p - cur)
                        var col = Math.floor(p / rows), row = p % rows
                        var x0 = cx - cam + col * stepX + hw         // the column's centre on screen
                        var x, y, w, h, L = [1, 0, 0, 1], sc = 1
                        if (i === flipped) {
                            // Forward, the same shape, big enough for its back
                            var hb = Math.min(shape === "hexagon" ? 700 : 840, parent.height * 0.9)
                            h = hb
                            w = hb * (shape === "hexagon" ? 2 / 1.73205 : 1.19)
                            x = (width - w) / 2
                            y = (height - h) / 2
                        } else {
                            if (Math.abs(x0 - cx) > reach) { _park(item, d); continue }
                            // skwd's hex_scale cut: gone a column past the band's
                            // edges (a flat curve keeps all). It fades instead of
                            // shrinking, so that neighbours keep meeting edge to edge.
                            var xs = _hexMap(x0, cy, g, col * rows)[0]
                            var over = Math.max(0, left - xs, xs - right)
                            var cut = Math.max(0, Math.min(1, 1 - over / (stepX * 1.2)))
                            sc = curve === "flat" ? 1 : cut * cut
                            if (sc <= 0.01) { _park(item, d); continue }
                            var yc = cy - contentH / 2 + row * stepY + hh + (tail < 0 ? -tail : 0)
                                   + (staggered && col % 2 ? tail : 0)
                            // The card goes where its centre goes, turned and
                            // stretched like the plane there (the map's
                            // derivative), so that its edges follow the curve
                            var c0 = _hexMap(x0, yc, g, p), ex = _hexMap(x0 + 2, yc, g, p), ey = _hexMap(x0, yc + 2, g, p)
                            L = [(ex[0] - c0[0]) / 2, (ey[0] - c0[0]) / 2, (ex[1] - c0[1]) / 2, (ey[1] - c0[1]) / 2]
                            if (lens !== 0) {
                                // skwd's lens: bigger (or smaller) round the stage's centre
                                var dl = Math.sqrt((c0[0] - lc[0]) * (c0[0] - lc[0]) + (c0[1] - lc[1]) * (c0[1] - lc[1]))
                                var lt = Math.max(0, Math.min(1, 1 - dl / lensR))
                                var ls = Math.max(0.15, 1 + lens * lt * lt * (3 - 2 * lt))
                                L = [L[0] * ls, L[1] * ls, L[2] * ls, L[3] * ls]
                            }
                            w = 2 * hw
                            h = 2 * hh
                            x = c0[0] - w / 2
                            y = c0[1] - h / 2
                            if (c0[0] < -guard || c0[0] > width + guard
                                    || c0[1] < -y0 - guard || c0[1] > parent.height - y0 + guard) { _park(item, d); continue }
                        }
                        item.flat = true
                        item.polyShape = shape !== "triangle" ? shape
                                       : (row + col) % 2 ? "triangle-down" : "triangle-up"
                        item.wa = L[0]; item.wb = L[1]; item.wc = L[2]; item.wd = L[3]
                        item.distFromCurrent = d
                        item.isPreload = false
                        if (item.opacity < 0.5) item.opacity = 1
                        item.cardOpacity = i === flipped ? 1 : Math.min(1, sc)
                        item.parallaxEnabled = false
                        _wallPlace(item, x, y, w, h)
                        _pickRects.push([i, x, y, w, h].concat(L))
                    }
                }

                // WASD: up/down the column (no wrap), sideways a column on the same row
                function hexStep(dcol, drow) {
                    var L = _hexLast
                    if (!L || L.pos[currentIndex] === undefined) return
                    var p = L.pos[currentIndex], rows = L.rows
                    var col = Math.floor(p / rows) + dcol, row = p % rows + drow
                    if (row < 0 || row >= rows || col < 0) return
                    var np = Math.min(col * rows + row, L.vis.length - 1)
                    if (np === p || Math.floor(np / rows) < col) return     // past the end
                    _userHasScrolled = true
                    currentIndex = L.vis[np]
                    updateCards()
                }

                // ── Collection (skwd-wall Collection: a tilted stack) ──
                // Two levels. The shelf: one pile per group (ALL, FAVORITES,
                // UNSORTED, HIDDEN, then every playlist), drawn by colShelfView
                // from thumbnails while the cards stay parked. An open pile:
                // its cards in skwd's tilted stack (view_collection); the wheel,
                // W/S or the arrows walk it, a click lifts a card out big (a
                // second click or Esc puts it back), Esc goes back to the shelf.
                readonly property bool collectionMode: WallpaperState.layoutMode === "collection"
                readonly property bool collectionShelf: collectionMode && _colPile === ""
                property string _colPile: ""        // the open pile's id, "" on the shelf
                property string _colPileLabel: ""
                property int _colShelfIdx: 0
                property bool _colOpen: false       // the current card lifted out of the stack
                property var colShelf: []           // [{ id, label, kind, count, thumbs, playing }]
                property var _colLast: []           // the open pile's cards, in order
                property bool _colHiddenWas: false
                property real _colWheelAcc: 0

                function _colGroups() {
                    var g = [{ id: "all",    label: "ALL",       kind: "fixed" },
                             { id: "fav",    label: "FAVORITES", kind: "fixed" },
                             { id: "loose",  label: "UNSORTED",  kind: "fixed" },
                             { id: "hidden", label: "HIDDEN",    kind: "fixed" }]
                    var names = PlaylistState.playlistNames
                    for (var i = 0; i < names.length; i++)
                        g.push({ id: "pl:" + names[i], label: names[i].toUpperCase(), kind: "playlist", name: names[i] })
                    return g
                }

                // A group's cards that pass the filters: a playlist in its own
                // order, the others in the catalog's. HIDDEN takes the hidden
                // ones whatever the hidden chip says.
                function _colMembers(gr) {
                    var out = [], i, c
                    if (gr.kind === "playlist") {
                        var at = {}, seen = {}
                        for (i = 0; i < repeater.count; i++) { c = repeater.itemAt(i); if (c) at[c.path] = i }
                        var ents = PlaylistState._allData[gr.name] || []
                        for (var k = 0; k < ents.length; k++) {
                            var j = at[ents[k].path]
                            if (j === undefined || seen[j] || !repeater.itemAt(j).isVisible) continue
                            seen[j] = true
                            out.push(j)
                        }
                        return out
                    }
                    var inPl = null
                    if (gr.id === "loose") {
                        inPl = {}
                        var all = PlaylistState._allData
                        for (var n in all) for (var e = 0; e < all[n].length; e++) inPl[all[n][e].path] = true
                    }
                    for (i = 0; i < repeater.count; i++) {
                        c = repeater.itemAt(i)
                        if (!c) continue
                        if (gr.id === "hidden" ? root.hidden[c.path] !== true : !c.isVisible) continue
                        if (gr.id === "fav" && root.favorites[c.path] !== true) continue
                        if (inPl && inPl[c.path]) continue
                        out.push(i)
                    }
                    return out
                }

                function layoutCollection() {
                    var groups = _colGroups()
                    if (_colPile === "") {
                        var shelf = []
                        for (var q = 0; q < groups.length; q++) {
                            var gq = groups[q], m = _colMembers(gq)
                            shelf.push({ id: gq.id, label: gq.label, kind: gq.kind, count: m.length,
                                         thumbs: m.slice(0, 4).map(ix => repeater.itemAt(ix).thumb),
                                         playing: gq.kind === "playlist" && PlaylistState.isPlaying
                                                  && PlaylistState.playingName === gq.name })
                        }
                        colShelf = shelf
                        _colShelfIdx = Math.max(0, Math.min(_colShelfIdx, shelf.length - 1))
                        for (var z = 0; z < repeater.count; z++) {
                            var pz = repeater.itemAt(z)
                            if (pz) _park(pz, 9999)
                        }
                        return
                    }
                    var gr = null
                    for (var t = 0; t < groups.length; t++) if (groups[t].id === _colPile) gr = groups[t]
                    if (!gr) { _colLeave(); layoutCollection(); return }    // the playlist went
                    var vis = _colMembers(gr)
                    _colLast = vis
                    visibleCount = vis.length
                    var pos = {}
                    for (var k = 0; k < vis.length; k++) pos[vis[k]] = k
                    if (vis.length > 0 && pos[currentIndex] === undefined) currentIndex = vis[0]
                    var cur = vis.length > 0 ? pos[currentIndex] : 0
                    // skwd's collection_quad, on the whole screen, but in a crate
                    // seen from above (StackMath.js); y0 is the band's top
                    var P = WallpaperState.colStage
                    var vh = parent.height, y0 = carousel.y, cx = width / 2
                    var size = Math.max(1, Math.min(vh * P.size / 100, width * 0.64))
                    var radius = (Math.max(1, Math.round(P.count)) - 1) / 2
                    var last = vis.length - 1
                    var center = Math.max(Math.min(radius, last / 2), Math.min(cur, Math.max(last - radius, last / 2)))
                    var flipped = flippedIndex >= 0 && pos[flippedIndex] !== undefined ? flippedIndex : -1
                    var open = _colOpen || flipped >= 0
                    var cam = SM.camera(P.pitch, size * 2.0)
                    var gap = size * P.spacing / 100 * 1.6
                    // The crate fits between the filter bar and the screen's
                    // bottom; with a card lifted the rest waits small below
                    // the info bar
                    var top = filterBar.mapToItem(parent, 0, filterBar.height).y + 40
                    var bot = infoBar.mapToItem(parent, 0, 0).y - 16
                    var jobs = [], big = [], small = []

                    for (var i = 0; i < repeater.count; i++) {
                        var item = repeater.itemAt(i)
                        if (!item) continue
                        var p = pos[i]
                        if (p === undefined) { _park(item, 9999); continue }
                        var dist = p - center
                        // Past the window's ends the cards fall: forward at the
                        // front, back at the back; one more slot each side
                        // waits fallen, to rise when it comes in
                        if (Math.abs(dist) > radius + 2) { _park(item, Math.abs(p - cur)); continue }
                        var fall = Math.max(0, Math.min(1, Math.abs(dist) - radius)) * (dist < 0 ? -1 : 1)
                        var lifted = open && (i === currentIndex || i === flipped)
                        var j = { item: item, i: i, p: p, dist: dist, fall: fall, lifted: lifted }
                        if (lifted) {
                            // Square to the eye: skwd's 76 % of the width at most
                            // in its own aspect, between the bars; a turned one
                            // big enough for its back
                            if (i === flipped) {
                                j.h = Math.min(bot - top, 640)
                                j.w = Math.min(width * 0.42, j.h * 1.25)
                            } else {
                                var en = wallpaperModel.get(i)
                                var asp = en && en.w > 0 && en.h > 0 ? Math.max(0.5, Math.min(2.4, en.w / en.h)) : 16 / 9
                                j.h = Math.min((width * 0.76) / asp, bot - top)
                                j.w = j.h * asp
                            }
                            var lx = cx - j.w / 2, ly = (top + bot) / 2 - j.h / 2 - y0
                            j.q = [[lx, ly], [lx + j.w, ly], [lx + j.w, ly + j.h], [lx, ly + j.h]]
                        } else {
                            var sz = open ? size * 0.43 : size
                            // While walking the stack the current card rises and leans,
                            // left and right in turn
                            var pick = !open && i === currentIndex
                            j.lift = pick ? sz * 0.42 : 0
                            j.roll = pick ? (p % 2 ? 5 : -5) : 0
                            j.q = SM.slot(open ? SM.camera(P.pitch, sz * 2.0) : cam, sz, P.lean, dist,
                                          open ? sz * 0.18 : gap, sz * 0.035, j.lift, j.roll).quad
                            j.w = j.h = sz
                        }
                        jobs.push(j)
                    }
                    // Fitted on the full window of slots, so that the crate
                    // keeps still while walking it and at its ends
                    var scam = SM.camera(P.pitch, size * 0.43 * 2.0)
                    for (var dd = -radius; dd <= radius; dd++) {
                        var b1 = SM.slot(cam, size, P.lean, dd, gap, size * 0.035)
                        var s1 = SM.slot(scam, size * 0.43, P.lean, dd, size * 0.43 * 0.18, size * 0.43 * 0.035)
                        big.push(b1.quad, b1.edge)
                        small.push(s1.quad, s1.edge)
                    }
                    var ib = infoBar.mapToItem(parent, 0, infoBar.height).y
                    var fb = SM.fit(big, 40, top - y0, width - 40, vh - 16 - y0)
                    var fs = SM.fit(small, 40, ib + 10 - y0, width - 40, vh - 8 - y0)

                    // The crates the cards take their poses in (StackMath.slot's
                    // arguments and the fit); key tells a change of crate
                    function crateOf(sz, g, F) {
                        return { key: [P.pitch, sz, P.lean, g, F.k, F.tx, F.ty].map(v => Math.round(v * 100)).join(","),
                                 pitch: P.pitch, f: sz * 2.0, s: sz, lean: P.lean, gap: g, t: sz * 0.035, F: F }
                    }
                    var bigCrate = crateOf(size, gap, fb)
                    var smallCrate = crateOf(size * 0.43, size * 0.43 * 0.18, fs)

                    for (var t2 = 0; t2 < jobs.length; t2++) {
                        var J = jobs[t2], it2 = J.item
                        if (!J.lifted) {
                            var F = open ? fs : fb
                            J.q = SM.place(F, J.q)
                            J.w = J.h = J.w * F.k
                        }
                        it2.flat = true
                        it2.stackZ = J.lifted ? 1000 : 500 + J.dist * 10
                        it2.shade = J.lifted ? 0 : Math.max(0, Math.min(0.5, -J.dist * 0.07))
                        it2.shadeLow = J.lifted || J.p === last || J.dist >= radius ? 0 : 0.55
                        it2.distFromCurrent = Math.abs(J.p - cur)
                        it2.isPreload = false
                        if (it2.opacity < 0.5) it2.opacity = 1
                        it2.cardOpacity = 1
                        it2.parallaxEnabled = false
                        var fresh = it2.cardWidth === 0 || !it2.quadOn
                        _wallPlace(it2, (J.q[0][0] + J.q[2][0]) / 2 - J.w / 2, (J.q[0][1] + J.q[2][1]) / 2 - J.h / 2, J.w, J.h)
                        if (J.lifted) it2.setQuad(J.q, !fresh)
                        else it2.setPose(open ? smallCrate : bigCrate, J.dist, J.lift, J.roll, J.fall, !fresh)
                    }
                }

                // Leaves the open pile (HIDDEN gives the hidden chip back)
                function _colLeave() {
                    if (_colPile === "hidden") filterBar.hiddenShown = _colHiddenWas
                    _colPile = ""
                    _colOpen = false
                    _colLast = []
                }
                function openPile() {
                    var sh = colShelf[_colShelfIdx]
                    if (!sh) return
                    if (sh.id === "hidden") {
                        _colHiddenWas = filterBar.hiddenShown
                        filterBar.hiddenShown = true
                    }
                    _colPile = sh.id
                    _colPileLabel = sh.label
                    _colOpen = false
                    _userHasScrolled = true
                    updateCards()
                }
                function closePile() {
                    closeFlip()
                    _colLeave()
                    updateCards()
                }
                function shelfStep(d) {
                    _colShelfIdx = Math.max(0, Math.min(colShelf.length - 1, _colShelfIdx + d))
                }
                // Up or down the open pile (no wrap); the lifted card goes back
                function collectionStep(d) {
                    if (collectionShelf) { shelfStep(d); return }
                    var p = _colLast.indexOf(currentIndex)
                    var np = Math.max(0, Math.min(_colLast.length - 1, p + d))
                    if (p < 0 || np === p) return
                    _colOpen = false
                    _userHasScrolled = true
                    currentIndex = _colLast[np]
                    updateCards()
                }
                function collectionWheel(dy) {
                    _colWheelAcc += dy
                    while (_colWheelAcc >= 120)  { _colWheelAcc -= 120; collectionStep(-1) }
                    while (_colWheelAcc <= -120) { _colWheelAcc += 120; collectionStep(1) }
                }
                // skwd's select_collection: a click lifts the card out, a
                // second one on it puts it back
                function collectionClick(idx) {
                    var it = repeater.itemAt(idx)
                    if (idx === currentIndex && _colOpen) {
                        _colOpen = false
                        if (it) it.stopPirouette()
                    } else {
                        _userHasScrolled = true
                        currentIndex = idx
                        _colOpen = true
                        if (it) it.pirouette()      // turns once on its way to the front
                    }
                    updateCards()
                }

                function updateCardsFast() {
                    if (_customLayout()) return
                    var count = repeater.count
                    if (count === 0) return

                    // Build visible indices
                    var vis = []
                    for (var i = 0; i < count; i++) {
                        var it = repeater.itemAt(i)
                        if (it && it.isVisible) vis.push(i)
                    }
                    visibleCount = vis.length
                    if (vis.length === 0) return

                    // Snap currentIndex
                    if (vis.indexOf(currentIndex) === -1) {
                        var best = vis[0]
                        for (var j = 1; j < vis.length; j++) {
                            if (Math.abs(vis[j] - currentIndex) < Math.abs(best - currentIndex))
                                best = vis[j]
                        }
                        currentIndex = best
                    }

                    var sp = 3
                    var cardW = 120
                    var cardH = Math.min(220, cardW * 2.2)
                    var curVis = vis.indexOf(currentIndex)
                    var visCount = vis.length

                    // Center current visible card
                    var centerX = width / 2 + 40

                    for (var i = 0; i < count; i++) {
                        var item = repeater.itemAt(i)
                        if (!item) continue

                        var visIdx = vis.indexOf(i)
                        if (visIdx === -1) {
                            item.distFromCurrent = 9999
                            item.cardWidth = 0
                            item.cardHeight = 0
                            item.x = centerX
                            item.isPreload = false
                            continue
                        }

                        // Circular offset: shortest path around the ring
                        var rightDist = (visIdx - curVis + visCount) % visCount
                        var leftDist = (curVis - visIdx + visCount) % visCount
                        var offset = rightDist <= leftDist ? rightDist : -leftDist

                        var circDist = Math.min(rightDist, leftDist)
                        if (circDist > 10) {
                            // Preload-only: image source is gated by
                            // distFromCurrent in WallpaperCard. Assign the
                            // real distance (without positioning) so the
                            // wallpaper loads in the background and the card
                            // is ready when scrolled into view.
                            if (circDist <= carousel.preloadRange) {
                                item.distFromCurrent = circDist
                            } else {
                                item.distFromCurrent = 9999
                            }
                            item.cardWidth = 0
                            item.cardHeight = 0
                            item.x = centerX
                            item.isPreload = false
                            continue
                        }
                        item.distFromCurrent = circDist
                        item.isPreload = (circDist > 7)
                        if (item.opacity < 0.5) item.opacity = 1
                        item.cardWidth = cardW
                        item.cardHeight = cardH
                        item.x = centerX - cardW / 2 + offset * (cardW + sp)
                    }
                }

                // ── Imperative card update ──────────────────────
                function updateCards() {
                    if (_customLayout()) return
                    if (fastMode) {
                        updateCardsFast()
                        return
                    }
                    
                    var count = repeater.count
                    if (count === 0) return

                    // Build visible indices list
                    var vis = []
                    for (var i = 0; i < count; i++) {
                        var it = repeater.itemAt(i)
                        if (it && it.isVisible) vis.push(i)
                    }
                    visibleCount = vis.length
                    if (vis.length === 0) return

                    // Snap currentIndex to nearest visible if needed
                    if (vis.indexOf(currentIndex) === -1) {
                        var best = vis[0]
                        for (var j = 1; j < vis.length; j++) {
                            if (Math.abs(vis[j] - currentIndex) < Math.abs(best - currentIndex))
                                best = vis[j]
                        }
                        currentIndex = best
                    }

                    var curVis = vis.indexOf(currentIndex)
                    var visCount = vis.length
                    var center = width / 2 + 40
                    var halfCount = Math.min(Math.floor(visCount / 2), 10)

                    // Calculate center X for each visible card
                    var centers = {}
                    var cardDists = {}

                    centers[vis[curVis]] = center
                    cardDists[vis[curVis]] = 0

                    // Walk right from current
                    var posRight = center
                    var posLeft = center

                    for (var d = 1; d <= halfCount; d++) {
                        // Right
                        var rIdx = (curVis + d) % visCount
                        var w1 = widthForDist(d - 1)
                        var w2 = widthForDist(d)
                        posRight += w1 / 2 + cardSpacing + w2 / 2
                        centers[vis[rIdx]] = posRight
                        cardDists[vis[rIdx]] = d

                        // Left (skip if same as right - even count, halfway point)
                        if (d < visCount - d) {
                            var lIdx = (curVis - d + visCount) % visCount
                            posLeft -= w1 / 2 + cardSpacing + w2 / 2
                            centers[vis[lIdx]] = posLeft
                            cardDists[vis[lIdx]] = d
                        }
                    }

                    // Preload walk: assign distFromCurrent (only) to cards
                    // beyond halfCount up to preloadRange. These cards stay
                    // invisible (cardWidth=0) but their image source is
                    // gated by _shouldLoadImage so they load in advance.
                    var preloadMax = Math.min(carousel.preloadRange, Math.floor(visCount / 2))
                    for (var pd = halfCount + 1; pd <= preloadMax; pd++) {
                        var prIdx = (curVis + pd) % visCount
                        if (!(vis[prIdx] in cardDists)) cardDists[vis[prIdx]] = pd
                        if (pd < visCount - pd) {
                            var plIdx = (curVis - pd + visCount) % visCount
                            if (!(vis[plIdx] in cardDists)) cardDists[vis[plIdx]] = pd
                        }
                    }

                    // Apply positions
                    for (var i = 0; i < count; i++) {
                        var item = repeater.itemAt(i)
                        if (!item) continue

                        if (!item.isVisible) {
                            item.distFromCurrent = 9999
                            item.cardWidth = 0
                            item.cardHeight = 0
                            item.x = center
                            item.isPreload = false
                            continue
                        }

                        // Preload-only: outside the visible window but within
                        // preloadRange. Set distance to trigger image load,
                        // but keep size 0 so the card isn't rendered.
                        if (!(i in centers)) {
                            if (i in cardDists) {
                                item.distFromCurrent = cardDists[i]
                            } else {
                                item.distFromCurrent = 9999
                            }
                            item.cardWidth = 0
                            item.cardHeight = 0
                            item.x = center
                            item.isPreload = false
                            continue
                        }

                        var dist = cardDists[i]
                        item.distFromCurrent = dist
                        item.isPreload = (dist > 7)
                        if (item.opacity < 0.5) item.opacity = 1
                        var w = widthForDist(dist)
                        var h = heightForDist(dist)
                        var newX = centers[i] - w / 2
                        
                        // Detect wrap-around: card jumping more than viewport width
                        var jump = Math.abs(newX - item.x)
                        if (jump > width) {
                            item.animEnabled = false
                            item.cardWidth = w
                            item.cardHeight = h
                            item.x = newX
                            item.animEnabled = true
                        } else {
                            item.cardWidth = w
                            item.cardHeight = h
                            item.x = newX
                        }
                    }
                }

                // ── Init: position without animation ────────────
                function initCards() {
                    var center = width / 2 + 40

                    // Start on the currently applie wallpaper
                    if (root.originalWallpaper !== "") {
                        for (var j = 0; j < repeater.count; j++) {
                            var e = wallpaperModel.get(j)
                            if (e && e.path === root.originalWallpaper) {
                                currentIndex = j
                                break
                            }
                        }
                    }

                    // Position ALL cards at center, invisible, no animation
                    for (var i = 0; i < repeater.count; i++) {
                        var item = repeater.itemAt(i)
                        if (!item) continue
                        item.animEnabled = false
                        item.cardWidth = 0
                        item.cardHeight = 0
                        item.x = center
                        item.opacity = 0
                        // Default to "far" — preload pass below assigns the
                        // real distance to cards within preloadRange so
                        // their image decode kicks off during the 200ms
                        // reveal delay rather than after updateCards().
                        item.distFromCurrent = 9999
                    }

                    // Show current card immediately at full size; a custom
                    // layout places every card itself
                    var curItem = _customLayout() ? null : repeater.itemAt(currentIndex)
                    if (curItem) {
                        curItem.cardWidth = widthForDist(0)
                        curItem.cardHeight = heightForDist(0)
                        curItem.x = center - widthForDist(0) / 2
                        curItem.opacity = 1
                        curItem.distFromCurrent = 0
                    }

                    // Pre-distance pass: build vis array and assign
                    // distFromCurrent to cards within preloadRange so their
                    // wallpapers start decoding NOW (before the 200ms
                    // revealTimer fires updateCards). Positioning is left
                    // to updateCards — this pass touches distance only.
                    var initVis = []
                    for (var ii = 0; ii < repeater.count; ii++) {
                        var it = repeater.itemAt(ii)
                        if (it && it.isVisible) initVis.push(ii)
                    }
                    var curInitVis = initVis.indexOf(currentIndex)
                    if (curInitVis !== -1 && initVis.length > 1) {
                        var preMax = Math.min(carousel.preloadRange,
                                              Math.floor(initVis.length / 2))
                        for (var pd = 1; pd <= preMax; pd++) {
                            var rIdx = (curInitVis + pd) % initVis.length
                            var rItem = repeater.itemAt(initVis[rIdx])
                            if (rItem) rItem.distFromCurrent = pd
                            if (pd < initVis.length - pd) {
                                var lIdx = (curInitVis - pd + initVis.length) % initVis.length
                                var lItem = repeater.itemAt(initVis[lIdx])
                                if (lItem) lItem.distFromCurrent = pd
                            }
                        }
                    }

                    // Schedule reveal
                    revealTimer.restart()
                    root.updateCurrentRes()
                    root.updateCurrentSize()
                }

                function refilterCards() {
                    // Reset to first visible card
                    for (var i = 0; i < repeater.count; i++) {
                        var item = repeater.itemAt(i)
                        if (item) item.animEnabled = false
                        if (item && item.isVisible) {
                            currentIndex = i
                            break
                        }
                    }
                    updateCards()
                    for (var i = 0; i < repeater.count; i++) {
                        var item = repeater.itemAt(i)
                        if (item) item.animEnabled = true
                    }
                }

                Timer {
                    id: initTimer
                    interval: 100
                    repeat: false
                    onTriggered: carousel.initCards()
                }

                Timer {
                    id: revealTimer
                    interval: 200
                    onTriggered: {
                        for (var i = 0; i < repeater.count; i++) {
                            var item = repeater.itemAt(i)
                            if (item) item.animEnabled = true
                        }
                        carousel.updateCards()
                        // Trigger glitch on each card
                        for (var i = 0; i < repeater.count; i++) {
                            var item = repeater.itemAt(i)
                            if (item && item.distFromCurrent <= 7) item.reveal()
                        }
                    }
                }

                Timer {
                    id: metaUpdateTimer
                    interval: 180
                    onTriggered: {
                        root.updateCurrentRes()
                        root.updateCurrentSize()
                    }
                }

                // ── React to filter changes ─────────────────────
                Timer {
                    id: filterUpdateTimer
                    interval: 0
                    onTriggered: carousel.refilterCards()
                }

                Connections {
                    target: WallpaperState
                    function onMacroFilterChanged() { filterUpdateTimer.restart() }
                    function onColorFilterChanged() { filterUpdateTimer.restart() }
                    function onSubFilterChanged()   { filterUpdateTimer.restart() }
                    function onPickerOpenChanged() {
                        if (WallpaperState.pickerOpen) carousel._handStop()    // deal the hand on open
                    }
                    function onLayoutModeChanged() {
                        if (carousel._colPile !== "") carousel._colLeave()
                        carousel._handStop()
                        carousel._resetLayoutProps()
                        carousel.updateCards()
                    }
                    function onWallVariantChanged() {
                        if (WallpaperState.layoutMode === "wall") carousel.updateCards()
                    }
                    function onHexCurveChanged() {
                        if (WallpaperState.layoutMode === "geometric") carousel.updateCards()
                    }
                    function onHexShapeChanged() {
                        if (WallpaperState.layoutMode === "geometric") carousel.updateCards()
                    }
                    function onWallStageChanged() {
                        if (WallpaperState.layoutMode === "wall") carousel.updateCards()
                    }
                    function onHexStageChanged() {
                        if (WallpaperState.layoutMode === "geometric") carousel.updateCards()
                    }
                    function onColStageChanged() {
                        if (carousel.collectionMode) carousel.updateCards()
                    }
                }

                // Collection's piles follow the playlists
                Connections {
                    target: PlaylistState
                    enabled: carousel.collectionMode
                    function on_AllDataChanged() { carousel.updateCards() }
                    function onPlaylistNamesChanged() { carousel.updateCards() }
                    function onIsPlayingChanged() { carousel.updateCards() }
                    function onPlayingNameChanged() { carousel.updateCards() }
                }

                Connections {
                    target: filterBar
                    function onFavoritesOnlyChanged() { filterUpdateTimer.restart() }
                    function onHiddenShownChanged() { filterUpdateTimer.restart() }
                    function onSearchFirstResult() {
                        carousel.searchFocused = true
                        carousel.selectedSearchIdx = 0
                        // Show first result in current card
                        if (filterBar.resultsModel.count > 0) {
                            var sr = filterBar.resultsModel.get(0)
                            if (sr) {
                                root.updateSearchPreview(sr.thumbPath, sr.fullUrl)
                                carousel.selectedSearchUrl = sr.fullUrl
                            }
                        }
                    }
                }

                Connections {
                    target: filterBar
                    function onLocalFilterChanged(keywords) {
                        root.localFilterKeywords = keywords
                        carousel.refilterCards()
                    }
                }

                Connections {
                    target: filterBar
                    function onSearchExpandedChanged() {
                        if (!filterBar.searchExpanded) {
                            carousel.searchFocused = false
                            carousel.selectedSearchIdx = -1
                            carousel.selectedSearchUrl = ""
                        }
                    }
                }

                Repeater {
                    id: repeater
                    model: wallpaperModel
                    onItemAdded: (index, item) => {
                        if (root._skipInit) return
                        // Once the carousel has been initialized with the first
                        // batch, don't restart initTimer for batched entries —
                        // they arrive silently and just sit invisibly until
                        // the user scrolls to them. But enable their scroll
                        // animations so navigating to them doesn't jump.
                        if (root._carouselInitialized) {
                            if (item) {
                                item.animEnabled = true
                                // If the new entry is within preloadRange of
                                // currentIndex (linear OR wrap), seed its
                                // distance so the image decode kicks off
                                // now — otherwise the first time the user
                                // scrolls past, the card pops in visibly.
                                var cnt = repeater.count
                                var cur = carousel.currentIndex
                                var linear = Math.abs(index - cur)
                                var wrap = cnt - linear
                                var dist = Math.min(linear, wrap)
                                if (dist > 0 && dist <= carousel.preloadRange) {
                                    item.distFromCurrent = dist
                                }
                            }
                            return
                        }
                        initTimer.restart()
                    }

                    delegate: WallpaperCard {
                        y: 0
                        carouselFastMode: carousel.fastMode
                        viewCurrentIndex: carousel.currentIndex
                        viewTotalVisible: carousel.visibleCount
                        viewSearchFocused: carousel.searchFocused
                        isCurrent:  index === carousel.currentIndex
                        isFavorite: { var _fc = root.favCount; return root.favorites[path] === true }
                        videoVolume:    isCurrent && carousel.audioEnabled ? carousel.savedVolume : 0
                        mediaHeld:      handReveal.active || carousel.collectionShelf
                        flipped:        index === carousel.flippedIndex
                                        && (WallpaperState.layoutMode !== "hand" || carousel._flipFace)
                        fileSize:       isCurrent ? root._currentSize : ""
                        inPlaylist:     index === carousel.flippedIndex && PlaylistState.isInPlaylist(path) > 0
                        onBackAction:   name => root.cardBackAction(name)
                        isHidden:       root.hidden[path] === true
                        tags:           index === carousel.flippedIndex ? (root.tags[path] || []) : []
                        autoTags:       index === carousel.flippedIndex ? root.flipAutoTags : []
                        resolution:     isCurrent ? root._currentRes : ""
                        isVisible: {
                            var m = WallpaperState.macroFilter
                            var s = WallpaperState.subFilter
                            var c = WallpaperState.colorFilter
                            if (m === "awww" && source !== "awww") return false
                            if (m === "wpe" && source !== "wpe") return false
                            if (s !== "" && type !== s) return false
                            if (c !== "" && !WallpaperState._colorMatches(color, c)) return false
                            // Local keyword filter
                            if (root.localFilterKeywords !== "") {
                                var kws = root.localFilterKeywords.toLowerCase().split(" ")
                                var t = title.toLowerCase()
                                for (var i = 0; i < kws.length; i++) {
                                    if (kws[i] !== "" && t.indexOf(kws[i]) === -1) return false
                                }
                            }
                            if (filterBar.favoritesOnly && root.favorites[path] !== true) return false
                            if ((root.hidden[path] === true) !== filterBar.hiddenShown) return false
                            return true
                        }

                        MouseArea {
                            // In the Wall and Geometric only the card itself: its
                            // 460 px item reaches over the rows above and below
                            anchors.fill: carousel.pointerPicks || carousel.collectionMode ? undefined : parent
                            width: parent.width
                            y: (parent.height - parent.cardHeight) / 2
                            height: parent.cardHeight
                            // A turned card takes its own clicks (CardBack)
                            enabled: index !== carousel.flippedIndex && parent._poseAlpha > 0.05
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            // Geometric's hexagons answer only inside their outline
                            containmentMask: parent.polyShape !== "" ? parent.hitShape : null
                            // The Wall's and Geometric's selection follows the pointer
                            hoverEnabled: carousel.pointerPicks
                            onContainsMouseChanged: if (containsMouse) carousel.wallHover(index, mapToItem(mainLayout, mouseX, mouseY))
                            onPositionChanged: mouse => carousel.wallHover(index, mapToItem(mainLayout, mouse.x, mouse.y))
                            onClicked: mouse => {
                                if (mouse.button === Qt.RightButton) {
                                    carousel.toggleFlip(index)
                                    return
                                }
                                if (carousel.collectionMode) {
                                    carousel.collectionClick(index)
                                    return
                                }
                                if (index === carousel.currentIndex && parent.videoPlaying) {
                                    carousel.audioEnabled = !carousel.audioEnabled
                                    if (carousel.audioEnabled && carousel.savedVolume <= 0)
                                        carousel.savedVolume = 0.5
                                } else {
                                    carousel._userHasScrolled = true
                                    carousel._wallKeepCam = carousel.pointerPicks
                                    carousel.currentIndex = index
                                    carousel.updateCards()
                                }
                            }
                            onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton) root.applyWallpaper() }
                            onWheel: wheel => {
                                if (carousel.pointerPicks) { carousel.wallWheel(wheel.angleDelta.y); return }
                                if (carousel.collectionMode) { carousel.collectionWheel(wheel.angleDelta.y); return }
                                if (index === carousel.currentIndex && parent.videoPlaying) {
                                    var delta = wheel.angleDelta.y > 0 ? 0.05 : -0.05
                                    carousel.savedVolume = Math.max(0.01, Math.min(1, carousel.savedVolume + delta))
                                    carousel.audioEnabled = true
                                }
                            }
                        }
                    }
                }
            }

            // ── Search preview card (dedicated, not part of carousel) ──────────────
            Item {
                id: searchPreviewCard
                anchors.verticalCenter: carousel.verticalCenter
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.horizontalCenterOffset: 40
                width: 600
                height: 450
                z: 200
                visible: carousel.searchFocused && carousel.selectedSearchIdx >= 0

                transform: Matrix4x4 {
                    matrix: Qt.matrix4x4(
                        1, Math.tan(-10 * Math.PI / 180), 0, 0,
                        0, 1, 0, 0,
                        0, 0, 1, 0,
                        0, 0, 0, 1
                    )
                }

                layer.enabled: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: searchPreviewMask
                    maskThresholdMin: 0.5
                }

                Rectangle {
                    anchors.fill: parent
                    color: "#0a060e"
                }

                // Blurred backdrop
                Image {
                    anchors.fill: parent
                    source: searchPreviewThumb.source
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blurMax: 64
                        blur: 1.0
                        brightness: -0.15
                        saturation: -0.2
                    }
                }

                Image {
                    id: searchPreviewThumb
                    anchors.fill: parent
                    source: ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    visible: searchPreviewImage.status !== Image.Ready
                            && searchPreviewGif.status !== AnimatedImage.Ready
                }

                Image {
                    id: searchPreviewImage
                    anchors.fill: parent
                    source: ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                }

                AnimatedImage {
                    id: searchPreviewGif
                    anchors.fill: parent
                    source: ""
                    fillMode: Image.PreserveAspectFit
                    playing: true
                    visible: source !== ""
                }

                // Real WPE rendered preview (only if WPE scene is downloaded locally).
                // Spins up on top of the gif preview once activated, gif stays as
                // fallback until WPE produces its first frame.
                WpePreviewItem {
                    id: searchPreviewWpe
                    anchors.fill: parent
                    scenePath: root._wpeOverlayPath
                    fps: 15
                    visible: scenePath !== ""
                    opacity: ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 600; easing.type: Easing.InOutQuad } }
                }

                // ── Resolution overlay ────────────────────────────────────────────
                Item {
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 48

                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "transparent" }
                            GradientStop { position: 0.4; color: Qt.rgba(0, 0, 0, 0.7) }
                            GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.85) }
                        }
                    }

                    Text {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 8
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        text: {
                            if (!filterBar.resultsModel || carousel.selectedSearchIdx < 0
                                || carousel.selectedSearchIdx >= filterBar.resultsModel.count)
                                return ""
                            var sr = filterBar.resultsModel.get(carousel.selectedSearchIdx)
                            if (sr.w > 0 && sr.h > 0)
                                return sr.w + "\u00d7" + sr.h
                            return ""
                        }
                        font.family: Theme.font
                        font.pixelSize: 13
                        font.letterSpacing: 2
                        color: Colours.textPrimary

                        transform: Matrix4x4 {
                            matrix: Qt.matrix4x4(
                                1, Math.tan(10 * Math.PI / 180), 0, 0,
                                0, 1, 0, 0,
                                0, 0, 1, 0,
                                0, 0, 0, 1
                            )
                        }
                    }
                }

                CutShape {
                    anchors.fill: parent
                    fillColor: "transparent"
                    strokeColor: Colours.accentPrimary
                    strokeWidth: 2
                    inset: 1
                    cutTopLeft: 32
                    cutBottomRight: 32
                }

                // ── Download overlay (preview) ───────────────────────────────────
                Item {
                    id: previewDownloadOverlay
                    anchors.fill: parent
                    // Shown for both apply (downloadProc) and trial WPE preview (trialWpeDlProc)
                    readonly property bool _active: root.downloading || root._trialDownloading
                    readonly property real _progress: root._trialDownloading
                            ? root._trialDownloadProgress : root.downloadProgress
                    visible: _active
                    z: 10

                    // Darken
                    Rectangle {
                        anchors.fill: parent
                        color: CP.alpha(CP.black, 0.45)
                        opacity: previewDownloadOverlay._active ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 300 } }
                    }

                    // Scanlines
                    ScanlineOverlay { opacity: 0.1 }

                    // Center column: icon + text + percentage
                    Column {
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "\uf019"
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 28
                            color: Theme.cyan
                            PulseAnim on opacity { running: previewDownloadOverlay._active; minOpacity: 0.3; duration: 400 }
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root._trialDownloading ? "PROBING SCENE" : "DOWNLOADING"
                            font.family: Theme.font
                            font.pixelSize: 10
                            font.letterSpacing: 3
                            color: Theme.cyan
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: Math.floor(previewDownloadOverlay._progress * 100) + "%"
                            font.family: Theme.font
                            font.pixelSize: 14
                            color: Theme.yellow
                        }
                    }

                    // Progress Bar
                    Item {
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 4

                        Rectangle {
                            anchors.fill: parent
                            color: CP.alpha(Theme.cyan, 0.15)
                        }

                        Rectangle {
                            id: previewProgressBar
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: parent.width * previewDownloadOverlay._progress
                            color: Theme.cyan

                            SequentialAnimation on color {
                                loops: Animation.Infinite
                                running: previewDownloadOverlay._active
                                ColorAnimation { to: Theme.cyan; duration: 500 }
                                ColorAnimation { to: Theme.magenta; duration: 60 }
                                ColorAnimation { to: Theme.yellow; duration: 60 }
                                ColorAnimation { to: Theme.cyan; duration: 60 }
                            }
                        }
                    }
                }

                // ── Completion glitch burst ───────────────────────────────
                Rectangle {
                    id: completionFlash
                    anchors.fill: parent
                    color: Theme.magenta
                    opacity: 0
                    z: 11

                    SequentialAnimation {
                        id: completionGlitch
                        PropertyAction { target: completionFlash; property: "color"; value: Theme.magenta }
                        NumberAnimation { target: completionFlash; property: "opacity"; to: 0.4; duration: 60 }
                        PropertyAction { target: completionFlash; property: "color"; value: Theme.cyan }
                        NumberAnimation { target: completionFlash; property: "opacity"; to: 0.2; duration: 60 }
                        NumberAnimation { target: completionFlash; property: "opacity"; to: 0; duration: 180 }
                    }
                }

                // ── Search preview loading overlay ────────────────────────────────
                Item {
                    id: searchPreviewLoadingOverlay
                    anchors.fill: parent
                    visible: root.searchPreviewLoading
                    z: 12

                    onVisibleChanged: {
                        if (visible) {
                            root._previewMsgIdx = 0
                            msgCycleAnim.restart()
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        color: CP.alpha(Theme.void2, 0.78)
                    }

                    ScanlineOverlay { opacity: 0.07 }

                    Column {
                        anchors.centerIn: parent
                        spacing: 16

                        // Stepped spinner: outer static frame + inner rotating ring
                        Item {
                            width: 64; height: 64
                            anchors.horizontalCenter: parent.horizontalCenter

                            CutShape {
                                anchors.fill: parent
                                fillColor: "transparent"
                                strokeColor: CP.alpha(Theme.magenta, 0.22)
                                strokeWidth: 1
                                inset: 0.5
                                cutTopLeft: 18; cutTopRight: 18
                                cutBottomLeft: 18; cutBottomRight: 18
                            }

                            CutShape {
                                id: previewSpinRing
                                anchors.fill: parent
                                anchors.margins: 8
                                fillColor: "transparent"
                                strokeColor: Theme.magenta
                                strokeWidth: 2
                                inset: 1
                                cutTopLeft: 10; cutTopRight: 10
                                cutBottomLeft: 10; cutBottomRight: 10
                            }

                            SequentialAnimation {
                                loops: Animation.Infinite
                                running: root.searchPreviewLoading
                                PropertyAction { target: previewSpinRing; property: "rotation"; value: 0 }
                                PauseAnimation { duration: 110 }
                                PropertyAction { target: previewSpinRing; property: "rotation"; value: 45 }
                                PauseAnimation { duration: 110 }
                                PropertyAction { target: previewSpinRing; property: "rotation"; value: 90 }
                                PauseAnimation { duration: 110 }
                                PropertyAction { target: previewSpinRing; property: "rotation"; value: 135 }
                                PauseAnimation { duration: 110 }
                                PropertyAction { target: previewSpinRing; property: "rotation"; value: 180 }
                                PauseAnimation { duration: 110 }
                                PropertyAction { target: previewSpinRing; property: "rotation"; value: 225 }
                                PauseAnimation { duration: 110 }
                                PropertyAction { target: previewSpinRing; property: "rotation"; value: 270 }
                                PauseAnimation { duration: 110 }
                                PropertyAction { target: previewSpinRing; property: "rotation"; value: 315 }
                                PauseAnimation { duration: 110 }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: "\uf06e"
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: 22
                                color: Theme.magenta
                                PulseAnim on opacity {
                                    running: root.searchPreviewLoading
                                    minOpacity: 0.2
                                    duration: 700
                                }
                            }
                        }

                        // Cycling messages
                        Text {
                            id: previewLoadMsg
                            anchors.horizontalCenter: parent.horizontalCenter

                            property var msgs: [
                                "SCANNING MATRIX...",
                                "INJECTING PIXELS...",
                                "PATCHING RETINAS...",
                                "CALIBRATING OPTICS...",
                                "DECODING AESTHETIC...",
                                "UPLOADING TO CORTEX...",
                                "SYNCING NEURAL MAP...",
                                "RENDERING SCENE..."
                            ]
                            text: msgs[root._previewMsgIdx % msgs.length]
                            font.family: Theme.font
                            font.pixelSize: 10
                            font.letterSpacing: 2
                            color: Theme.magenta

                            SequentialAnimation {
                                id: msgCycleAnim
                                loops: Animation.Infinite
                                running: root.searchPreviewLoading
                                PauseAnimation  { duration: 1500 }
                                NumberAnimation { target: previewLoadMsg; property: "opacity"; to: 0; duration: 80 }
                                ScriptAction    { script: root._previewMsgIdx++ }
                                NumberAnimation { target: previewLoadMsg; property: "opacity"; to: 1; duration: 80 }
                            }
                        }
                    }
                }

                // ── Preview error banner ──────────────────────────────────────
                // Sits over the card rather than replacing it: the thumbnail
                // stays readable, so it is clear which result the message is
                // about.
                Item {
                    id: previewErrorBanner
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 14
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(parent.width - 28, errText.implicitWidth + 44)
                    height: 30
                    z: 22
                    visible: opacity > 0
                    opacity: root.previewError !== "" ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    CutShape {
                        anchors.fill: parent
                        fillColor: CP.alpha(Theme.void2, 0.94)
                        strokeColor: CP.alpha(Theme.red, 0.9)
                        strokeWidth: 1
                        inset: 0.5
                        cutTopLeft: 8
                        cutBottomRight: 8
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: 8

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf071"
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 13
                            color: Theme.red
                        }

                        Text {
                            id: errText
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, previewErrorBanner.parent.width - 72)
                            text: root.previewError
                            font.family: Theme.font
                            font.pixelSize: 10
                            font.letterSpacing: 1.5
                            font.bold: true
                            color: Colours.accentDanger
                            elide: Text.ElideRight
                        }
                    }
                }

                CutShape {
                    id: searchPreviewMask
                    anchors.fill: parent
                    layer.enabled: true
                    visible: false
                    fillColor: "white"
                    cutTopLeft: 32
                    cutBottomRight: 32
                }
            }

            // Info bar
            Item {
                id: infoBar
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 260
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(parent.width - 80, 800)
                height: 32
                // Collection: only under a lifted card, the stack reaches over it
                visible: carousel.currentIndex >= 0 && carousel.currentIndex < wallpaperModel.count
                         && (!carousel.collectionMode || carousel._colOpen)

                CutShape {
                    anchors.fill: parent
                    fillColor: Theme.moduleBg
                    strokeColor: CP.alpha(Theme.cyan, 0.25)
                    strokeWidth: 1
                    inset: 0.5
                    cutBottomLeft: 6
                    cutBottomRight: 6
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: {
                            if (carousel.searchFocused && filterBar.resultsModel && carousel.selectedSearchIdx >= 0
                                && carousel.selectedSearchIdx < filterBar.resultsModel.count)
                                return filterBar.resultsModel.get(carousel.selectedSearchIdx).fname.toUpperCase()
                            if (carousel.currentIndex < 0 || carousel.currentIndex >= wallpaperModel.count)
                                    return ""
                            return wallpaperModel.get(carousel.currentIndex).title.toUpperCase()
                        }
                        font.family: Theme.font
                        font.pixelSize: 12
                        font.letterSpacing: 2
                        color: Colours.textPrimary
                        elide: Text.ElideRight
                    }

                    // Source badge
                    Item {
                        property string _src: {
                            if (carousel.searchFocused && filterBar.resultsModel && carousel.selectedSearchIdx >= 0
                                && carousel.selectedSearchIdx < filterBar.resultsModel.count)
                                return filterBar.resultsModel.get(carousel.selectedSearchIdx).source || ""
                            if (carousel.currentIndex < 0 || carousel.currentIndex >= wallpaperModel.count) return ""
                            return wallpaperModel.get(carousel.currentIndex).source
                        }
                        visible: _src !== ""
                        width: _srcLbl.implicitWidth + 10; height: 18
                        Layout.alignment: Qt.AlignVCenter

                        CutShape {
                            anchors.fill: parent
                            fillColor: CP.alpha(parent._src === "wpe" ? Theme.yellow : Theme.cyan, 0.12)
                            strokeColor: CP.alpha(parent._src === "wpe" ? Theme.yellow : Theme.cyan, 0.55)
                            strokeWidth: 1; inset: 0.5
                            cutTopLeft: 3; cutBottomRight: 3
                        }
                        Text {
                            id: _srcLbl
                            anchors.centerIn: parent
                            text: parent._src.toUpperCase()
                            font.family: Theme.font; font.pixelSize: 8; font.letterSpacing: 1
                            color: parent._src === "wpe" ? Colours.accentPrimary : Colours.accentSecondary
                        }
                    }

                    // Type badge
                    Item {
                        property string _typ: {
                            if (carousel.searchFocused) return ""
                            if (carousel.currentIndex < 0 || carousel.currentIndex >= wallpaperModel.count) return ""
                            return wallpaperModel.get(carousel.currentIndex).type
                        }
                        visible: _typ !== ""
                        width: _typLbl.implicitWidth + 10; height: 18
                        Layout.alignment: Qt.AlignVCenter

                        CutShape {
                            anchors.fill: parent
                            fillColor: CP.alpha(Theme.void2, 0.7)
                            strokeColor: CP.alpha(Colours.textMuted, 0.35)
                            strokeWidth: 1; inset: 0.5
                            cutTopLeft: 3; cutBottomRight: 3
                        }
                        Text {
                            id: _typLbl
                            anchors.centerIn: parent
                            text: parent._typ.toUpperCase()
                            font.family: Theme.font; font.pixelSize: 8; font.letterSpacing: 1
                            color: Colours.textMuted
                        }
                    }

                    Text {
                        text: carousel.searchFocused
                            ? root._searchFileSize
                            : root._currentSize
                        font.family: Theme.font
                        font.pixelSize: 10
                        font.letterSpacing: 1
                        color: Colours.accentSecondary
                        visible: text !== ""
                    }

                    Text {
                        text: carousel.searchFocused && filterBar.resultsModel
                            ? (carousel.selectedSearchIdx + 1) + " / " + filterBar.resultsModel.count
                            : carousel.collectionMode ? (carousel._colLast.indexOf(carousel.currentIndex) + 1) + " / " + carousel._colLast.length
                            : root.currentVisiblePosition() + " / " + carousel.visibleCount
                        font.family: Theme.font
                        font.pixelSize: 10
                        color: Colours.textMuted
                    }
                }
            }

            // ── Search results grid ──────────────────────────────────────
            WallpaperSearchResults {
                id: searchResultsPanel
                anchors.top: parent.top
                anchors.topMargin: parent.height - 200
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(parent.width - 80, 800)
                height: 140

                selectedSearchIdx:  carousel.selectedSearchIdx
                downloadProgress:   root.downloadProgress
                downloadingUrl:     root.downloadingUrl
                localBasenames:     root.localBasenames
                downloadCount:      root.downloadCount
                resultsModel:       filterBar.resultsModel
                downloading:        root.downloading
                searching:          filterBar.searching

                onLoadMoreRequested: filterBar.loadMoreResults()

                onResultSelected: (index, thumbPath, fullUrl) => {
                    carousel.selectedSearchIdx = index
                    carousel.searchFocused = true
                    root.updateSearchPreview(thumbPath, fullUrl)
                    carousel.selectedSearchUrl = fullUrl
                }
            }

            // ── Sort buttons (above search results) ────────────────────────────
            Item {
                id: sortBar
                visible: searchResultsPanel.visible
                height: 24
                anchors.bottom: searchResultsPanel.top
                anchors.right: searchResultsPanel.right
                width: _sortRow.implicitWidth + 16

                CutShape {
                    anchors.fill: parent
                    fillColor: CP.alpha(Theme.void2, 0.85)
                    strokeColor: CP.alpha(Theme.cyan, 0.35)
                    strokeWidth: 1
                    inset: 0.5
                    cutTopLeft: 8
                    showBottom: false
                }

                Row {
                    id: _sortRow
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    spacing: 0

                    Repeater {
                        model: WC.sortLabels
                        delegate: Row {
                            id: _delRow
                            spacing: 0
                            height: sortBar.height

                            required property string    modelData
                            required property int       index

                            // Vertical separator (not on first)
                            Rectangle {
                                visible: _delRow.index > 0
                                width: 1
                                height: sortBar.height - 10
                                anchors.verticalCenter: parent.verticalCenter
                                color: CP.alpha(Theme.cyan, 0.3)
                            }

                            Item {
                                id: _btnItem
                                width: _btnLabel.implicitWidth + 14
                                height: sortBar.height

                                readonly property bool _active: filterBar.currentSort === WC.sortOptions[_delRow.index]

                                Rectangle {
                                    anchors.fill: parent
                                    anchors.margins: 2
                                    color: _btnItem._active              ? CP.alpha(Theme.cyan, 0.2)
                                        : _btnMa.containsMouse  ? CP.alpha(Theme.yellow, 0.12)
                                                                : "transparent"
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                }
                                Text {
                                    id: _btnLabel
                                    anchors.centerIn: parent
                                    text: _delRow.modelData
                                    font.family: Theme.font
                                    font.pixelSize: 9
                                    font.letterSpacing: 1
                                    color: _btnItem._active              ? Colours.accentSecondary
                                        : _btnMa.containsMouse  ? Colours.accentPrimary
                                                                : Colours.textMuted
                                }
                                MouseArea {
                                    id: _btnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        filterBar.currentSort = WC.sortOptions[_delRow.index]
                                        filterBar.resubmit()
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ── Playlist panel ───────────────────────────────────────────────────
            Item {
                id: panelSlider
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                width: parent.width / 3 - 180
                clip: true
                z: 50

                property bool _panelAnim: false

                PlaylistPanel {
                    id: playlistPanel
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: parent.width
                    x: PlaylistState.panelOpen ? 0 : -width
                    wallpaperModel: wallpaperModel
                    screen: root.screen

                    Behavior on x {
                        enabled: panelSlider._panelAnim
                        NumberAnimation { duration: 350; easing.type: Easing.OutCubic }
                    }
                }
            }

            // ── Delete confirmation dialog ──────────────────────────────────
            Item {
                id: deleteDialog
                anchors.centerIn: parent
                width: 340
                height: 120
                z: 300
                visible: root.deleteDialogOpen
                opacity: root.deleteDialogOpen ? 1 : 0

                Behavior on opacity { NumberAnimation { duration: 150 } }

                CutShape {
                    anchors.fill: parent
                    fillColor: Theme.moduleBg
                    strokeColor: CP.alpha(Theme.red, 0.6)
                    strokeWidth: 2
                    inset: 1
                    cutTopLeft: 16
                    cutBottomRight: 16
                }

                Column {
                    anchors.centerIn: parent
                    spacing: 12

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "DELETE WALLPAPER?"
                        font.family: Theme.font
                        font.pixelSize: 13
                        font.letterSpacing: 3
                        color: Colours.accentDanger
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: {
                            if (carousel.currentIndex < 0 || carousel.currentIndex >= wallpaperModel.count)
                                return ""
                            return wallpaperModel.get(carousel.currentIndex).title.toUpperCase()
                        }
                        font.family: Theme.font
                        font.pixelSize: 10
                        font.letterSpacing: 1
                        color: Colours.textMuted
                        elide: Text.ElideRight
                        width: 300
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 16

                        // Confirm
                        Item {
                            width: confirmText.implicitWidth + 24
                            height: 28

                            CutShape {
                                anchors.fill: parent
                                fillColor: CP.alpha(Theme.red, 0.2)
                                strokeColor: Colours.accentDanger
                                strokeWidth: 1
                                inset: 0.5
                                cutTopLeft: 4
                                cutBottomRight: 4
                            }

                            Text {
                                id: confirmText
                                anchors.centerIn: parent
                                text: "ENTER - DELETE"
                                font.family: Theme.font
                                font.pixelSize: 10
                                font.letterSpacing: 1
                                color: Colours.accentDanger
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.deleteCurrentWallpaper()
                            }
                        }

                        // Cancel
                        Item {
                            width: cancelText.implicitWidth + 24
                            height: 28

                            CutShape {
                                anchors.fill: parent
                                fillColor: "transparent"
                                strokeColor: CP.alpha(Theme.cyan, 0.3)
                                strokeWidth: 1
                                inset: 0.5
                                cutTopLeft: 4
                                cutBottomRight: 4
                            }

                            Text {
                                id: cancelText
                                anchors.centerIn: parent
                                text: "ESC - CANCEL"
                                font.family: Theme.font
                                font.pixelSize: 10
                                font.letterSpacing: 1
                                color: Colours.textMuted
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.delegateDialogOpen = false
                            }
                        }
                    }
                }
            }

            SteamAuthDialog {
                id: steamAuthDialog
                anchors.centerIn: parent
                width: 380
                height: 200
                z: 350

                onLoginRequested: (password) => {
                    steamAuthDialog.step = "working"
                    steamAuthProc.command = ["bash", "-c",
                        "HOME=$HOME/.config/steamcmd-isolated steamcmd +login \"$(cat \"$HOME/.config/steamcmd-isolated/steam-user\")\" " + password + " +quit 2>&1 | tr -d '\\033' | sed 's/\\[0m//g'"]
                    steamAuthProc.running = true
                }

                onClosed: {
                    root._pendingDownloadUrl = ""
                    root._pendingDownloadTitle = ""
                    root._pendingTrialWpeId = ""
                }
            }

            // ── WPE settings (bottom-right corner) ──
            WpeSettings {
                id: wpeSettings
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.rightMargin: 24
                anchors.bottomMargin: 24
                // Stays right of the search results column and below the carousel
                maxWidth: parent.width - 24 - (searchResultsPanel.x + searchResultsPanel.width) - 16
                maxHeight: parent.height - 24 - (carousel.y + carousel.height) - 16
                live: root.isActiveScreen
                stageKind: WallpaperState.layoutMode === "wall" ? "wall"
                         : WallpaperState.layoutMode === "geometric" ? "hex"
                         : WallpaperState.layoutMode === "collection" ? "col" : ""
                wpePath: {
                    if (carousel.searchFocused) return ""
                    if (carousel.currentIndex < 0 || carousel.currentIndex >= wallpaperModel.count) return ""
                    var e = wallpaperModel.get(carousel.currentIndex)
                    return e.source === "wpe" ? e.path : ""
                }
                onFocusReturn: mainLayout.forceActiveFocus()
                onApplyRequested: path => {
                    var sn = root.screen.name
                    // Respawn whatever shows this wallpaper so the new arguments take effect
                    if (root.wpePreviewActive && root._carouselPreviewIdx === carousel.currentIndex)
                        Quickshell.execDetached(["bash", "-c",
                            root.scriptsDir + "/wallpaper-picker.sh preview-wpe " + sn + " '" + path + "'"])
                    else if (root.originalWallpaper === path)
                        Quickshell.execDetached(["bash", "-c",
                            root.themerDir + "/wallpaper-themer.sh set " + sn + " '" + path + "'"])
                }
            }

            TransitionEditor {
                previewActive: root.isActiveScreen
            }

            Timer {
                id: steamAuthCloseTimer
                interval: 1000
                onTriggered: {
                    steamAuthDialog.open = false
                    if (root._pendingDownloadUrl !== "") {
                        downloadAndAdd(root._pendingDownloadUrl, "", root._pendingDownloadTitle, "wpe")
                        root._pendingDownloadUrl = ""
                        root._pendingDownloadTitle = ""
                    }
                    // Phase 2: retry trial download if pending from auth failure
                    if (root._pendingTrialWpeId !== "") {
                        var tid = root._pendingTrialWpeId
                        root._pendingTrialWpeId = ""
                        _startTrialDownload(tid, root._sizeForResult(tid))
                    }
                }
            }

            Connections {
                target: steamAuthDialog
                function onStepChanged() {
                    if (steamAuthDialog.step === "success")
                        steamAuthCloseTimer.restart()
                }
            }

            Keys.onPressed: event => {
                // ── Editor mode: handle only editor shortcuts, swallow everything else ──
                if (TransitionConfig.editorOpen) {
                    switch (event.key) {
                        case Qt.Key_T:
                        case Qt.Key_Escape:
                            TransitionConfig.editorOpen = false
                            event.accepted = true
                            return
                        case Qt.Key_S:
                            if (event.modifiers & Qt.ControlModifier) {
                                TransitionConfig.save()
                                event.accepted = true
                            } else {
                                event.accepted = true       // swallow plain S
                            }
                            return
                        case Qt.Key_Z:
                            if (event.modifiers & Qt.ControlModifier) {
                                TransitionConfig.revert()
                                event.accepted = true
                            } else {
                                event.accepted = true
                            }
                            return
                        case Qt.Key_R:
                            TransitionConfig.previewReplayRequested()
                            event.accepted = true
                            return
                        case Qt.Key_Left:
                        case Qt.Key_Right:
                            if (event.key === Qt.Key_Right) TransitionConfig.nextType()
                            else                            TransitionConfig.prevType()
                            event.accepted = true
                            return
                        default:
                            // Swallow every other key - carousel must not react
                            event.accepted = true
                            return
                    }
                }

                // ── Editor closed: original carousel handlers ──
                switch (event.key) {
                    case Qt.Key_F:
                        if (!filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen) {
                            if (event.modifiers & Qt.AltModifier) {
                                filterBar.favoritesOnly = !filterBar.favoritesOnly
                            } else {
                                root.toggleFavorite()
                            }
                        }
                        event.accepted = true
                        break
                    case Qt.Key_R:
                        if (TransitionConfig.editorOpen) {
                            TransitionConfig.previewReplayRequested()
                            event.accepted = true
                            break
                        }
                        if (!filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen) {
                            if (carousel.currentIndex >= 0 && carousel.currentIndex < wallpaperModel.count) {
                                root.deleteDialogOpen = true
                            }
                        }
                        event.accepted = true
                        break
                    case Qt.Key_L:
                        if (!filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen)
                            WallpaperState.cycleLayout()
                        event.accepted = true
                        break
                    case Qt.Key_I:
                        if (!filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen)
                            carousel.toggleFlip(carousel.currentIndex)
                        event.accepted = true
                        break
                    // The Wall: W/S a row up/down, A/D the previous/next card.
                    // Geometric: W/S up/down the column, A/D the next column.
                    case Qt.Key_W:
                    case Qt.Key_A:
                    case Qt.Key_S:
                    case Qt.Key_D:
                        if (carousel.collectionMode
                            && !filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen) {
                            // Collection: A/D along the shelf; in a pile all four walk the stack
                            var cd = event.key === Qt.Key_W || event.key === Qt.Key_A ? -1 : 1
                            if (carousel.collectionShelf) {
                                if (event.key === Qt.Key_A || event.key === Qt.Key_D) carousel.shelfStep(cd)
                            } else carousel.collectionStep(cd)
                        } else if (WallpaperState.layoutMode === "geometric"
                            && !filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen) {
                            if (event.key === Qt.Key_W)      carousel.hexStep(0, -1)
                            else if (event.key === Qt.Key_S) carousel.hexStep(0, 1)
                            else if (event.key === Qt.Key_D) carousel.hexStep(1, 0)
                            else                             carousel.hexStep(-1, 0)
                        } else if (WallpaperState.layoutMode === "wall"
                            && !filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen) {
                            if (event.key === Qt.Key_W)      carousel.wallStep(-1)
                            else if (event.key === Qt.Key_S) carousel.wallStep(1)
                            else if (event.key === Qt.Key_D) root.nextVisible()
                            else                             root.prevVisible()
                        }
                        event.accepted = true
                        break
                    case Qt.Key_V:
                        if (WallpaperState.layoutMode === "hand" && !carousel._handDealing
                            && !filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen)
                            handReveal.toggle()
                        event.accepted = true
                        break
                    case Qt.Key_Left:
                    case Qt.Key_Right:
                        if (TransitionConfig.editorOpen && (event.modifiers & Qt.ControlModifier)) {
                            if (event.key === Qt.Key_Right) TransitionConfig.nextType()
                            else                            TransitionConfig.prevType()
                            event.accepted = true
                            break
                        }
                        if (filterBar.searchInputFocused || root.deleteDialogOpen) break
                        if (carousel.searchFocused && filterBar.resultsModel && filterBar.resultsModel.count > 0) {
                            // Navigate search results
                            if (event.key === Qt.Key_Right)
                                carousel.selectedSearchIdx = Math.min(carousel.selectedSearchIdx + 1, filterBar.resultsModel.count - 1)
                            else
                                carousel.selectedSearchIdx = Math.max(carousel.selectedSearchIdx - 1, 0)
                            // Update preview in dedicated card
                            var sr = filterBar.resultsModel.get(carousel.selectedSearchIdx)
                            if (sr) {
                                root.updateSearchPreview(sr.thumbPath, sr.fullUrl)
                                carousel.selectedSearchUrl = sr.fullUrl
                            }
                        } else if (carousel.collectionMode) {
                            carousel.collectionStep(event.key === Qt.Key_Right ? 1 : -1)
                        } else if (carousel.pointerPicks) {
                            // Wall and Geometric move on WASD; the arrows turn the playing card's volume
                            var vCard = repeater.itemAt(carousel.currentIndex)
                            if (vCard && vCard.videoPlaying) {
                                carousel.savedVolume = Math.max(0.01, Math.min(1,
                                    carousel.savedVolume + (event.key === Qt.Key_Right ? 0.05 : -0.05)))
                                carousel.audioEnabled = true
                            }
                        } else {
                            // Normal carousel navigation
                            if (event.isAutoRepeat) {
                                carousel.rapidCount++
                            } else {
                                carousel.rapidCount = 0
                            }
                            fastModeTimer.restart()

                            if (event.key === Qt.Key_Right) root.nextVisible()
                            else root.prevVisible()

                            if (event.isAutoRepeat && carousel.rapidCount > 5 && !carousel.fastMode) {
                                carousel.updateCardsFast()
                                carousel.fastMode = true
                            }
                        }
                        event.accepted = true
                        break
                    case Qt.Key_Return:
                    case Qt.Key_Enter:
                        if (root.deleteDialogOpen) {
                            root.deleteCurrentWallpaper()
                        } else if (carousel.collectionShelf && !filterBar.searchInputFocused) {
                            carousel.openPile()
                        } else if (!filterBar.searchInputFocused) {
                            root.applyWallpaper()
                        }
                        event.accepted = true
                        break
                    case Qt.Key_Escape:
                        if (root.deleteDialogOpen) {
                            root.deleteDialogOpen = false
                            event.accepted = true
                            break
                        }
                        if (TransitionConfig.editorOpen) {
                            TransitionConfig.editorOpen = false
                            event.accepted = true
                            break
                        }
                        if (carousel.flippedIndex >= 0) {
                            carousel.closeFlip()
                            event.accepted = true
                            break
                        }
                        if (carousel.collectionMode && carousel._colOpen) {
                            carousel._colOpen = false
                            carousel.updateCards()
                            event.accepted = true
                            break
                        }
                        if (carousel.collectionMode && carousel._colPile !== "") {
                            carousel.closePile()
                            event.accepted = true
                            break
                        }
                        if (handReveal.open) {
                            handReveal.close()
                            event.accepted = true
                            break
                        }
                        if (carousel.searchFocused) {
                            carousel.searchFocused = false
                            carousel.selectedSearchIdx = -1
                            carousel.selectedSearchUrl = ""
                            filterBar.closeSearch()
                            event.accepted = true
                            break
                        }
                        if (PlaylistState.panelOpen) {
                            PlaylistState.panelOpen = false
                            event.accepted = true
                            break
                        }
                        if (WallpaperState.macroFilter !== "all" ||
                            WallpaperState.subFilter !== "" ||
                            WallpaperState.colorFilter !== "") {
                            WallpaperState.resetFilters()
                            root.localFilterKeywords = ""
                        } else {
                            root.restoreWallpaper()
                            WallpaperState.closePicker()
                        }
                        event.accepted = true
                        break
                    case Qt.Key_Tab:
                        if (searchResultsPanel.visible) {
                            var sidx = WC.sortOptions.indexOf(filterBar.currentSort)
                            filterBar.currentSort = WC.sortOptions[(sidx + 1) % WC.sortOptions.length]
                            filterBar.resubmit()
                        } else {
                            WallpaperState.cycleMacro()
                        }
                        event.accepted = true
                        break
                    case Qt.Key_Backtab:
                        if (searchResultsPanel.visible) {
                            var bidx = WC.sortOptions.indexOf(filterBar.currentSort)
                            filterBar.currentSort = WC.sortOptions[(bidx + WC.sortOptions.length - 1) % WC.sortOptions.length]
                            filterBar.resubmit()
                        } else {
                            WallpaperState.cycleSub()
                        }
                        event.accepted = true
                        break
                    case Qt.Key_Up:
                        if (carousel.searchFocused) {
                            carousel.searchFocused = false
                            event.accepted = true
                            break
                        }
                        if (!root.isActiveScreen) break
                        var upIdx = carousel.currentIndex
                        if (upIdx < 0 || upIdx >= wallpaperModel.count) break
                        var upEntry = wallpaperModel.get(upIdx)

                        if (root.previewShown && root._carouselPreviewIdx === upIdx) {
                            // Same card - remove preview, restore current state (original or playlist)
                            if (root.wpePreviewActive) {
                                Quickshell.execDetached(["bash", "-c",
                                    root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe "
                                    + root.screen.name])
                            }
                            root._applyOriginalState()
                            root.previewShown = false
                            root.wpePreviewActive = false
                            root._carouselPreviewIdx = -1
                        } else {
                            // New card - set/replace preview
                            root._carouselPreviewIdx = upIdx
                            var currentKind = WallpaperState.screenKind[root.screen.name] || "none"
                            var needsWpeKill = root.wpePreviewActive || currentKind === "wpe"

                            if (upEntry.source === "wpe") {
                                // WPE: still via shell (step 5)
                                var stopCmd = needsWpeKill
                                        ? root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe "
                                        + root.screen.name + " && "
                                        : ""

                                // WPE: stop previous (if any) then start new
                                root.previewShown = true
                                root._previewKeyboard = true
                                root.wpePreviewActive = true
                                WallpaperState.setScreenWallpaper(root.screen.name, "")
                                WallpaperState.setScreenKind(root.screen.name, "wpe")
                                Quickshell.execDetached(["bash", "-c",
                                    stopCmd
                                    + root.scriptsDir + "/wallpaper-picker.sh preview-wpe "
                                    + root.screen.name + " '" + upEntry.path + "'"])
                            } else {
                                // Static: plugin
                                if (needsWpeKill) {
                                    Quickshell.execDetached(["bash", "-c",
                                        root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe "
                                        + root.screen.name])
                                }
                                root.previewShown = true
                                root._previewKeyboard = true
                                root.wpePreviewActive = false
                                WallpaperState.setScreenWallpaper(root.screen.name, upEntry.path)
                                WallpaperState.setScreenKind(root.screen.name, "static")
                            }
                        }
                        event.accepted = true
                        break
                    case Qt.Key_Down:
                        if (!carousel.searchFocused && filterBar.resultsModel && filterBar.resultsModel.count > 0) {
                            carousel.searchFocused = true
                            if (carousel.selectedSearchIdx < 0) carousel.selectedSearchIdx = 0
                            event.accepted = true
                            break
                        }
                        if (carousel.searchFocused && carousel.selectedSearchIdx >= 0
                            && carousel.selectedSearchIdx < filterBar.resultsModel.count) {
                            var dlEntry = filterBar.resultsModel.get(carousel.selectedSearchIdx)

                            if (root.previewShown && root._searchPreviewIdx === carousel.selectedSearchIdx) {
                                // Same result - remove preview.
                                // A fetch still in flight has to go too: left
                                // running it would finish and apply the
                                // wallpaper after it had been cancelled.
                                if (root._trialDownloading) {
                                    var cancelledId = root._currentTrialId
                                    trialWpeDlProc.running = false
                                    root._trialDownloading = false
                                    root._trialDownloadProgress = 0
                                    root._currentTrialId = ""
                                    root._discardTrialLeftovers(cancelledId)
                                }
                                // The launcher script may still be in its
                                // post-spawn check; the engine it started is
                                // killed by stop-preview-wpe just below.
                                wpePreviewProc.running = false
                                root.previewError = ""
                                if (root.wpePreviewActive) {
                                    Quickshell.execDetached(["bash", "-c",
                                        root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe "
                                        + root.screen.name])
                                }
                                root._applyOriginalState()
                                root.previewShown = false
                                root.wpePreviewActive = false
                                root._searchPreviewIdx = -1
                            } else if (dlEntry) {
                                // Set/replace preview
                                var currentKind = WallpaperState.screenKind[root.screen.name] || "none"
                                var needsWpeKill = root.wpePreviewActive || currentKind === "wpe"
                                if (needsWpeKill) {
                                    Quickshell.execDetached(["bash", "-c",
                                        root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe "
                                        + root.screen.name])
                                }
                                root.previewShown = true
                                root._previewKeyboard = true
                                root.wpePreviewActive = false
                                root._searchPreviewIdx = carousel.selectedSearchIdx
                                root.searchPreviewLoading = true
                                root._previewMsgIdx = 0
                                searchPreviewProc.running = false
                                if (dlEntry.source === "wpe") {
                                    var wpeId = dlEntry.fullUrl
                                    var isCached = root.localBasenames[wpeId] === true
                                                || root._trialDownloads[wpeId] === true
                                    if (isCached) {
                                        // WPE on disk → spawn linux-wallpaperengine directly
                                        root.searchPreviewLoading = false
                                        _activateWpePreview(wpeId)
                                    } else {
                                        // Not yet on disk → trigger trial steamcmd download
                                        root.searchPreviewLoading = false
                                        _startTrialDownload(wpeId, dlEntry.fileSize || 0)
                                    }
                                    event.accepted = true
                                    break
                                } else {
                                    // Regular result: download from URL, detect mime, rename .gif
                                    searchPreviewProc.command = ["bash", "-c",
                                        "F=/tmp/qs-search-preview-$$-$RANDOM; " +
                                        "curl -sL -A 'Mozilla/5.0' --max-time 15 -o \"$F\" '" + dlEntry.fullUrl + "' " +
                                        "&& [ -s \"$F\" ] && { " +
                                        "  if [ \"$(file -b --mime-type \"$F\")\" = \"image/gif\" ]; then mv \"$F\" \"$F.gif\"; F=\"$F.gif\"; fi; " +
                                        "  echo \"OK:$F\"; " +
                                        "}"]
                                }
                                searchPreviewProc.running = true
                            }
                            event.accepted = true
                            break
                        }
                        // Down - out from search context: dismiss preview
                        if (root.previewShown) {
                            if (root.wpePreviewActive) {
                                Quickshell.execDetached(["bash", "-c",
                                    root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe "
                                    + root.screen.name])
                            }
                            root._applyOriginalState()
                        }
                        root.previewShown = false
                        root.wpePreviewActive = false
                        event.accepted = true
                        break
                    case Qt.Key_Slash:
                        filterBar.activateSearch()
                        event.accepted = true
                        break
                    case Qt.Key_M:
                        if (!filterBar.searchInputFocused) {
                            var mCard = repeater.itemAt(carousel.currentIndex)
                            if (mCard && mCard.videoPlaying) {
                                carousel.audioEnabled = !carousel.audioEnabled
                                if (carousel.audioEnabled && carousel.savedVolume <= 0) {
                                    carousel.savedVolume = 0.5
                                }
                            }
                        }
                        event.accepted = true
                        break
                    case Qt.Key_P:
                        if (!filterBar.searchInputFocused)
                            if (event.modifiers & Qt.ControlModifier) {
                                PlaylistState.togglePanel()
                            } else {
                                var pIdx = carousel.currentIndex
                                if (pIdx >= 0 && pIdx < wallpaperModel.count) {
                                    var e = wallpaperModel.get(pIdx)
                                    PlaylistState.toggleEntry(e.path, e.type, e.title || "", e.source, e.thumb || e.path)
                                }
                            }
                        event.accepted = true
                        break
                    case Qt.Key_0:
                    case Qt.Key_1:
                    case Qt.Key_2:
                    case Qt.Key_3:
                    case Qt.Key_4:
                    case Qt.Key_5:
                    case Qt.Key_6:
                    case Qt.Key_7:
                    case Qt.Key_8:
                    case Qt.Key_9:
                        if (!filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen) {
                            root.jumpToFraction(event.key - Qt.Key_0)
                        }
                        event.accepted = true
                        break
                    case Qt.Key_T:
                        if (!filterBar.searchInputFocused && !carousel.searchFocused && !root.deleteDialogOpen) {
                            TransitionConfig.editorOpen = !TransitionConfig.editorOpen
                        }
                        event.accepted = true
                        break
                    case Qt.Key_S:
                        if ((event.modifiers & Qt.ControlModifier) && TransitionConfig.editorOpen) {
                            TransitionConfig.save()
                            event.accepted = true
                        }
                        break
                    case Qt.Key_Z:
                        if ((event.modifiers & Qt.ControlModifier) && TransitionConfig.editorOpen) {
                            TransitionConfig.revert()
                            event.accepted = true
                        }
                        break
                }
            }
        }
    }

    Connections {
        target: PlaylistState
        function onEntryApplyRequested(path) {
            var mode = PlaylistState.screenMode
            if (mode !== "both" && mode !== root.screen.name) return
            Quickshell.execDetached(["bash", "-c",
                root.themerDir + "/wallpaper-themer.sh set "
                + root.screen.name + " '" + path + "'"])
        }
        function onEntryApplyRequestedFor(screenName, path) {
            if (screenName !== root.screen.name) return
            Quickshell.execDetached(["bash", "-c",
                root.themerDir + "/wallpaper-themer.sh set "
                + root.screen.name + " '" + path + "'"])
        }
    }

    function setPreviewFromPlaylist(path, source) {
        // Toggle: same card already in preview -> remove
        if (_playlistPreviewPath === path) {
            if (root.wpePreviewActive) {
                Quickshell.execDetached(["bash", "-c",
                    root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe " + root.screen.name])
            }
            if (root.originalWallpaper) {
                Quickshell.execDetached(["bash", "-c",
                    root.scriptsDir + "/wallpaper-picker.sh preview "
                    + root.screen.name + " '" + root.originalWallpaper + "'"])
            }
            root.previewShown = false
            root.wpePreviewActive = false
            _playlistPreviewPath = ""
            return
        }

        // New preview
        var stopCmd = root.wpePreviewActive
                    ? root.scriptsDir + "/wallpaper-picker.sh stop-preview-wpe " + root.screen.name + " && "
                    : ""
        root.previewShown = true
        if (source === "wpe") {
            root.wpePreviewActive = true
            Quickshell.execDetached(["bash", "-c",
                stopCmd + root.scriptsDir + "/wallpaper-picker.sh preview-wpe "
                + root.screen.name + " '" + path + "'"])
        } else {
            root.wpePreviewActive = false
            Quickshell.execDetached(["bash", "-c",
                stopCmd + root.scriptsDir + "/wallpaper-picker.sh preview "
                + root.screen.name + " '" + path + "'"])
        }
        _playlistPreviewPath = path
    }

    Connections {
        target: PlaylistState
        function onPreviewRequested(path, source) {
            if (!root.isActiveScreen) return
            root.setPreviewFromPlaylist(path, source)
        }
    }
}
