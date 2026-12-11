pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import qs.services

/**
 * Drag handles for the seams between attached (tiled) windows.
 *
 * The compositor's own edge grab is off on purpose (custom/general.lua:
 * `resize_on_border = false`, `extend_border_grab_area = 0`), because its grab
 * band sat OUTSIDE the window and swallowed every press aimed at a neighbour's
 * border. This is the replacement: a handle only exists in the few pixels of
 * the gap itself, it is invisible until the pointer is over it, and it never
 * takes a press anywhere else. The gap stays the same width -- nothing here
 * moves a window until the pointer actually drags.
 *
 * What a handle knows
 * -------------------
 *   "v"      a vertical seam: a window on the left, one on the right
 *   "h"      a horizontal seam: a window above, one below
 *   "corner" four windows meeting at a point, draggable on BOTH axes
 *
 * Collinear seams are merged: when the left column is split into two windows,
 * the line between it and the right column is ONE seam, not two stacked
 * ones -- the mark appears under the pointer anywhere along that border, and
 * dragging it moves the whole line, which is what the eye expects from a
 * single border. A merged seam remembers every window on its anchor side, so
 * the drag resizes all of them: in a plain column that is one split (the rest
 * are no-ops), but where two independent splits line up -- the rows of a 2x2
 * grid -- it is what keeps the border straight instead of stepping.
 *
 * How a drag is applied
 * ---------------------
 * This build's `hl.dsp.window.resize({ window = "address:0x..", x, y })` sets
 * a TILED window's size exactly (measured: 845 -> 1200 px on one window, the
 * neighbour taking the 355 px the layout gave up), so a seam drag is just
 * "make the window on one side of the seam this wide". No keyboard nudge, no
 * mouse-resize submap, no focus change, and the pointer never leaves the
 * handle. A corner drag is two dispatches: the top-left window's box (width
 * and height) and the top-right window's height, so the crossing stays a
 * single point instead of turning into a step.
 *
 * The overlay windows live in modules/ii/tileSeams/ (a Singleton cannot own a
 * window); this object only carries the geometry and the drag.
 */
