import QtQuick
import Quickshell
import Quickshell.Wayland

import qs
import qs.services
import qs.modules.common

/**
 * The desktop's seam handles: one grip surface per seam (a layer surface the
 * size of the grab band, see TileSeamHandle) plus a full-screen, input-less
 * "ghost" that draws the seam while it is being dragged.
 *
 * The ghost exists because a layer surface cannot slide: the handle that owns
 * the pointer grab has to stay exactly where it was pressed, so the moving
 * line has to be drawn somewhere else. The ghost has an empty input mask, so
 * it never eats a click and never competes with the handle for the press.
 */
Scope {
    // ── The grips ──────────────────────────────────────────────────────────
    // Six bands per axis, then four corners. Declared in this order because
    // layer surfaces of one client stack in creation order: the corners have
    // to be created after the bands so they sit above the crossing.
    TileSeamHandle { index: 0 }
    TileSeamHandle { index: 1 }
    TileSeamHandle { index: 2 }
    TileSeamHandle { index: 3 }
    TileSeamHandle { index: 4 }
    TileSeamHandle { index: 5 }
    TileSeamHandle { index: 6 }
    TileSeamHandle { index: 7 }
    TileSeamHandle { index: 8 }
    TileSeamHandle { index: 9 }
    TileSeamHandle { index: 10 }
    TileSeamHandle { index: 11 }
    TileSeamHandle { index: 12 }
    TileSeamHandle { index: 13 }
    TileSeamHandle { index: 14 }
    TileSeamHandle { index: 15 }

    // ── The follow-the-pointer ghost ──────────────────────────────────────
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: ghost
            required property var modelData
            readonly property var screenRef: modelData
            readonly property real ox: screenRef ? screenRef.x : 0
            readonly property real oy: screenRef ? screenRef.y : 0
            readonly property var line: TileSeams.dragLine
            readonly property var point: TileSeams.dragPoint
            readonly property bool mine: TileSeams.dragging && line !== null
                && point !== null && line.monitor === (screenRef ? screenRef.name : "")

            readonly property bool showV: mine && (line.kind === "v" || line.kind === "corner")
            readonly property bool showH: mine && (line.kind === "h" || line.kind === "corner")
            readonly property color accent: Appearance.colors.colPrimary

            screen: screenRef
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: -1
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quickshell:tileSeamGhost"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            visible: ghost.mine
            // A picture, never a target.
            mask: Region { item: null }

            // Vertical seam (and the vertical half of a corner): a 1px accent
            // line with a soft 7px halo behind it, so it reads on a light app
            // as well as on a dark one without adding a hard edge.
            Rectangle {
                visible: ghost.showV
                radius: 3.5
                color: Qt.rgba(ghost.accent.r, ghost.accent.g, ghost.accent.b, 0.12)
                width: 7
                x: Math.round((ghost.line ? ghost.line.x : 0) - ghost.ox - 3)
                y: Math.round(ghost.line ? ghost.line.y0 - ghost.oy : 0)
                height: Math.round(ghost.line ? ghost.line.y1 - ghost.line.y0 : 0)
            }
            Rectangle {
                visible: ghost.showV
                color: Qt.rgba(ghost.accent.r, ghost.accent.g, ghost.accent.b, 0.85)
                width: 1
                x: Math.round((ghost.line ? ghost.line.x : 0) - ghost.ox)
                y: Math.round(ghost.line ? ghost.line.y0 - ghost.oy : 0)
                height: Math.round(ghost.line ? ghost.line.y1 - ghost.line.y0 : 0)
            }

            // Horizontal seam (and the horizontal half of a corner).
            Rectangle {
                visible: ghost.showH
                radius: 3.5
                color: Qt.rgba(ghost.accent.r, ghost.accent.g, ghost.accent.b, 0.12)
                height: 7
                x: Math.round(ghost.line ? ghost.line.x0 - ghost.ox : 0)
                y: Math.round((ghost.line ? ghost.line.y : 0) - ghost.oy - 3)
                width: Math.round(ghost.line ? ghost.line.x1 - ghost.line.x0 : 0)
            }
            Rectangle {
                visible: ghost.showH
                color: Qt.rgba(ghost.accent.r, ghost.accent.g, ghost.accent.b, 0.85)
                height: 1
                x: Math.round(ghost.line ? ghost.line.x0 - ghost.ox : 0)
                y: Math.round((ghost.line ? ghost.line.y : 0) - ghost.oy)
                width: Math.round(ghost.line ? ghost.line.x1 - ghost.line.x0 : 0)
            }

            // The grip, carried by the pointer.
            Item {
                anchors.fill: parent
                visible: ghost.mine

                Repeater {
                    model: ghost.line && ghost.line.kind === "corner" ? 4 : 3

                    Rectangle {
                        required property int index
                        readonly property bool corner: ghost.line && ghost.line.kind === "corner"
                        readonly property bool vertical: ghost.line && ghost.line.kind === "v"
                        width: 3
                        height: 3
                        radius: 1.5
                        color: Qt.rgba(ghost.accent.r, ghost.accent.g, ghost.accent.b, 0.95)
                        border.width: 0.5
                        border.color: Qt.rgba(0, 0, 0, 0.55)
                        antialiasing: true
                        x: ghost.point
                            ? Math.round(ghost.point.x - ghost.ox) + (corner
                                ? (index % 2 === 0 ? -5 : 2)
                                : (vertical ? -1.5 : (index - 1) * 7 - 1.5))
                            : 0
                        y: ghost.point
                            ? Math.round(ghost.point.y - ghost.oy) + (corner
                                ? (index < 2 ? -5 : 2)
                                : (vertical ? (index - 1) * 7 - 1.5 : -1.5))
                            : 0
                    }
                }
            }
        }
    }
}
