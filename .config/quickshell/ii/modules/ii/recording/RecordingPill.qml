import QtQuick
import Quickshell
// For Process/StdioCollector, used by the layer probe below.
import Quickshell.Io
// GlobalShortcut is declared in Quickshell.Hyprland (it registers with the
// compositor's global shortcut registry) -- without this import it resolves
// to "GlobalShortcut is not a type" and the shell refuses to load.
import Quickshell.Hyprland
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

/**
 * The recording control box -- the floating half of SUPER+S record mode and
 * SUPER+R.
 *
 * WHAT IT IS. A small capsule that exists only while something is recording:
 * a live dot, the state word, the elapsed clock, and two buttons. Pause (or
 * play, when paused) and stop. That is the whole interface, on purpose -- the
 * point of it is to be reachable without covering the thing being recorded,
 * and every extra control is more of the frame it is sitting in.
 *
 * WHERE IT SITS -- OR WHETHER IT IS DRAWN AT ALL. Against the edge of the area
 * being recorded, not in a corner of the screen: above it when there is room,
 * below it when there is not. It is OUTSIDE the captured rect or it is not
 * drawn, and that is a hard rule rather than a preference (asked for
 * 2026-11-28: "when recording it doesn't show the recording label or buttons").
 *
 * Anything drawn inside the recorded rectangle is baked into the clip for its
 * whole length -- the compositor's screencopy has no way to leave a layer out --
 * so a box that would have to sit inside the take is simply hidden instead. That
 * is the fullscreen case, and the case of a region with no screen left above or
 * below it. Stopping and pausing do not need it: SUPER+R and the bar's record
 * button still toggle, and the bar button pauses on right-click while a take is
 * running. (See `place()` below.)
 *
 * WHY IT IS NOT CLICK-THROUGH. The box needs two buttons, so its surface takes
 * the pointer -- but the surface is sized to the capsule and nothing else, so
 * the rest of the screen is untouched. No keyboard focus: a recording must not
 * steal typing.
 *
 * SUPER+R still toggles the whole thing (it is bound in `GlobalShortcut`
 * below); the box is the visible half, and it is the only place pause lives,
 * because a shortcut per control would be a keyboard map nobody asked for.
 */
