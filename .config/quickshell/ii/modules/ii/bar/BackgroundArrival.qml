import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

/**
 * The arrival over a fullscreen app: hand the screen over, or say it happened.
 *
 * The rule (user, 2026-12-14): when a different app turns up over a fullscreen
 * one, the fullscreen app STEPS DOWN and the new app is seen -- whoever opened
 * it, including an app that opened another app (a link in Discord, the browser
 * an OAuth login hands off to). The one exception is a launch made by a
 * SCRIPT: nothing asked for that app just now, so the fullscreen app is left
 * alone and the arrival is only announced.
 *
 * This file is where that decision is taken, because this is the only place
 * that reliably SEES an arrival. The compositor's `window.open` hook does not
 * fire for some apps at all (measured: a cold start logs nothing from it), so
 * "a window appeared behind the fullscreen one" is read from the client list
 * instead, which always answers.
 *
 * Launches the SHELL itself makes do not reach here: they step aside before the
 * window maps (GlobalStates.stepAsideFullscreen), which is what lets the new
 * app attach to the layout instead of inheriting the fullscreen frame. What is
 * left for this file is the arrival nobody clicked for.
 *
 * The announcement half is the part asked for on 2026-11-16 ("when a new
 * window is opened while in fullscreen, instead of minimizing the fullscreen,
 * give a small signal that something has opened in the background"): one small
 * card, top centre, naming the app, gone again after a few seconds. The app's
 * icon and its name, nothing else.
 *
 * Deliberately NOT the notification popup. That one is a queue with history,
 * sounds and an inbox behind it; this is a glance, and it must never be
 * mistaken for something that needs dismissing. It carries no buttons for the
 * same reason -- going to look is SUPER+Tab's or the overview's job, and this
 * surface is a picture, not a target.
 *
 * Overlay layer with an empty input mask: the layer-shell kind that renders
 * above a fullscreen client (that is why the task manager lives there too),
 * and it must never eat a click or take a key from the app underneath.
 */
