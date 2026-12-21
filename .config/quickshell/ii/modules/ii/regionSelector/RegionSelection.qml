pragma ComponentBehavior: Bound
// `import qs` for the GlobalStates singleton. Without it the region handed to
// the live pin (GlobalStates.noteSnipRegion, just before the snip command runs)
// is a ReferenceError, and that is enough to break the confirm tap: the snip
// never fired and SUPER+S looked dead. The waffle panel imports it; this file
// did not.
import qs
import qs.modules.common
import qs.modules.common.utils
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Controls
import Qt.labs.synchronizer
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

PanelWindow {
    id: root
    visible: false
    color: "transparent"
    WlrLayershell.namespace: "quickshell:regionSelector"
    WlrLayershell.layer: WlrLayer.Overlay
    // EXCLUSIVE while the surface is up, None the rest of the time.
    //
    // It used to be OnDemand, and that mode only grants focus when the surface
    // is interacted with -- so opening the selector and pressing Esc or R sent
    // the key to whatever application was underneath. Esc was documented here
    // as "Esc to close" and did nothing; the R that switches this surface
    // between screenshot and record would have been dead for the same reason.
    // A modal picker is exactly the case for Exclusive (WallpaperModal does the
    // same): it owns the keyboard for the second or two it exists, and gives it
    // back the moment it closes.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore
    anchors {
        left: true
        right: true
        top: true
        bottom: true
    }

    // Modes
    // TODO: Ask: sidebar AI
    enum SnipAction { Copy, Edit, Search, CharRecognition, Record, RecordWithSound } 
    enum SelectionMode { RectCorners, Circle }
    enum Phase { Select, Post }
    property var action: RegionSelection.SnipAction.Copy
    property var selectionMode: RegionSelection.SelectionMode.RectCorners
    property var phase: RegionSelection.Phase.Select
    signal dismiss()

    // Styles
    property string screenshotDir: Directories.screenshotTemp
    property color overlayColor: ColorUtils.transparentize("#000000", 0.4)
    property color brightText: Appearance.m3colors.darkmode ? Appearance.colors.colOnLayer0 : Appearance.colors.colLayer0
    property color brightSecondary: Appearance.m3colors.darkmode ? Appearance.colors.colSecondary : Appearance.colors.colOnSecondary
    property color brightTertiary: Appearance.m3colors.darkmode ? Appearance.colors.colTertiary : Qt.lighter(Appearance.colors.colPrimary)
    property color selectionBorderColor: ColorUtils.mix(brightText, brightSecondary, 0.5)
    property color selectionFillColor: "#33ffffff"
    property color windowBorderColor: brightSecondary
    property color windowFillColor: ColorUtils.transparentize(windowBorderColor, 0.85)
    property color imageBorderColor: brightTertiary
    property color imageFillColor: ColorUtils.transparentize(imageBorderColor, 0.85)
    property color onBorderColor: "#ff000000"
    property real targetRegionOpacity: Config.options.regionSelector.targetRegions.opacity
    property bool contentRegionOpacity: Config.options.regionSelector.targetRegions.contentRegionOpacity

    // Vars for indicators
    readonly property var windows: [...HyprlandData.windowList].sort((a, b) => {
        // Sort floating=true windows before others
        if (a.floating === b.floating) return 0;
        return a.floating ? -1 : 1;
    })
    readonly property var layers: HyprlandData.layers
    readonly property real falsePositivePreventionRatio: 0.5

    // Screen & interaction vars
    readonly property HyprlandMonitor hyprlandMonitor: Hyprland.monitorFor(screen)
    readonly property real monitorScale: hyprlandMonitor.scale
    readonly property real monitorOffsetX: hyprlandMonitor.x
    readonly property real monitorOffsetY: hyprlandMonitor.y
    property int activeWorkspaceId: hyprlandMonitor.activeWorkspace?.id ?? 0
    property string screenshotPath: `${root.screenshotDir}/image-${screen.name}`
    property real dragStartX: 0
    property real dragStartY: 0
    property real draggingX: 0
    property real draggingY: 0
    property real dragDiffX: 0
    property real dragDiffY: 0
    property bool draggedAway: (dragDiffX !== 0 || dragDiffY !== 0)
    property bool dragging: false
    // Two-click confirm: releasing the drag FREEZES the selection instead of
    // snipping -- lifting fingers to reach the far corner must not lock in a
    // partial box. The frozen box stays on screen; a CLICK confirms it, while
    // a DRAG adjusts/resizes it (un-freezes and draws from the press point).
    // A touchpad double-tap-drag starts with a tap that looks like a click, so
    // a frozen click waits CONFIRM_DELAY_MS before sniping: if the second touch
    // arrives and drags inside that window, the wait is cancelled and the drag
    // resizes the box instead (2026-12-21). Esc still cancels.
    property bool selectionFrozen: false
    property bool pressStartedFrozen: false
    property bool dragAdjusting: false
    property bool confirmPending: false
    // Continuous resize mode: a double-tap turns it on, the box follows the
    // pointer while it only hovers, and a second double-tap turns it off.
    property bool resizeMode: false
    property real resizeAnchorX: 0
    property real resizeAnchorY: 0
    property bool pressWasSecondTap: false
    property bool pressWasResizing: false
    property real lastFrozenTapAt: 0
    readonly property int clickSlop: 6
    readonly property int doubleTapMs: 380
    readonly property int confirmDelayMs: 460

    function regionBindingsOver() {
        // Break any bindings left by a drag and keep the current box numbers.
        root.regionX = Math.min(root.dragStartX, root.draggingX)
        root.regionY = Math.min(root.dragStartY, root.draggingY)
        root.regionWidth = Math.abs(root.draggingX - root.dragStartX)
        root.regionHeight = Math.abs(root.draggingY - root.dragStartY)
    }

    function startResizeMode(px, py) {
        const hasBox = root.regionWidth > 0 && root.regionHeight > 0;
        root.resizeAnchorX = hasBox ? root.regionX : px;
        root.resizeAnchorY = hasBox ? root.regionY : py;
        root.resizeMode = true;
        root.selectionFrozen = false;
        root.confirmPending = false
        root.dragStartX = root.resizeAnchorX
        root.dragStartY = root.resizeAnchorY
        if (hasBox) {
            root.draggingX = root.regionX + root.regionWidth
            root.draggingY = root.regionY + root.regionHeight
        } else {
            root.draggingX = px
            root.draggingY = py
        }
        root.restoreRegionBindings()
    }

    function stopResizeMode() {
        root.resizeMode = false
        root.regionBindingsOver()
        root.selectionFrozen = true
        root.pressWasResizing = false
        root.lastFrozenTapAt = 0
    }

    function restoreRegionBindings() {
        // setRegionToTargeted() and regionBindingsOver() assign plain numbers;
        // a fresh drag needs the live bindings back.
        root.regionWidth = Qt.binding(() => Math.abs(root.draggingX - root.dragStartX))
        root.regionHeight = Qt.binding(() => Math.abs(root.draggingY - root.dragStartY))
        root.regionX = Qt.binding(() => Math.min(root.dragStartX, root.draggingX))
        root.regionY = Qt.binding(() => Math.min(root.dragStartY, root.draggingY))
    }
    property list<point> points: []
    property var mouseButton: null
    property var imageRegions: []
    readonly property list<var> windowRegions: RegionFunctions.filterWindowRegionsByLayers(
        root.windows.filter(w => w.workspace.id === root.activeWorkspaceId),
        root.layerRegions
    ).map(window => {
        return {
            at: [window.at[0] - root.monitorOffsetX, window.at[1] - root.monitorOffsetY],
            size: [window.size[0], window.size[1]],
            class: window.class,
            title: window.title,
        }
    })
    readonly property list<var> layerRegions: {
        const layersOfThisMonitor = root.layers[root.hyprlandMonitor.name]
        const topLayers = layersOfThisMonitor?.levels["2"]
        if (!topLayers) return [];
        const nonBarTopLayers = topLayers
            .filter(layer => !(layer.namespace.includes(":bar") || layer.namespace.includes(":verticalBar") || layer.namespace.includes(":dock")))
            // The shell's own full-bleed surfaces are not "boxes" -- they are
            // the desktop itself (the background), an overlay with nothing in
            // it (the recording frame, the notification popup) or this selector.
            // Offering them as a target meant a click on empty space could
            // select the whole screen. A layer that covers the entire monitor
            // is never a thing anyone means to snip as one box.
            .filter(layer => !(layer.namespace === "quickshell:background"
                || layer.namespace === "quickshell:regionSelector"
                || layer.namespace === "quickshell:recordingRegion"
                || layer.namespace === "quickshell:recordingPill"
                || layer.namespace === "quickshell:notificationPopup"
                || layer.namespace === "quickshell:sleepNotice"))
            .filter(layer => !(layer.w >= root.screen.width - 2 && layer.h >= root.screen.height - 2))
            .map(layer => {
            return {
                at: [layer.x, layer.y],
                size: [layer.w, layer.h],
                namespace: layer.namespace,
            }
        })
        const offsetAdjustedLayers = nonBarTopLayers.map(layer => {
            return {
                at: [layer.at[0] - root.monitorOffsetX, layer.at[1] - root.monitorOffsetY],
                size: layer.size,
                namespace: layer.namespace,
            }
        });
        return offsetAdjustedLayers;
    }

    // Config
    property bool isCircleSelection: (root.selectionMode === RegionSelection.SelectionMode.Circle)
    property bool enableWindowRegions: Config.options.regionSelector.targetRegions.windows && !isCircleSelection
    property bool enableLayerRegions: Config.options.regionSelector.targetRegions.layers && !isCircleSelection
    property bool enableContentRegions: Config.options.regionSelector.targetRegions.content

    // Target
    property real targetedRegionX: -1
    property real targetedRegionY: -1
    property real targetedRegionWidth: 0
    property real targetedRegionHeight: 0
    function targetedRegionValid() {
        return (root.targetedRegionX >= 0 && root.targetedRegionY >= 0)
    }
    function setRegionToTargeted() {
        const padding = Config.options.regionSelector.targetRegions.selectionPadding; // Make borders not cut off n stuff
        root.regionX = root.targetedRegionX - padding;
        root.regionY = root.targetedRegionY - padding;
        root.regionWidth = root.targetedRegionWidth + padding * 2;
        root.regionHeight = root.targetedRegionHeight + padding * 2;
    }

    function updateTargetedRegion(x, y) {
        // THE SMALLEST BOX UNDER THE CURSOR WINS.
        //
        // This used to be three separate early-return searches -- content, then
        // layer, then window -- and the first match won. A box drawn around ONE
        // thing (a window) sits inside bigger boxes drawn around other things
        // (a full-screen layer, a whole-screen "content" region, the desktop
        // itself), so the big one could win the click and the box the user was
        // pointing at was ignored: they picked a box and the recording came
        // back as the entire screen. Collecting every candidate and taking the
        // smallest area picks the box they actually aimed at, whatever order
        // the three sources are in.
        const candidates = [...root.imageRegions, ...root.layerRegions, ...root.windowRegions];
        let best = null;
        for (const region of candidates) {
            if (!region?.at || !region?.size) continue;
            const [rx, ry] = region.at;
            const [rw, rh] = region.size;
            if (!(rx <= x && x <= rx + rw && ry <= y && y <= ry + rh)) continue;
            if (!best || rw * rh < best.size[0] * best.size[1]) best = region;
        }
        if (best) {
            root.targetedRegionX = best.at[0];
            root.targetedRegionY = best.at[1];
            root.targetedRegionWidth = best.size[0];
            root.targetedRegionHeight = best.size[1];
            return;
        }

        root.targetedRegionX = -1;
        root.targetedRegionY = -1;
        root.targetedRegionWidth = 0;
        root.targetedRegionHeight = 0;
    }

    property real regionWidth: Math.abs(draggingX - dragStartX)
    property real regionHeight: Math.abs(draggingY - dragStartY)
    property real regionX: Math.min(dragStartX, draggingX)
    property real regionY: Math.min(dragStartY, draggingY)

    // Screenshot stuff
    TempScreenshotProcess {
        id: screenshotProc
        running: true
        screen: root.screen
        screenshotDir: root.screenshotDir
        screenshotPath: root.screenshotPath
        onExited: (exitCode, exitStatus) => {
            if (root.enableContentRegions) imageDetectionProcess.running = true;
            root.preparationDone = true;
        }
    }
    // The old flow asked `pidof wf-recorder` here to decide whether opening the
    // selector MEANT "stop the current recording". That is gone, together with
    // wf-recorder: a recording is stopped from its own control box
    // (modules/ii/recording/RecordingPill.qml), so this surface never has to
    // guess what a running recorder means.
    property bool preparationDone: false
    onPreparationDoneChanged: {
        if (!preparationDone) return;
        root.visible = true;
    }

    // ── Record mode ───────────────────────────────────────────────────────
    // The same selection, with the camera rolling instead of the shutter. `R`
    // flips it before or during a drag; the pill in the toolbar shows which
    // one a release would do, so the answer is never a surprise. Screenshot
    // stays the default, because that is what this surface has always been.
    readonly property bool recordMode: root.action === RegionSelection.SnipAction.Record
        || root.action === RegionSelection.SnipAction.RecordWithSound

    function toggleRecordMode() {
        root.action = root.recordMode
            ? RegionSelection.SnipAction.Copy
            : RegionSelection.SnipAction.Record;
    }

    Process {
        id: imageDetectionProcess
        command: ["bash", "-c", `${Directories.scriptPath}/images/find-regions-venv.sh ` 
            + `--hyprctl ` 
            + `--image '${StringUtils.shellSingleQuoteEscape(root.screenshotPath)}' ` 
            + `--max-width ${Math.round(root.screen.width * root.falsePositivePreventionRatio)} ` 
            + `--max-height ${Math.round(root.screen.height * root.falsePositivePreventionRatio)} `]
        stdout: StdioCollector {
            id: imageDimensionCollector
            onStreamFinished: {
                // The helper can legitimately produce no output (venv missing,
                // python error on stderr), and JSON.parse("") then logged
                // "SyntaxError: JSON.parse: Parse error" on every snip while
                // leaving imageRegions stale. Degrade quietly instead.
                const raw = String(imageDimensionCollector.text ?? "").trim();
                let parsed;
                try {
                    parsed = JSON.parse(raw);
                } catch (e) {
                    console.warn(`find-regions: no valid JSON on stdout (${raw.length} bytes): ${raw.slice(0, 200)}`);
                    return;
                }
                if (!Array.isArray(parsed)) {
                    console.warn(`find-regions: unexpected output: ${raw.slice(0, 200)}`);
                    return;
                }
                imageRegions = RegionFunctions.filterImageRegions(
                    parsed,
                    root.windowRegions
                );
            }
        }
    }

    function getScreenshotAction() {
        switch(root.action) {
            case RegionSelection.SnipAction.Copy:
                return ScreenshotAction.Action.Copy;
            case RegionSelection.SnipAction.Edit:
                return ScreenshotAction.Action.Edit;
            case RegionSelection.SnipAction.Search:
                return ScreenshotAction.Action.Search;
            case RegionSelection.SnipAction.CharRecognition:
                return ScreenshotAction.Action.CharRecognition;
            case RegionSelection.SnipAction.Record:
                return ScreenshotAction.Action.Record;
            case RegionSelection.SnipAction.RecordWithSound:
                return ScreenshotAction.Action.RecordWithSound;
            default:
                console.warn("[Region Selector] Unknown snip action, skipping snip.");
                root.dismiss();
                return;
        }
    }

    // Execution after selection
    function snip() {
        // Validity check
        if (root.regionWidth <= 0 || root.regionHeight <= 0) {
            console.warn("[Region Selector] Invalid region size, skipping snip.");
            root.dismiss();
            return;
        }

        // Clamp region to screen bounds
        root.regionX = Math.max(0, Math.min(root.regionX, root.screen.width - root.regionWidth));
        root.regionY = Math.max(0, Math.min(root.regionY, root.screen.height - root.regionHeight));
        root.regionWidth = Math.max(0, Math.min(root.regionWidth, root.screen.width - root.regionX));
        root.regionHeight = Math.max(0, Math.min(root.regionHeight, root.screen.height - root.regionY));

        // ── Record mode: the overlay goes, the control box takes over ──────
        // Deliberately NOT the old "stay open in Post phase" behaviour. What
        // was on screen then was a dimmed, frozen screenshot of the desktop
        // sitting on top of the very thing being recorded, with no way to stop
        // it except re-opening this surface. A recording wants its frame back:
        // this dismisses, and the pill carries pause and stop.
        //
        // LOGICAL coordinates: QuickRecord passes the rectangle to
        // gpu-screen-recorder, which scales to the output's real pixels
        // itself. The grim path below is the one that multiplies by
        // monitorScale.
        if (root.recordMode) {
            QuickRecord.startRegion(
                root.regionX + root.monitorOffsetX, root.regionY + root.monitorOffsetY,
                root.regionWidth, root.regionHeight,
                root.action === RegionSelection.SnipAction.RecordWithSound);
            root.dismiss();
            return;
        }

        // Adjust action
        if (root.action === RegionSelection.SnipAction.Copy || root.action === RegionSelection.SnipAction.Edit) {
            root.action = root.mouseButton === Qt.RightButton ? RegionSelection.SnipAction.Edit : RegionSelection.SnipAction.Copy;
        }
        
        const screenshotDir = Config.options.screenSnip.savePath !== "" ? //
            Config.options.screenSnip.savePath : "";
        var screenshotAction = root.getScreenshotAction();
        const command = ScreenshotAction.getCommand(
            root.regionX * root.monitorScale, //
            root.regionY * root.monitorScale, //
            root.regionWidth * root.monitorScale,// 
            root.regionHeight * root.monitorScale, //
            root.screenshotPath, //
            screenshotAction, //
            screenshotDir
        )
        // The live pin mirrors a region, and this is the only surface that knows
        // which one: hand the rectangle over as the picture leaves.
        GlobalStates.noteSnipRegion(root.screen?.name, root.regionX, root.regionY,
            root.regionWidth, root.regionHeight);
        Quickshell.execDetached(command);
        root.dismiss();
    }

    // Only clickable in Selection phase
    mask: Region {
        item: switch(root.phase) {
            case RegionSelection.Phase.Select: return mouseArea;
            case RegionSelection.Phase.Post: return null;
        }
    }


    ScreencopyView { // For freezing
        anchors.fill: parent
        live: false
        captureSource: root.screen
        visible: root.phase === RegionSelection.Phase.Select

        focus: root.visible
        Keys.onPressed: (event) => {
            if (event.key === Qt.Key_Escape) { // Esc to close
                root.dismiss();
                return;
            }
            // R: screenshot <-> record. No phase guard is needed any more: the
            // only phase this surface has left is Select (a record selection
            // closes it instead of parking it), and the guard that was here
            // made the key do nothing at all -- the enum comparison failed at
            // runtime, which is not a thing a key should be able to fail.
            if (event.key === Qt.Key_R) {
                root.toggleRecordMode();
                event.accepted = true;
            }
        }
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        cursorShape: Qt.CrossCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        hoverEnabled: true

        Timer {
            id: confirmTimer
            interval: root.confirmDelayMs
            repeat: false
            onTriggered: {
                if (!root.confirmPending) return
                root.confirmPending = false
                root.snip()
            }
        }

        // Controls
        onPressed: (mouse) => {
            // A new press cancels a waiting confirm: this may be the second
            // touch of a touchpad double-tap, not a confirm click.
            confirmTimer.stop()
            root.confirmPending = false
            root.mouseButton = mouse.button
            const secondTap = root.lastFrozenTapAt > 0
                && (Date.now() - root.lastFrozenTapAt) <= root.doubleTapMs
                && (root.selectionFrozen || root.resizeMode)
            root.lastFrozenTapAt = 0
            root.pressWasSecondTap = secondTap
            root.pressWasResizing = root.resizeMode
            if (root.resizeMode) {
                // Do not disturb the resizing box coordinates on a tap.
                root.dragging = false
                root.pressStartedFrozen = false
                root.dragAdjusting = false
                return
            }
            root.pressStartedFrozen = root.selectionFrozen
            root.dragAdjusting = false
            root.dragStartX = mouse.x
            root.dragStartY = mouse.y
            root.draggingX = mouse.x
            root.draggingY = mouse.y
            root.dragDiffX = 0
            root.dragDiffY = 0
            root.points = []
            root.dragging = true
            if (!root.selectionFrozen) {
                root.restoreRegionBindings()
            }
        }
        onReleased: (mouse) => {
            // ── A release OUTSIDE the surface is not a click (2026-12-14) ──
            //
            // The pointer can leave the panel at the left and right edge:
            // custom/pointer-edges.lua widens two thin headless strips there
            // while a fullscreen window is up. When the pointer crosses the
            // edge this surface loses it, Qt cancels the drag and reports a
            // release at a point outside the window (measured: a release at
            // x=1708 on a 1707 wide screen, with the button still held).
            //
            // Freezing on that was the "snapshot without a click": the box
            // froze as if the user let go, and their next press -- meant to
            // keep dragging or to confirm -- fired the shot. So a release
            // outside the surface only ends the drag; nothing freezes, and
            // the next press starts a new selection.
            if (mouse.x < 0 || mouse.x > mouseArea.width
                || mouse.y < 0 || mouse.y > mouseArea.height) {
                root.dragging = false
                root.pressStartedFrozen = false
                root.pressWasSecondTap = false
                root.pressWasResizing = false
                root.dragAdjusting = false
                root.confirmPending = false
                confirmTimer.stop()
                return
            }
            root.dragging = false
            // A second tap inside the double-tap window toggles continuous
            // resizing instead of confirming the snip.
            if (root.pressWasSecondTap) {
                root.pressWasSecondTap = false
                if (root.pressStartedFrozen && !root.resizeMode) {
                    root.pressStartedFrozen = false
                    root.dragAdjusting = false
                    root.startResizeMode(mouse.x, mouse.y)
                    return
                }
                if (root.pressWasResizing && root.resizeMode) {
                    root.stopResizeMode()
                    root.snip()
                    return
                }
            }
            if (root.pressWasResizing && root.resizeMode) {
                root.pressWasResizing = false
                root.stopResizeMode()
                root.snip()
                return
            }
            // A press on a frozen box that did not drag is a confirm click.
            // Wait briefly so a double-tap can start resizing instead.
            if (root.pressStartedFrozen && !root.dragAdjusting) {
                root.pressStartedFrozen = false
                root.lastFrozenTapAt = Date.now()
                root.confirmPending = true
                confirmTimer.restart()
                return
            }
            root.pressStartedFrozen = false
            root.dragAdjusting = false
            // Click without moving: snap tiny jitter away and select a target.
            if (Math.abs(root.draggingX - root.dragStartX) <= root.clickSlop
                && Math.abs(root.draggingY - root.dragStartY) <= root.clickSlop) {
                root.draggingX = root.dragStartX
                root.draggingY = root.dragStartY
                if (root.targetedRegionValid()) {
                    root.setRegionToTargeted()
                } else {
                    root.regionBindingsOver()
                }
            }
            // Circle dragging?
            else if (root.selectionMode === RegionSelection.SelectionMode.Circle) {
                const padding = Config.options.regionSelector.circle.padding + Config.options.regionSelector.circle.strokeWidth / 2;
                const dragPoints = (root.points.length > 0) ? root.points : [{ x: mouseArea.mouseX, y: mouseArea.mouseY }];
                const maxX = Math.max(...dragPoints.map(p => p.x));
                const minX = Math.min(...dragPoints.map(p => p.x));
                const maxY = Math.max(...dragPoints.map(p => p.y));
                const minY = Math.min(...dragPoints.map(p => p.y));
                root.regionX = minX - padding;
                root.regionY = minY - padding;
                root.regionWidth = maxX - minX + padding * 2;
                root.regionHeight = maxY - minY + padding * 2;
            } else {
                // Lifting the finger must not stop the box: keep resizing it
                // while the cursor only hovers. A double-tap stops it later.
                root.resizeAnchorX = root.dragStartX
                root.resizeAnchorY = root.dragStartY
                root.resizeMode = true
                root.selectionFrozen = false
                root.pressWasResizing = false
                root.lastFrozenTapAt = 0
                return
            }
            root.selectionFrozen = true
        }
        onPositionChanged: (mouse) => {
            root.updateTargetedRegion(mouse.x, mouse.y)
            if (root.resizeMode) {
                // Hover resizes continuously until another double-tap stops it.
                root.draggingX = mouse.x
                root.draggingY = mouse.y
                root.dragDiffX = mouse.x - root.resizeAnchorX
                root.dragDiffY = mouse.y - root.resizeAnchorY
                return
            }
            if (!root.dragging) return
            if (root.pressStartedFrozen && !root.dragAdjusting) {
                // Wait for real movement before unfreezing: below this it is a
                // click (confirm) or tap jitter.
                if (Math.abs(mouse.x - root.dragStartX) <= root.clickSlop
                    && Math.abs(mouse.y - root.dragStartY) <= root.clickSlop) return
                root.dragAdjusting = true
                root.selectionFrozen = false
                root.restoreRegionBindings()
            }
            root.draggingX = mouse.x
            root.draggingY = mouse.y
            root.dragDiffX = mouse.x - root.dragStartX
            root.dragDiffY = mouse.y - root.dragStartY
            root.points.push({ x: mouse.x, y: mouse.y })
        }
        
        Loader {
            z: 2
            anchors.fill: parent
            active: root.selectionMode === RegionSelection.SelectionMode.RectCorners
            sourceComponent: RectCornersSelectionDetails {
                regionX: root.regionX
                regionY: root.regionY
                regionWidth: root.regionWidth
                regionHeight: root.regionHeight
                mouseX: mouseArea.mouseX
                mouseY: mouseArea.mouseY
                color: root.selectionBorderColor
                overlayColor: root.overlayColor
                breathingBorderOnly: root.phase === RegionSelection.Phase.Post
            }
        }

        Loader {
            z: 2
            anchors.fill: parent
            active: root.selectionMode === RegionSelection.SelectionMode.Circle
            sourceComponent: CircleSelectionDetails {
                color: root.selectionBorderColor
                overlayColor: root.overlayColor
                points: root.points
            }
        }

        // The thing to the bottom-right with an icon
        CursorGuide {
            z: 9999
            visible: root.phase === RegionSelection.Phase.Select
            x: root.dragging ? root.regionX + root.regionWidth : mouseArea.mouseX
            y: root.dragging ? root.regionY + root.regionHeight : mouseArea.mouseY
            action: root.action
            selectionMode: root.selectionMode
        }

        // Window regions
        Repeater {
            model: ScriptModel {
                values: {
                    if (root.phase === RegionSelection.Phase.Select && root.enableWindowRegions) {
                        return root.windowRegions
                    } else {
                        return []
                    }
                }
            }
            delegate: TargetRegion {
                z: 2
                required property var modelData
                clientDimensions: modelData
                showIcon: true
                targeted: !root.draggedAway && //
                    (root.targetedRegionX === modelData.at[0]  //
                    && root.targetedRegionY === modelData.at[1] //
                    && root.targetedRegionWidth === modelData.size[0] //
                    && root.targetedRegionHeight === modelData.size[1])

                opacity: root.draggedAway ? 0 : root.targetRegionOpacity
                borderColor: root.windowBorderColor
                fillColor: targeted ? root.windowFillColor : "transparent"
                text: `${modelData.class}`
                radius: Appearance.rounding.windowRounding
            }
        }

        // Layer regions
        Repeater {
            model: ScriptModel {
                values: {
                    if (root.phase === RegionSelection.Phase.Select && root.enableLayerRegions) {
                        return root.layerRegions
                    } else {
                        return []
                    }
                }
            }
            delegate: TargetRegion {
                z: 3
                required property var modelData
                clientDimensions: modelData
                targeted: !root.draggedAway &&
                    (root.targetedRegionX === modelData.at[0] 
                    && root.targetedRegionY === modelData.at[1]
                    && root.targetedRegionWidth === modelData.size[0]
                    && root.targetedRegionHeight === modelData.size[1])

                opacity: root.draggedAway ? 0 : root.targetRegionOpacity
                borderColor: root.windowBorderColor
                fillColor: targeted ? root.windowFillColor : "transparent"
                text: `${modelData.namespace}`
                radius: Appearance.rounding.windowRounding
            }
        }

        // Content regions
        Repeater {
            model: ScriptModel {
                values: {
                    if (root.phase === RegionSelection.Phase.Select && root.enableContentRegions) {
                        return root.imageRegions
                    } else {
                        return []
                    }
                }
            }
            delegate: TargetRegion {
                z: 4
                required property var modelData
                clientDimensions: modelData
                targeted: !root.draggedAway &&
                    (root.targetedRegionX === modelData.at[0] 
                    && root.targetedRegionY === modelData.at[1]
                    && root.targetedRegionWidth === modelData.size[0]
                    && root.targetedRegionHeight === modelData.size[1])

                opacity: root.draggedAway ? 0 : root.contentRegionOpacity
                borderColor: root.imageBorderColor
                fillColor: targeted ? root.imageFillColor : "transparent"
                text: Translation.tr("Content region")
            }
        }

        // Controls
        //
        // ONCE A BOX EXISTS, THESE STOP TAKING CLICKS (asked for 2026-11-28:
        // "the buttons at the bottom to all be click through if i already
        // started selecting a section ... slightly transparent").
        //
        // The confirm gesture on this surface is "click anywhere" -- the second
        // press locks the frozen box in and fires the snip or the recording. The
        // toolbar sits at the bottom centre, which is exactly where a box that
        // covers the lower half of the screen invites you to click, so the click
        // that was meant to confirm instead landed on the mode pill or the close
        // button. `enabled: false` is how a Row is made click-through: a disabled
        // item's children receive no mouse events, so the press falls through to
        // the MouseArea underneath and confirms as it should.
        //
        // IT GETS OUT OF THE WAY WHILE THE BOX IS BEING DRAWN, TOO (asked for
        // again 2026-11-28: "when I start selecting something and go lower in the
        // middle part where the buttons are the buttons don't get transparent so
        // I can see what's behind them"). Fading only after the release was too
        // late: the drag goes DOWN into the bottom-centre toolbar, and that is
        // exactly the moment the box being drawn is hidden behind it. So the
        // toolbar answers to the whole selection, not to its frozen state:
        //
        //   idle      -- solid, takes clicks (choose Record/Screenshot/Circle/X)
        //   dragging  -- nearly gone (18 %), click-through: the box wins
        //   frozen    -- dim (38 %), click-through: the confirm click wins
        //
        // The two dims differ on purpose. Mid-drag the toolbar is in the way and
        // owes the selection its screen; once frozen the selection is finished
        // and a legible reminder of the mode is useful again. Both keep enough
        // alpha to see the mode pill's own state change, so nothing is hidden
        // that the user chose.
        Row {
            id: regionSelectionControls
            z: 10
            visible: root.phase === RegionSelection.Phase.Select
            readonly property bool selecting: root.dragging || root.selectionFrozen || root.resizeMode
            enabled: !selecting
            anchors {
                horizontalCenter: parent.horizontalCenter
                bottom: parent.bottom
                bottomMargin: -height
            }
            // The fade-in is kept (0 -> 1 on open) and multiplied by the dim, so
            // the first appearance still animates and starting a selection does
            // not restart it.
            property bool shown: false
            readonly property real dim: root.dragging ? 0.18 : (root.selectionFrozen ? 0.38 : 1)
            opacity: (shown ? 1 : 0) * dim
            Connections {
                target: root
                function onVisibleChanged() {
                    if (!visible) return;
                    regionSelectionControls.anchors.bottomMargin = 8;
                    regionSelectionControls.shown = true;
                }
            }
            Behavior on opacity {
                animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
            }
            Behavior on anchors.bottomMargin {
                animation: Appearance.animation.elementMove.numberAnimation.createObject(this)
            }
            spacing: 6

            // ── Screenshot <-> Record ──────────────────────────────────
            // The one question this surface has to answer before anything is
            // selected is "what will the release do", so the mode is a WORD,
            // not a bare glyph: a camera icon on its own reads as a screenshot
            // tool even while it is about to record. Clicking it and pressing
            // R do the same thing (see Keys.onPressed above); the tooltip is
            // where the shortcut is taught.
            Rectangle {
                id: recordModePill
                anchors.verticalCenter: parent.verticalCenter
                implicitWidth: modeRow.implicitWidth + 22
                implicitHeight: 34
                radius: 17
                readonly property bool on: root.recordMode
                readonly property color accent: on ? Appearance.colors.colError : Appearance.colors.colOnLayer0
                color: on ? ColorUtils.transparentize(Appearance.colors.colError, 0.86)
                         : ColorUtils.transparentize(Appearance.colors.colLayer1, 0.6)
                border.width: 1
                border.color: on ? ColorUtils.transparentize(Appearance.colors.colError, 0.45)
                                 : ColorUtils.transparentize(Appearance.colors.colOnLayer0, 0.85)

                Behavior on color {
                    ColorAnimation { duration: 140 }
                }
                Behavior on border.color {
                    ColorAnimation { duration: 140 }
                }

                MouseArea {
                    id: modeHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleRecordMode()
                }

                Row {
                    id: modeRow
                    anchors.centerIn: parent
                    spacing: 6

                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: recordModePill.on ? "screen_record" : "photo_camera"
                        iconSize: 16
                        fill: recordModePill.on ? 1 : 0
                        color: recordModePill.accent
                        autoHover: true
                    }

                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: recordModePill.on ? Translation.tr("Record") : Translation.tr("Screenshot")
                        font.pixelSize: Appearance.font.pixelSize.smallie
                        font.weight: Font.DemiBold
                        color: recordModePill.accent
                    }
                }

                StyledToolTip {
                    text: recordModePill.on
                        ? Translation.tr("Record · click or press R for a screenshot")
                        : Translation.tr("Screenshot · click or press R to record")
                }
            }

            OptionsToolbar {
                Synchronizer on action {
                    property alias source: root.action
                }
                Synchronizer on selectionMode {
                    property alias source: root.selectionMode
                }
                onDismiss: root.dismiss();
            }
            ToolbarPairedFab {
                anchors.verticalCenter: parent.verticalCenter
                iconText: "close"
                onClicked: root.dismiss();
                StyledToolTip {
                    text: Translation.tr("Close")
                }
            }
        }
        
    }
}
