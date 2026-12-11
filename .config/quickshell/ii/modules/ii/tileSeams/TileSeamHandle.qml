import QtQuick
import Quickshell
import Quickshell.Wayland

import qs
import qs.services
import qs.modules.common

/**
 * One grip-dot handle on the gap between attached windows.
 *
 * The surface is exactly the grab band TileSeams computed -- 12 logical px
 * across the gap, as long as the seam -- so there is no input mask to keep in
 * sync and no press is ever taken anywhere else on the desktop. It is a real
 * layer surface rather than a region inside a full-screen overlay because a
 * surface this small cannot move under the pointer: layer-shell has no way to
 * slide a surface, and a handle re-created mid-drag would drop the pointer
 * grab. The drag is therefore a delta from the press point, and the seam is
 * drawn while it moves by TileSeamOverlay's ghost (a separate, input-less
 * surface) rather than by moving this one.
 *
 * Slots, not a model: this window is declared sixteen times by the overlay and
 * shows whatever handle its slot holds (`TileSeams.slots[index]`), so the
 * surfaces are created once and only re-positioned when the layout changes.
 *
 * The mark is the chosen "grip dots": three 3px dots, 4px apart, in the
 * direction of the seam -- a vertical seam reads as a small ":", a horizontal
 * one as "...", a four-way corner as a 2x2 cluster. Nothing is drawn until the
 * pointer is on the band; the dots fade and spring in under the pointer (a
 * corner keeps its cluster on the crossing), and the gap itself never changes
 * width.
 */
PanelWindow {
    id: win

    property int index: 0
    readonly property var handle: TileSeams.slots[index] ?? null
    readonly property var slotRect: win.handle ? TileSeams.shiftedRect(win.handle) : null
    readonly property var targetScreen: win.handle
        ? (Quickshell.screens.find(s => s.name === win.handle.monitor) ?? Quickshell.screens[0])
        : Quickshell.screens[0]
    readonly property bool corner: win.handle !== null && win.handle.kind === "corner"
    readonly property bool vertical: win.handle !== null && win.handle.kind === "v"

    screen: win.targetScreen
    visible: win.handle !== null && win.targetScreen !== null

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: -1
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell:tileSeam"
    // Never take the keyboard: a grip is a pointer target only.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
        left: true
        top: true
    }
    margins {
        left: win.slotRect ? Math.round(win.slotRect.mx) : 0
        top: win.slotRect ? Math.round(win.slotRect.my) : 0
    }
    implicitWidth: win.handle ? win.handle.w : 1
    implicitHeight: win.handle ? win.handle.h : 1

    readonly property real accentR: Appearance.colors.colPrimary.r
    readonly property real accentG: Appearance.colors.colPrimary.g
    readonly property real accentB: Appearance.colors.colPrimary.b

    // Global logical position of a local point. The window's own margins are
    // used (not the handle's), so a post-drag shifted grip still maps right.
    readonly property real originX: (win.targetScreen ? win.targetScreen.x : 0)
        + (win.slotRect ? Math.round(win.slotRect.mx) : 0)
    readonly property real originY: (win.targetScreen ? win.targetScreen.y : 0)
        + (win.slotRect ? Math.round(win.slotRect.my) : 0)

    // ── The dots ───────────────────────────────────────────────────────────
    Item {
        id: cluster
        // A 0x0 item: its dots are placed around this point, so the grip can
        // sit under the pointer without moving the surface (which would drop
        // the grab). On a corner — a 16px square — it stays on the crossing.
        width: 0
        height: 0
        visible: win.handle !== null
        x: win.corner ? win.width / 2
            : (win.vertical ? win.width / 2
                            : Math.min(Math.max(mouse.mouseX, 10), Math.max(10, win.width - 10)))
        y: win.corner ? win.height / 2
            : (win.vertical ? Math.min(Math.max(mouse.mouseY, 10), Math.max(10, win.height - 10))
                            : win.height / 2)

        property bool shown: mouse.containsMouse
        property real reveal: shown ? 1 : 0
        Behavior on reveal {
            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
        }
        property real pop: shown ? 1 : 0.6
        Behavior on pop {
            NumberAnimation { duration: 260; easing.type: Easing.OutBack; easing.overshoot: 1.7 }
        }

        opacity: reveal
        scale: pop

        Repeater {
            model: win.corner ? 4 : 3

            Rectangle {
                required property int index
                width: 3
                height: 3
                radius: 1.5
                antialiasing: true
                // A soft dark rim keeps the dot readable on a white app as
                // well as on a dark one.
                color: Qt.rgba(win.accentR, win.accentG, win.accentB, 0.95)
                border.width: 0.5
                border.color: Qt.rgba(0, 0, 0, 0.55)

                x: win.corner
                    ? (index % 2 === 0 ? -5 : 2)
                    : (win.vertical ? -1.5 : (index - 1) * 7 - 1.5)
                y: win.corner
                    ? (index < 2 ? -5 : 2)
                    : (win.vertical ? (index - 1) * 7 - 1.5 : -1.5)
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: win.handle !== null
        hoverEnabled: true
        cursorShape: win.corner ? Qt.SizeAllCursor
            : (win.vertical ? Qt.SizeHorCursor : Qt.SizeVerCursor)

        onPressed: (event) => {
            if (!win.handle)
                return;
            TileSeams.beginDrag(win.handle, win.originX + event.x, win.originY + event.y);
        }
        onPositionChanged: (event) => {
            if (!TileSeams.dragging)
                return;
            TileSeams.updateDrag(win.originX + event.x, win.originY + event.y);
        }
        onReleased: TileSeams.endDrag()
        onCanceled: TileSeams.endDrag()
    }
}