Singleton {
    id: root

    // ── Geometry ───────────────────────────────────────────────────────────
    // A seam is 6 logical px wide here (2px gap + a 2px border on each side at
    // this build's settings), so the band is 12: the gap and 3px into each
    // neighbour. Enough to hit without aiming, small enough that an app's
    // scrollbar and its first pixels keep working.
    readonly property int band: 12
    readonly property int cornerBand: 16
    // Shortest seam that gets a handle: a 40px sliver between two almost
    // stacked windows is not something a hand can drag.
    readonly property int minSpan: 72
    // Two edges this close count as attached (the real gap is 6).
    readonly property int attachSlack: 12
    // Collinear seams closer than this in y (or x) are one border.
    readonly property int mergeSlack: 10
    // How far into each neighbour the corner probe looks for its four windows.
    readonly property int cornerProbe: 10
    // Never squeeze a window below this by dragging.
    readonly property int minWinW: 180
    readonly property int minWinH: 120

    // Six seams per axis and four corners per desktop -- well past what a
    // readable tiling layout produces, and a fixed number because the grip
    // windows are declared once (see modules/ii/tileSeams/TileSeamHandle.qml).
    readonly property int slotsPerKind: 6
    readonly property int slotCount: 16
    property var slots: new Array(16).fill(null)
    property string signature: ""

    // ── Drag ───────────────────────────────────────────────────────────────
    property var drag: null
    readonly property bool dragging: drag !== null
    property real dx: 0
    property real dy: 0
    property real pressX: 0
    property real pressY: 0
    // After a drag the compositor's geometry arrives a few frames later; the
    // handle is shifted by what was dragged so the dots do not blink back to
    // where the seam used to be.
    property string shiftId: ""
    property real shiftX: 0
    property real shiftY: 0

    /** The seam being dragged, in GLOBAL logical coordinates. */
    readonly property var dragLine: {
        const h = root.drag;
        if (!h)
            return null;
        if (h.kind === "v")
            return { kind: "v", monitor: h.monitor, x: h.lineX + root.dx, y0: h.y0, y1: h.y1 };
        if (h.kind === "h")
            return { kind: "h", monitor: h.monitor, y: h.lineY + root.dy, x0: h.x0, x1: h.x1 };
        return { kind: "corner", monitor: h.monitor, x: h.lineX + root.dx,
                 y: h.lineY + root.dy, x0: h.x0, x1: h.x1, y0: h.y0, y1: h.y1 };
    }

    /** Where the pointer is, in GLOBAL logical coordinates (for the ghost). */
    readonly property var dragPoint: root.dragging
        ? { x: root.pressX + root.dx, y: root.pressY + root.dy }
        : null

    // ── Building the handles ───────────────────────────────────────────────
    function recompute() {
        // Mid-drag the compositor's geometry is a few frames behind the drag
        // itself; recomputing from it would snap the handles backwards. The
        // drag owns the geometry until it ends (see endDrag).
        if (root.dragging)
            return;
        const monitors = HyprlandData.monitors ?? [];
        const wins = HyprlandData.windowList ?? [];
        const out = [];
        for (const mon of monitors) {
            const ws = mon.activeWorkspace?.id;
            if (ws === undefined)
                continue;
            const mine = root.tiledFor(wins, ws);
            if (mine.length < 2)
                continue;
            root.buildFor(mon, mine, out);
            // A grip is a layer surface, so it is painted OVER every app --
            // including a floating window that happens to cover the seam. Left
            // alone, dragging there dragged the seam behind the window instead
            // of touching the window itself. Anything sitting above the tiling
            // on this desktop takes its band back.
            root.dropCovered(out, root.windowsAbove(wins, ws,
                new Set(mine.map(w => w.address))));
        }
        // The overlay owns a fixed set of grip windows, so the handles are
        // dealt into slots instead of being a model: vertical bands first,
        // then horizontal, then corners LAST. Declaration order is stacking
        // order for layer surfaces, and a corner has to sit on top of the two
        // bands it joins -- otherwise the middle of a corner answers with a
        // one-axis drag.
        const slots = new Array(root.slotCount).fill(null);
        let v = 0, h = root.slotsPerKind, c = root.slotsPerKind * 2;
        for (const handle of out) {
            if (handle.kind === "v" && v < root.slotsPerKind)
                slots[v++] = handle;
            else if (handle.kind === "h" && h < root.slotsPerKind * 2)
                slots[h++] = handle;
            else if (handle.kind === "corner" && c < root.slotCount)
                slots[c++] = handle;
        }
        const sig = JSON.stringify(slots);
        if (sig === root.signature)
            return;
        root.signature = sig;
        root.slots = slots;
        // Fresh geometry, so the post-drag shift is no longer needed.
        root.shiftId = "";
    }

    /** Tiled, visible, not fullscreen, not grouped: only these share edges. */
    function tiledFor(wins, wsId) {
        return wins.filter(w => w.mapped === true && w.hidden !== true
            && w.floating !== true && (w.fullscreen ?? 0) === 0
            && w.workspace?.id === wsId
            && Array.isArray(w.at) && Array.isArray(w.size)
            && w.size[0] > root.minWinW * 0.5 && w.size[1] > root.minWinH * 0.5
            && !(Array.isArray(w.grouped) && w.grouped.length > 0));
    }

    function buildFor(mon, wins, out) {
        const boxes = wins.map(w => ({ addr: w.address, x: w.at[0], y: w.at[1],
                                       w: w.size[0], h: w.size[1] }))
                          .filter(b => b.w > 0 && b.h > 0);
        const rawV = [], rawH = [];
        for (let i = 0; i < boxes.length; i++) {
            for (let j = 0; j < boxes.length; j++) {
                if (i === j)
                    continue;
                const a = boxes[i], b = boxes[j];
                // b attached to the right of a
                const vg = b.x - (a.x + a.w);
                if (b.x > a.x && vg >= -2 && vg <= root.attachSlack) {
                    const y0 = Math.max(a.y, b.y), y1 = Math.min(a.y + a.h, b.y + b.h);
                    if (y1 - y0 >= root.minSpan)
                        rawV.push({ a, b, lineX: a.x + a.w, x: (a.x + a.w + b.x) / 2, y0, y1,
                                    span: y1 - y0, loX: a.x + root.minWinW,
                                    hiX: b.x + b.w - root.minWinW });
                }
                // b attached below a
                const hg = b.y - (a.y + a.h);
                if (b.y > a.y && hg >= -2 && hg <= root.attachSlack) {
                    const x0 = Math.max(a.x, b.x), x1 = Math.min(a.x + a.w, b.x + b.w);
                    if (x1 - x0 >= root.minSpan)
                        rawH.push({ a, b, lineY: a.y + a.h, y: (a.y + a.h + b.y) / 2, x0, x1,
                                    span: x1 - x0, loY: a.y + root.minWinH,
                                    hiY: b.y + b.h - root.minWinH });
                }
            }
        }
        const mV = root.mergeSeams(rawV, "x", "y0", "y1");
        const mH = root.mergeSeams(rawH, "y", "x0", "x1");

        for (const m of mV) {
            const bx = Math.round(m.x - root.band / 2), by = Math.round(m.y0);
            out.push({
                id: `v@${Math.round(m.x)},${by}`,
                kind: "v",
                monitor: mon.name,
                // Global band rect, then the same rect on the screen (layer
                // surfaces are positioned with screen-relative margins).
                x: bx, y: by, w: root.band, h: Math.round(m.y1 - m.y0),
                mx: bx - Math.round(mon.x), my: by - Math.round(mon.y),
                // Every window on the LEFT of the line, one per segment. A
                // drag gives each of them the same width: in a plain column
                // that is one split and the rest are no-ops, but where two
                // independent splits happen to line up (a 2x2 grid) it is what
                // keeps the border straight instead of stepping at the corner.
                bars: m.parts.map(p => ({ addr: p.a.addr, w: p.a.w, h: p.a.h })),
                lineX: m.parts[0].lineX,
                loX: Math.max(...m.parts.map(p => p.loX)),
                hiX: Math.min(...m.parts.map(p => p.hiX)),
                y0: by,
                y1: Math.round(m.y1)
            });
        }
        for (const m of mH) {
            const bx = Math.round(m.x0), by = Math.round(m.y - root.band / 2);
            out.push({
                id: `h@${bx},${Math.round(m.y)}`,
                kind: "h",
                monitor: mon.name,
                x: bx, y: by, w: Math.round(m.x1 - m.x0), h: root.band,
                mx: bx - Math.round(mon.x), my: by - Math.round(mon.y),
                // Every window ABOVE the line (same reasoning as `bars`).
                bars: m.parts.map(p => ({ addr: p.a.addr, w: p.a.w, h: p.a.h })),
                lineY: m.parts[0].lineY,
                loY: Math.max(...m.parts.map(p => p.loY)),
                hiY: Math.min(...m.parts.map(p => p.hiY)),
                x0: bx,
                x1: Math.round(m.x1)
            });
        }

        // ── Corners ──
        for (const v of mV) {
            for (const h of mH) {
                if (v.x <= h.x0 + 2 || v.x >= h.x1 - 2)
                    continue;
                if (h.y <= v.y0 + 2 || h.y >= v.y1 - 2)
                    continue;
                const p = root.cornerProbe;
                const tl = root.boxAt(boxes, v.x - p, h.y - p);
                const tr = root.boxAt(boxes, v.x + p, h.y - p);
                const bl = root.boxAt(boxes, v.x - p, h.y + p);
                const br = root.boxAt(boxes, v.x + p, h.y + p);
                if (!tl || !tr || !bl || !br)
                    continue;
                if (new Set([tl.addr, tr.addr, bl.addr, br.addr]).size !== 4)
                    continue; // a T-junction: the two seams already cover it
                const bx = Math.round(v.x - root.cornerBand / 2);
                const by = Math.round(h.y - root.cornerBand / 2);
                out.push({
                    id: `c@${Math.round(v.x)},${Math.round(h.y)}`,
                    kind: "corner",
                    monitor: mon.name,
                    x: bx, y: by, w: root.cornerBand, h: root.cornerBand,
                    mx: bx - Math.round(mon.x), my: by - Math.round(mon.y),
                    lineX: v.x, lineY: h.y,
                    x0: Math.round(h.x0), x1: Math.round(h.x1),
                    y0: Math.round(v.y0), y1: Math.round(v.y1),
                    tl, tr, bl, br,
                    loX: Math.max(tl.x, bl.x) + root.minWinW,
                    hiX: Math.min(tr.x + tr.w, br.x + br.w) - root.minWinW,
                    loY: Math.max(tl.y, tr.y) + root.minWinH,
                    hiY: Math.min(bl.y + bl.h, br.y + br.h) - root.minWinH
                });
            }
        }
    }

    /**
     * Collinear, touching seams become one. `at` is the axis along which the
     * seams sit (x for vertical seams), `from`/`to` the span on the other.
     */
    function mergeSeams(seams, at, from, to) {
        const sorted = seams.slice().sort((p, q) => (p[at] - q[at]) || (p[from] - q[from]));
        const merged = [];
        for (const s of sorted) {
            const last = merged[merged.length - 1];
            if (last && Math.abs(last[at] - s[at]) <= 2 && s[from] <= last[to] + root.mergeSlack) {
                last[to] = Math.max(last[to], s[to]);
                last.parts.push(s);
            } else {
                merged.push({ [at]: s[at], [from]: s[from], [to]: s[to], parts: [s] });
            }
        }
        return merged;
    }

    /**
     * Windows drawn ABOVE the tiling on a desktop: floating ones, a fullscreen
     * one, and pinned ones (which show on every desktop).
     *
     * `tiledAddrs` is the set the seams were built from; anything else that is
     * mapped and visible here is over the top of that layout by definition.
     */
    function windowsAbove(wins, wsId, tiledAddrs) {
        return wins.filter(w => w.mapped === true && w.hidden !== true
            && Array.isArray(w.at) && Array.isArray(w.size)
            && !tiledAddrs.has(w.address)
            && (w.workspace?.id === wsId || w.pinned === true));
    }

    /** Drop every handle whose band is covered by one of `blockers`. */
    function dropCovered(out, blockers) {
        if (blockers.length === 0)
            return out;
        for (let i = out.length - 1; i >= 0; i--) {
            const h = out[i];
            const covered = blockers.some(b => h.x < b.at[0] + b.size[0]
                && h.x + h.w > b.at[0]
                && h.y < b.at[1] + b.size[1]
                && h.y + h.h > b.at[1]);
            if (covered)
                out.splice(i, 1);
        }
        return out;
    }

    function boxAt(boxes, x, y) {
        return boxes.find(b => x >= b.x && x <= b.x + b.w && y >= b.y && y <= b.y + b.h) ?? null;
    }

    // ── Dragging ───────────────────────────────────────────────────────────
    function beginDrag(handle, gx, gy) {
        root.drag = handle;
        root.dx = 0;
        root.dy = 0;
        root.pressX = gx;
        root.pressY = gy;
        root.shiftId = "";
    }

    function updateDrag(gx, gy) {
        const h = root.drag;
        if (!h)
            return;
        let dx = gx - root.pressX;
        let dy = gy - root.pressY;
        if (h.kind === "v") {
            dx = root.clamp(dx, h.loX - h.lineX, h.hiX - h.lineX);
            if (dx === root.dx)
                return;
            root.dx = dx;
            for (const bar of h.bars)
                root.resize(bar.addr, bar.w + dx, bar.h);
        } else if (h.kind === "h") {
            dy = root.clamp(dy, h.loY - h.lineY, h.hiY - h.lineY);
            if (dy === root.dy)
                return;
            root.dy = dy;
            for (const bar of h.bars)
                root.resize(bar.addr, bar.w, bar.h + dy);
        } else {
            dx = root.clamp(dx, h.loX - h.lineX, h.hiX - h.lineX);
            dy = root.clamp(dy, h.loY - h.lineY, h.hiY - h.lineY);
            if (dx === root.dx && dy === root.dy)
                return;
            root.dx = dx;
            root.dy = dy;
            // The top-left window carries both moves; the top-right one is
            // told the same height so the crossing stays a single point.
            root.resize(h.tl.addr, h.tl.w + dx, h.tl.h + dy);
            root.resize(h.tr.addr, h.tr.w - dx, h.tr.h + dy);
        }
    }

    function endDrag() {
        const h = root.drag;
        if (!h)
            return;
        root.drag = null;
        // Hold the dots where they were dragged to until the compositor's own
        // geometry arrives (one client read, ~60-200ms).
        root.shiftId = h.id;
        root.shiftX = root.dx;
        root.shiftY = root.dy;
        root.dx = 0;
        root.dy = 0;
        HyprlandData.updateWindowList();
        shiftTimer.restart();
    }

    function clamp(value, lo, hi) {
        return Math.round(Math.max(lo, Math.min(hi, value)));
    }

    // Note the Lua syntax: this fork parses the dispatch as Lua, so the keys
    // are `x = ...` / `y = ...`. (`x: ...` fails with "<name> expected".)
    function resize(addr, w, h) {
        Hyprland.dispatch(`hl.dsp.window.resize({ window = "address:${addr}", x = ${Math.round(w)}, y = ${Math.round(h)} })`);
    }

    /** The handle a screen should show shifted (post-drag), or null. */
    function shiftedRect(h) {
        if (root.shiftId === h.id)
            return { mx: h.mx + root.shiftX, my: h.my + root.shiftY };
        return { mx: h.mx, my: h.my };
    }

    Timer {
        id: shiftTimer
        interval: 400
        repeat: false
        onTriggered: {
            root.shiftId = "";
            root.recompute();
        }
    }

    Connections {
        target: HyprlandData
        function onWindowListChanged() {
            root.recompute();
        }
        function onMonitorsChanged() {
            root.recompute();
        }
        function onActiveWorkspaceChanged() {
            root.recompute();
        }
    }

    Component.onCompleted: root.recompute()

    IpcHandler {
        target: "seams"

        function state(): string {
            const live = root.slots.filter(h => h !== null);
            const parts = live.map(h =>
                `${h.kind}:${h.monitor}@${Math.round(h.mx)},${Math.round(h.my)} ${h.w}x${h.h}`);
            return `handles=${live.length} dragging=${root.dragging} [${parts.join(" ")}]`;
        }

        // What the handles for a given desktop WOULD be -- used to check the
        // geometry without switching away from the one being looked at.
        function probe(wsId: int): string {
            const mon = (HyprlandData.monitors ?? []).find(m => m.activeWorkspace?.id === wsId)
                ?? (HyprlandData.monitors ?? [])[0] ?? { name: "?", x: 0, y: 0 };
            const out = [];
            const wins = HyprlandData.windowList ?? [];
            const mine = root.tiledFor(wins, wsId);
            if (mine.length > 1) {
                root.buildFor(mon, mine, out);
                root.dropCovered(out, root.windowsAbove(wins, wsId,
                    new Set(mine.map(w => w.address))));
            }
            return out.map(h => `${h.kind}@${Math.round(h.mx)},${Math.round(h.my)} ${h.w}x${h.h}`
                + (h.bars ? ` bars=${h.bars.length}` : ` bars=corner`)) .join(" | ");
        }

        function refresh(): void {
            root.signature = "";
            root.recompute();
        }
    }
}