Variants {
    model: Quickshell.screens

    PanelWindow {
        id: tell
        required property var modelData

        screen: tell.modelData
        color: "transparent"
        WlrLayershell.namespace: "quickshell:backgroundArrival"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0

        anchors {
            top: true
            left: true
            right: true
        }
        implicitHeight: card.height + 16
        // A card that is not up is not a surface to composite: the window
        // hides itself the moment the fade-out finishes, so nothing is left
        // mapping over a fullscreen game in between arrivals.
        visible: card.opacity > 0
        mask: Region { item: null }

        readonly property var monitor: Hyprland.monitorFor(tell.modelData)
        readonly property int monitorId: tell.monitor?.id ?? -1

        // ── What just arrived ───────────────────────────────────────────
        // { id, title, class } of the window the card is about, or null.
        property var arrival: null
        property int arrivalId: 0

        // ── Addresses already seen ──────────────────────────────────────
        // The arrival has to be a CHANGE in the client list, not a window
        // that was already there when the shell started: primed on the first
        // read, so logging in over a fullscreen app does not announce every
        // window on the desktop.
        property var known: ({})
        property bool primed: false

        function prime() {
            const next = ({});
            for (const w of (HyprlandData.windowList ?? []))
                next[w.address] = true;
            tell.known = next;
            tell.primed = true;
        }

        /**
         * A window just turned up behind a fullscreen one. Decide its fate.
         *
         * `floating` windows are skipped on purpose: a floating window renders
         * ABOVE a fullscreen tiled one, so the user already sees it -- a
         * chooser, a polkit prompt or the extension's Bitwarden popup must not
         * push the fullscreen app off the screen it is using.
         *
         * A newcomer that is itself fullscreen is skipped too: that is the
         * other case entirely (it covers the screen, and custom/general.lua
         * still demotes arrivals that take it over).
         */
        function scan() {
            const list = HyprlandData.windowList ?? [];
            if (!tell.primed) {
                tell.prime();
                return;
            }
            let fresh = null;
            const next = ({});
            for (const w of list) {
                next[w.address] = true;
                if (fresh === null && !tell.known[w.address])
                    fresh = w;
            }
            tell.known = next;
            if (fresh === null)
                return;
            if (fresh.monitor !== tell.monitorId)
                return;               // arrived on another monitor
            if (fresh.floating)
                return;               // already visible above the fullscreen
            if ((fresh.fullscreen ?? 0) !== 0)
                return;               // it took the screen itself
            // Is it actually hidden? Only when a fullscreen window on the SAME
            // workspace covers this monitor. Without this check every window
            // opened on an ordinary desktop would get a card as well.
            const cover = list.find(o => o.address !== fresh.address
                && o.monitor === tell.monitorId
                && o.workspace?.id === fresh.workspace?.id
                && (o.fullscreen ?? 0) !== 0);
            if (!cover)
                return;
            tell.decide(fresh, cover);
        }

        /**
         * Who opened this? A script's launch is announced; everything else
         * (a click, or an app that spawned another app) takes the screen.
         *
         * The question is asked of a small script rather than guessed from the
         * launch itself, because the answer lives in open.sh's registry and has
         * to be matched up the process tree -- see launch-source.sh. A pid that
         * cannot be read at all is answered "none", which is the app's own
         * spawn, and that is a hand-over too.
         */
        function decide(w, cover) {
            const pid = Number(w?.pid ?? 0);
            if (!(pid > 0)) {
                tell.handOver(w, cover);
                return;
            }
            tell.pending = { window: w, cover: cover };
            sourceProbe.running = false;
            sourceProbe.running = true;
        }

        // The arrival that is waiting for its answer. Only one at a time: two
        // windows mapping in one read is one decision each, and the second
        // question replaces the first, which is honest -- the second window is
        // the one now on top.
        property var pending: null

        Process {
            id: sourceProbe
            command: ["bash", `${Directories.scriptPath}/launch/launch-source.sh`,
                String(tell.pending?.pid ?? 0)]
            stdout: StdioCollector {
                onStreamFinished: {
                    const asked = tell.pending;
                    tell.pending = null;
                    if (!asked)
                        return;
                    const w = asked.window;
                    // A script's launch is the ONE answer that keeps the
                    // fullscreen app alone. "asked" is a click, "none" is an
                    // app's own spawn, and both hand the screen over.
                    // Said out loud, in the `[arrival]` vocabulary the rest of
                    // the shell logs in: "it opened behind the video" and "the
                    // video stepped down" are otherwise indistinguishable from
                    // a screenshot, and the source word is the whole reason
                    // this file asks the question at all.
                    console.log(`[arrival] ${String(w?.class ?? "?")} came from "${String(text).trim()}"`);
                    if (String(text).trim() === "script")
                        tell.show(w);
                    else
                        tell.handOver(w, asked.cover);
                }
            }
        }

        /**
         * The fullscreen app steps down and the newcomer comes to the front.
         *
         * The window that steps down is the one this arrival is actually behind
         * (`cover`, found in the same list read), NOT "whatever is fullscreen on
         * the active desktop": an arrival can land on a desktop the user is not
         * looking at, and reshaping a different screen's layout for it would be
         * the shell doing something nobody asked for.
         *
         * The three doors off a covered monitor are the ones
         * services/Notifications.qml and GlobalStates.stepAsideFullscreen use,
         * because a window can be covering the screen in three ways: maximized
         * (fs=1) un-sets `maximized`; a client's own fullscreen (fs=2 with a
         * client half) un-sets `fullscreen`; this desktop's cover (fs=2, no
         * client half) clears `fullscreen_state`.
         *
         * Every dispatch NAMES its window, through GlobalStates.luaWindow:
         * this build rejects the `"address:0x..."` selector and drops the
         * dispatch without a word, so "act on the focused window" is not a
         * promise this code can keep -- and here it would be the wrong window
         * anyway, since the newcomer has the focus by the time this runs.
         *
         * The focus comes last and comes AGAIN. A focus dispatch that names a
         * window under a fullscreen one is accepted and then ignored -- measured
         * 2026-12-14: "ok" from the compositor, focus unmoved -- so the one
         * attempt made here in the same breath as the fullscreen change can
         * arrive before the cover has actually let go. askForFocus keeps asking
         * a beat later until the window is really up.
         */
        function handOver(w, cover) {
            const addr = String(w?.address ?? "");
            const coverAddr = String(cover?.address ?? "");
            console.log(`[arrival] handing the screen to ${String(w?.class ?? "?")} ${addr}`);
            if (coverAddr.length > 0) {
                const fs = Number(cover.fullscreen ?? 0);
                const clientHalf = Number(cover.fullscreenClient ?? 0);
                const target = `window = ${GlobalStates.luaWindow(coverAddr)}`;
                if (fs === 1)
                    GlobalStates.hyprDispatch(`hl.dsp.window.fullscreen({ ${target}, mode = "maximized", action = "unset" })`);
                else if (clientHalf !== 0)
                    GlobalStates.hyprDispatch(`hl.dsp.window.fullscreen({ ${target}, mode = "fullscreen", action = "unset" })`);
                else
                    GlobalStates.hyprDispatch(`hl.dsp.window.fullscreen_state({ ${target}, internal = 0, client = 0, action = "set" })`);
            }
            if (addr.length > 0) {
                tell.focusTarget = addr;
                tell.focusTries = 6;
                focusRetry.restart();
            }
        }

        // The window the hand-over still owes the screen to, and how many more
        // times it may ask. Empty when nothing is owed.
        property string focusTarget: ""
        property int focusTries: 0

        /** Ask a beat later, until the newcomer really is the focused window. */
        function askForFocus() {
            const addr = tell.focusTarget;
            if (addr.length === 0 || tell.focusTries <= 0) {
                focusRetry.stop();
                return;
            }
            if (String(HyprlandData.activeWindow?.address ?? "") === addr) {
                focusRetry.stop();
                tell.focusTarget = "";
                return;
            }
            tell.focusTries -= 1;
            GlobalStates.hyprDispatch(`hl.dsp.focus({ window = ${GlobalStates.luaWindow(addr)} })`);
        }

        // 120 ms is a couple of frames of the fullscreen change settling; six
        // tries is about three quarters of a second, after which it gives up
        // quietly rather than keep pulling the user's focus around.
        Timer {
            id: focusRetry
            interval: 120
            repeat: true
            onTriggered: tell.askForFocus()
        }

        function show(w) {
            tell.arrivalId += 1;
            tell.arrival = {
                id: tell.arrivalId,
                title: String(w.title ?? ""),
                class: String(w.class ?? ""),
            };
            enterAnim.restart();
            holdTimer.restart();
        }

        function dismiss() {
            exitAnim.restart();
            tell.arrival = null;
        }

        Connections {
            target: HyprlandData
            function onWindowListChanged() { tell.scan() }
        }

        // The card stays a beat longer than it takes to read two short lines.
        Timer {
            id: holdTimer
            interval: 3800
            onTriggered: tell.dismiss()
        }

        SequentialAnimation {
            id: enterAnim
            ParallelAnimation {
                NumberAnimation {
                    target: card
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: 170
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: slide
                    property: "y"
                    from: -10
                    to: 0
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }
        }

        SequentialAnimation {
            id: exitAnim
            ParallelAnimation {
                NumberAnimation {
                    target: card
                    property: "opacity"
                    to: 0
                    duration: 240
                    easing.type: Easing.InCubic
                }
                NumberAnimation {
                    target: slide
                    property: "y"
                    to: -6
                    duration: 240
                    easing.type: Easing.InCubic
                }
            }
        }

        // ── The card ────────────────────────────────────────────────────
        // A single row, pill-shaped, on the popup surface token so it reads as
        // part of the shell's card family rather than as a system banner.
        //
        // ONE LABEL, THE APP'S NAME (2026-11-17). It used to carry the window
        // title under the name and shrink to a fixed width, which is how a
        // "kitty" arrival came up as "kitty / ki..." -- the second line was
        // information nobody asked for at a glance, and the first one was cut
        // off to make room for it. What a background arrival has to say is
        // which app is now open behind the fullscreen thing; the title is what
        // the app's own tab bar is for.
        //
        // The width follows the name, so the pill is short for "kitty" and long
        // for something like "Visual Studio Code" -- and only a name too long
        // for the screen it is on gets an ellipsis, at the screen's edge rather
        // than at an arbitrary fixed width.
        Rectangle {
            id: card

            readonly property var entry: tell.arrival
                ? DesktopEntries.heuristicLookup(tell.arrival.class)
                : null
            readonly property string appName: card.entry?.name ?? tell.arrival?.class ?? ""

            // Everything in the pill that is not the name: the row's left and
            // right margins, the icon and the gap after it, plus the slack that
            // keeps the name from touching the rounded end.
            readonly property real chrome: 11 + 36 + 12 + 20 + 14
            readonly property real nameWidth: Math.ceil(nameLabel.implicitWidth)
            // The most the pill may take before it would run off the screen.
            readonly property real maxWidth: Math.max(120, tell.width - 48)

            anchors.top: parent.top
            anchors.topMargin: 16
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(card.nameWidth + card.chrome, card.maxWidth)
            height: 58
            radius: Appearance.rounding.full
            color: Appearance.colors.colSurfaceContainerHigh
            border.width: 1
            border.color: Appearance.colors.colOutlineVariant
            opacity: 0

            transform: Translate { id: slide; y: -10 }

            RowLayout {
                id: content
                anchors.fill: parent
                anchors.leftMargin: 11
                anchors.rightMargin: 20
                spacing: 12

                Rectangle {
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    Layout.alignment: Qt.AlignVCenter
                    radius: Appearance.rounding.normal
                    color: Appearance.colors.colSurfaceContainerHighest

                    AppIcon {
                        anchors.centerIn: parent
                        implicitSize: 22
                        source: card.entry?.icon ?? "application-x-executable"
                    }
                }

                StyledText {
                    id: nameLabel
                    Layout.alignment: Qt.AlignVCenter
                    // Not `fillWidth`: a filled child reports the space it was
                    // given, not the space its words need, and that is what made
                    // the pill measure itself too narrow to hold the name.
                    Layout.maximumWidth: Math.max(60, card.maxWidth - card.chrome)
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colOnSurface
                    elide: Text.ElideRight
                    text: card.appName
                }
            }
        }
    }
}