Scope {
    id: root

    // Touch the service so it exists from startup: a QML singleton is only
    // created on first use, and its IPC handler lives there.
    readonly property bool serviceAlive: QuickRecord.recording

    GlobalShortcut {
        name: "recorderToggle"
        description: "Quick record: start or stop the screen recording"
        onPressed: QuickRecord.toggle()
    }

    // ── The marker, in a Loader so it can out-rank a popup ───────────────────
    //
    // A layer surface is stacked by the moment it was MAPPED, not by the order
    // it was declared in. Declaring the marker last among the shell's surfaces
    // therefore only beats the surfaces that were already up when the take
    // started -- anything that maps afterwards (the notification popup, which
    // appears the instant something arrives) lands on top of it and the red line
    // goes under a panel while the recording is still running.
    //
    // layer-shell has no "raise", so the only lever is to be the last one
    // mapped: the probe below watches the overlay layer and this Loader throws
    // the two windows away and builds them again, which is a fresh surface at
    // the end of the list. Both windows go together -- a rebuilt frame under a
    // stale box would be the same bug in one colour.
    RecordingPillWindow {}
    // The frame around what is being captured. Its own file: it is a Variants
    // over the screens (one surface per monitor), and the box above is a single
    // window on the screen the recording lives on.
    RecordingRegion { held: root.regate }

    // Whether the control box is actually on screen (it is hidden when it cannot
    // sit outside the captured rect). The layer probe below has to know: it is
    // re-raising the marker surfaces, and a box that is not drawn can never be
    // on top of anything -- demanding it would remap the frame every tick.
    property bool pillDrawn: false

    property real lastRemapAt: 0

    // Drops both marker surfaces for one turn of the event loop and puts them
    // back. A surface that unmaps and maps again joins the end of its layer, so
    // this is what "raise" means here. Rebuilding the windows instead (a Loader)
    // was tried and is worse: the box's window came back with no surface at all.
    property bool regate: false

    function remapMarker() {
        // A re-map is a one-frame blink, so it is rate-limited: once per popup is
        // worth it, once per probe tick is not.
        const now = Date.now();
        if (now - root.lastRemapAt < 900)
            return;
        root.lastRemapAt = now;
        root.regate = true;
        Qt.callLater(() => root.regate = false);
    }

    // Only while a take is running: with no marker there is nothing to keep on
    // top, and a `hyprctl` every 700ms for nothing is a worse habit than the
    // bug. `triggeredOnStart` catches the popup that opened a breath before the
    // recording did.
    Timer {
        running: QuickRecord.recording
        interval: 700
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!overlayProbe.running) overlayProbe.running = true
    }

    Process {
        id: overlayProbe
        command: ["hyprctl", "layers", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let data;
                try {
                    data = JSON.parse(String(this.text ?? ""));
                } catch (e) {
                    return;   // hyprctl missing or mid-restart: try again next tick
                }
                // Overlay is level 3, and within it the LAST entry is the one
                // drawn highest. Both marker surfaces have to be the newest two;
                // a single one of them buried is the red line gone.
                const ours = ns => ns === "quickshell:recordingRegion"
                    || ns === "quickshell:recordingPill";
                // The frame is always drawn; the box only when it fits outside
                // the take. Requiring a box that is hidden would re-raise the
                // frame forever.
                const needPill = root.pillDrawn;
                let onTop = false;
                for (const key in data) {
                    const list = data[key]?.levels?.["3"] ?? [];
                    if (list.length === 0)
                        continue;
                    onTop = ours(list[list.length - 1]?.namespace ?? "")
                        && (!needPill || (list.length > 1 && ours(list[list.length - 2]?.namespace ?? "")));
                }
                if (!onTop)
                    root.remapMarker();
            }
        }
    }

    component RecordingPillWindow: PanelWindow {
        id: win

        readonly property bool show: QuickRecord.recording
        // Kept mapped through the closing animation, then released.
        //
        // `regate` is the one-turn drop that re-raises the box after a popup
        // maps over it -- see RecordingPill.remapMarker.
        //
        visible: (root.show || win.hideAnim > 0.001) && !root.regate

        // `spot === null` means there is nowhere on this screen outside the
        // recorded rect to put the box. The answer is an empty capsule, not a
        // capsule in the middle of the take: a control that would appear in the
        // video is worse than no floating control.
        //
        // It is hidden by PAINTING NOTHING rather than by unmapping the window.
        // Binding `visible` to `spot` looped: `spot` is computed from the box's
        // own width, the width comes from the text in it, and the surface
        // re-lays-out when it maps -- so "visible needs spot needs width needs
        // visible" was reported as a binding loop on every recording. An empty
        // input region plus zero opacity is the same result with one-way edges.
        readonly property bool drawn: win.spot !== null
        mask: Region { item: win.drawn ? pill : null }
        onVisibleChanged: root.pillDrawn = win.visible && win.drawn
        onDrawnChanged: root.pillDrawn = win.visible && win.drawn
        Component.onCompleted: root.pillDrawn = win.visible && win.drawn
        // The screen the recording is ON, not the first one in the list: a
        // region recorded on a second monitor must not have its box and frame
        // drawn on the primary one.
        screen: {
            const r = QuickRecord.region;
            if (r && r.w > 0) {
                const cx = r.x + r.w / 2, cy = r.y + r.h / 2;
                for (let i = 0; i < Quickshell.screens.length; i++) {
                    const s = Quickshell.screens[i];
                    if (cx >= s.x && cx < s.x + s.width
                            && cy >= s.y && cy < s.y + s.height) return s;
                }
            }
            return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null;
        }
        color: "transparent"
        exclusiveZone: -1
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "quickshell:recordingPill"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        // Anchored to the top-left and moved by margins, which is how a
        // PanelWindow can sit at a computed point: `place()` returns the offset
        // from this window's own screen origin.
        anchors {
            top: true
            left: true
        }

        readonly property real screW: win.screen?.width ?? 0
        readonly property real screH: win.screen?.height ?? 0
        readonly property real pillW: pill.width
        readonly property real pillH: pill.height
        readonly property int gap: 10
        readonly property int edgePad: 12

        readonly property var spot: win.place()

        /**
         * The corner of the screen nearest the recording, in this surface's
         * coordinates.
         *
         * The order is the whole design:
         *   1. above the region, right-aligned to it      (outside the clip)
         *   2. below it, if the top of the screen is in the way  (outside)
         *   3. nowhere: null, and the box is not drawn
         *
         * There is deliberately no "inside the region" candidate any more. The
         * box used to fall back to the recorded area's top-right corner, which
         * put "REC 0:12" and two buttons in the middle of the take -- the one
         * thing a recording control must never do. Each candidate is still
         * clamped to the screen horizontally, so a region at the very edge of
         * the display cannot park the box off it.
         */
        function place() {
            const margin = win.edgePad;
            const maxX = Math.max(margin, win.screW - win.pillW - margin);
            const maxY = Math.max(margin, win.screH - win.pillH - margin);
            const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

            const r = QuickRecord.region;
            if (r && r.w > 0 && r.h > 0 && win.screW > 0) {
                const rx = r.x - (win.screen?.x ?? 0);
                const ry = r.y - (win.screen?.y ?? 0);
                const rightAligned = rx + r.w - win.pillW;

                const above = ry - win.pillH - win.gap;
                if (above >= margin)
                    return { x: clamp(rightAligned, margin, maxX), y: above };

                const below = ry + r.h + win.gap;
                if (below <= maxY)
                    return { x: clamp(rightAligned, margin, maxX), y: below };

                // Full-screen / edge-to-edge take: there is no outside. Keep the
                // control visible INSIDE the top-right corner (under the bar)
                // instead of hiding it. A hidden control let a recording run
                // unnoticed and silently suppress notification popups.
                return {
                    x: clamp(rightAligned, margin, maxX),
                    y: Math.min(maxY, Math.max(margin, Appearance.sizes.barHeight + win.gap))
                };
            }

            // No region known: the corner it has always used, below the bar so
            // it collides with neither island of it.
            return { x: maxX, y: Appearance.sizes.barHeight + win.gap };
        }

        property real hideAnim: 0
        Behavior on hideAnim {
            animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
        }
        Connections {
            target: win
            function onShowChanged() { win.hideAnim = win.show ? 1 : 0 }
        }

        margins {
            top: Math.round(win.spot?.y ?? 0)
            left: Math.round(win.spot?.x ?? 0)
        }

        // The surface sizes to its content's IMPLICIT size (an explicit width
        // alone leaves the window at the 100x100 default), so the capsule
        // states both.
        implicitWidth: pill.width
        implicitHeight: pill.height

        Rectangle {
            id: pill
            readonly property bool paused: QuickRecord.paused
            readonly property color accent: paused ? Appearance.colors.colTertiary : Appearance.colors.colError

            implicitWidth: row.implicitWidth + 24
            implicitHeight: 38
            width: implicitWidth
            height: implicitHeight
            radius: height / 2
            // OPAQUE, from the bar's own tokens, not a tinted wash. The first
            // version was `transparentize(accent, 0.86)`, which measured
            // unreadable the moment the box landed over a bright window: the
            // tab strip showed straight through the clock and the two glyphs.
            // A control surface has to be legible over ANY content -- that is
            // the point of floating above it -- so the fill is the bar's solid
            // material and the recording state speaks through the border, the
            // dot and the word instead of through transparency.
            // colLayer0 is the window surface itself -- dark in a dark theme,
            // light in a light one -- and colOnLayer0 is its ink, so the box
            // stays legible in both. The accent only tints it (a hint of red,
            // a hint of the paused colour) and owns the border.
            color: ColorUtils.mix(accent, Appearance.colors.colLayer0Base, paused ? 0.12 : 0.16)
            border.width: 1
            border.color: ColorUtils.transparentize(accent, paused ? 0.35 : 0.25)

            Behavior on color {
                ColorAnimation { duration: 160 }
            }
            Behavior on border.color {
                ColorAnimation { duration: 160 }
            }

            opacity: win.drawn ? win.hideAnim : 0
            scale: 0.9 + 0.1 * win.hideAnim
            transformOrigin: Item.TopRight

            Row {
                id: row
                anchors.centerIn: parent
                spacing: 8

                // The dot is the clock's heartbeat: it pulses while frames are
                // going in, and holds perfectly still while paused -- a paused
                // recording that still pulses would say "capturing" with the
                // most visible part of the box.
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 10
                    height: 10

                    Rectangle {
                        anchors.fill: parent
                        radius: 5
                        color: pill.accent
                        opacity: pill.paused ? 1 : 0
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: 5
                        color: pill.accent
                        visible: !pill.paused
                        SequentialAnimation on opacity {
                            running: win.show && !pill.paused
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.25; duration: 650; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                        }
                    }
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: pill.paused ? Translation.tr("PAUSED") : Translation.tr("REC")
                    font.pixelSize: Appearance.font.pixelSize.smallie
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.6
                    color: pill.paused ? Appearance.colors.colOnLayer1 : Appearance.colors.colOnLayer0
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: QuickRecord.clock(QuickRecord.elapsed)
                    font.family: Appearance.font.family.monospace
                    font.pixelSize: Appearance.font.pixelSize.smallie
                    color: Appearance.colors.colOnLayer0
                }


                // A hairline instead of a gap: the clock is information, the
                // two glyphs are controls, and they should not read as one row
                // of text.
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: 16
                    color: ColorUtils.transparentize(pill.accent, 0.7)
                }

                RecordingControlButton {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: pill.paused ? "play_arrow" : "pause"
                    tooltip: pill.paused ? Translation.tr("Resume") : Translation.tr("Pause")
                    onClicked: QuickRecord.togglePause()
                }

                RecordingControlButton {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "stop"
                    tooltip: Translation.tr("Stop and save")
                    tint: Appearance.colors.colError
                    onClicked: QuickRecord.stop()
                }
            }
        }
    }
}
