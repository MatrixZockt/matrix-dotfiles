import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root
    property string protectionMessage: ""
    property var focusedScreen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name)

    property string currentIndicator: "volume"

    // ── The volume tell ──────────────────────────────────────────────────
    //
    // Volume stays on the bar's own indication line (StatusSignal.meter), and
    // that is its ONLY tell while the bar is on screen: two displays of one
    // number is noise. What was missing was the case where there is no bar to
    // read -- auto-hide and a fullscreen client both take it away, and those are
    // exactly the moments the volume keys get used. There, a pill drops out of
    // the top edge with the same motion, surface, shadow and curve as the
    // dictation tell (DictationIndicator.qml), so a volume step speaks the
    // language this desktop already uses for "something is happening" over a
    // window instead of inventing a second one.
    //
    // Never focusable (WlrKeyboardFocus.None, empty mask): the whole point is
    // that you keep pressing the keys while it is up.
    property bool volumeShown: false
    // Changes are ignored for a moment after the sink ITSELF changes. A sink
    // appearing (login, a headset connecting, a device switch) reports its
    // volume as a "change", and a pill flashing at every login is not feedback.
    property bool volumeSettling: true
    readonly property int volumeTellMs: 1300
    // The last step, kept only long enough to be read: turning the volume up
    // and turning it down used to look identical, so the pill carries the sign
    // and the size of the step next to the percentage.
    //
    // Whether the bar is on screen comes from the file Bar.qml already publishes
    // for the compositor's gestures (ii-bar-visible.json -- the same one the
    // dictation tell reads), so "is there a bar to read?" is answered by the bar
    // itself rather than guessed from window geometry.
    readonly property string barStatePath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp")
        + "/ii-bar-visible.json"
    property bool barOnScreen: true
    // The pill exists ONLY for a covered screen. If the bar is visible it is
    // already telling you the volume on its own indication line, and a second
    // tell for the same number is noise -- the same rule the dictation tell
    // follows (DictationIndicator.qml: a live dictation shows in the bar's pill
    // when the bar is there, and in a dropped pill only when it is not).
    // REQUESTED 2026-12-15: "the small notification bar showing what the volume
    // is does not come down anymore when changing the volume separately".
    //
    // It USED to be gated on `!barOnScreen`: while the bar was up, the volume
    // was only reported on the bar's own indication line, and no pill dropped.
    // That is why the tell went missing -- a volume change made anywhere other
    // than the bar (the headset's own wheel or buttons, another app, a
    // workspace with the bar visible) showed nothing that dropped down.
    //
    // The pill is shown for every volume change now, bar or no bar. The line on
    // the bar stays as well: it is the in-place reading, the pill is the tell.
    readonly property bool volumeTellWanted: volumeShown

    property real volumeDelta: 0
    property real volumeLast: Audio.currentVolume()
    // The level as a BINDING, so the step is measured when the value has
    // actually changed. Reading Audio.currentVolume() inside the sink's
    // volumeChanged signal measured the old value and every step came out as
    // zero, which is a direction chip that never appears.
    property real volumeObserved: Audio.currentVolume()

    onVolumeObservedChanged: {
        const step = volumeObserved - volumeLast;
        if (Math.abs(step) > 0.0005) {
            volumeDelta = step;
            volumeDeltaClear.restart();
        }
        volumeLast = volumeObserved;
    }
    // The mode notice is the one card that stays up for seconds after the
    // switch (see triggerOsd: the configured time plus 4s for the hardware
    // rows to settle and be read). It is therefore the one that has to be
    // dismissable by carrying on with the desktop.
    readonly property bool noticeMode: root.currentIndicator === "performanceMode"
    property var indicators: [
        {
            id: "volume",
            sourceUrl: "indicators/VolumeIndicator.qml"
        },
        {
            id: "brightness",
            sourceUrl: "indicators/BrightnessIndicator.qml"
        },
        {
            id: "gamma",
            sourceUrl: "indicators/GammaIndicator.qml"
        },
        {
            id: "performanceMode",
            sourceUrl: "indicators/PerformanceModeIndicator.qml"
        },
    ]

    function triggerOsd() {
        GlobalStates.osdVolumeOpen = true;
        // The mode notice is a small table, not a bar: four measurements to
        // read, and the two slowest are hardware -- the graphics ceiling and
        // the CPU package cap, which follow a switch by 90-400 ms and
        // 390-650 ms respectively (measured 2026-10-12; the cap used to take
        // 3.0-5.3 s before a switch asked power-autoswitch to converge). The
        // card re-reads over that stretch -- its own schedule runs to 4.5 s --
        // so it has to still be on screen afterwards to be read: the
        // configured time plus enough for the last values to land and be
        // looked at. A volume step is glanced at; this is read. Assigned
        // rather than bound, because the value now depends on WHICH indicator
        // is showing.
        osdTimeout.interval = Config.options.osd.timeout
            + (root.currentIndicator === "performanceMode" ? 4000 : 0);
        osdTimeout.restart();
    }

    Timer {
        id: osdTimeout
        interval: Config.options.osd.timeout
        repeat: false
        running: false
        onTriggered: {
            GlobalStates.osdVolumeOpen = false;
            root.protectionMessage = "";
        }
    }

    Connections {
        target: Brightness
        function onBrightnessChanged() {
            // Brightness feedback rides the bar's indication line now (the
            // meter face, services/StatusSignal): the bar fills to the value
            // instead of a capsule dropping in. The floating OSD stays for
            // gamma only.
            root.protectionMessage = "";
            StatusSignal.meter("brightness", Brightness.brightnessFraction());
        }
    }

    Connections {
        target: Hyprsunset
        function onGammaChangeAttempt() {
            root.protectionMessage = "";
            root.currentIndicator = "gamma";
            root.triggerOsd();
        }
    }

    Timer {
        id: volumeSettleTimer
        interval: 3000
        running: true
        onTriggered: root.volumeSettling = false
    }
    Timer {
        id: volumeTellTimer
        interval: root.volumeTellMs
        repeat: false
        // Every step re-arms this, so holding the volume key keeps the pill up
        // and it lifts exactly one beat after the last press.
        onTriggered: root.volumeShown = false
    }

    function showVolumeTell() {
        if (!Audio.ready)
            return;
        root.volumeShown = true;
        volumeTellTimer.restart();
    }

    Timer {
        id: volumeDeltaClear
        interval: 1100
        onTriggered: root.volumeDelta = 0
    }

    FileView {
        id: barState
        path: root.barStatePath
        watchChanges: false
        printErrors: false
    }

    // Twice a second is enough for a file the bar rewrites on every show, hide
    // and resize, and it costs one small read (the dictation tell polls the same
    // file at the same order of rate).
    Timer {
        interval: 500
        repeat: true
        running: true
        onTriggered: {
            barState.reload();
            root.ingestBarState(barState.text());
        }
    }

    function ingestBarState(raw) {
        if (!raw)
            return;
        try {
            const d = JSON.parse(raw);
            // A stale file is not a reason to move anything: the last thing it
            // said was said while the bar was still where it says it was.
            if (Math.abs(Date.now() / 1000 - (d.ts ?? 0)) > 10)
                return;
            root.barOnScreen = d.visible === true;
        } catch (e) {
            // Mid-write; the next poll is whole.
        }
    }

    Connections {
        // Both, not either: the bar's indication line is where volume has always
        // been readable in place, and the pill is the part that is visible when
        // the bar is not. Dropping the line to make room for the pill was a
        // change nobody asked for.
        target: Audio.sink?.audio ?? null
        function onVolumeChanged() {
            if (!Audio.ready)
                return;
            StatusSignal.meter("volume", Audio.currentVolume());
            if (!root.volumeSettling)
                root.showVolumeTell();
        }
        function onMutedChanged() {
            if (!Audio.ready)
                return;
            StatusSignal.meter("volume", Audio.currentVolume());
            if (!root.volumeSettling)
                root.showVolumeTell();
        }
    }

    Connections {
        // Listen to protection triggers
        target: Audio
        // A sink that is APPEARING is not a volume the user turned: hide the
        // pill and ignore changes until the node has settled.
        function onSinkChanged() {
            root.volumeShown = false;
            root.volumeSettling = true;
            volumeSettleTimer.restart();
        }
        function onSinkProtectionTriggered(reason) {
            root.protectionMessage = reason;
            root.currentIndicator = "volume";
            root.triggerOsd();
        }
    }

    Connections {
        // A power-mode switch, announced.
        //
        // Reported from PowerMode's own record of the change rather than from
        // whichever control made it (the island's three buttons, the settings
        // page, an edit of config.json): the service is the one place all of
        // them pass through, and it is also the only place that still knows
        // what the machine was on a moment before (see PowerMode.lastChange
        // and changeSeq).
        target: PowerMode
        function onChangeSeqChanged() {
            root.currentIndicator = "performanceMode";
            root.triggerOsd();
        }
    }

    Loader {
        id: osdLoader
        active: GlobalStates.osdVolumeOpen

        sourceComponent: PanelWindow {
            id: osdRoot
            color: "transparent"

            Connections {
                target: root
                function onFocusedScreenChanged() {
                    osdRoot.screen = root.focusedScreen;
                }
            }

            WlrLayershell.namespace: "quickshell:onScreenDisplay"
            WlrLayershell.layer: WlrLayer.Overlay
            // ── Full screen while the notice is up, and only then ──────────
            // A click that lands anywhere else on the desktop never reaches
            // this surface: the window was the size of the card and its input
            // region was the card too, so the only way to make the notice go
            // early was to wait it out. Covering the screen (minus the bar, so
            // the strip keeps its clicks) with a press-to-close catcher gives
            // the click somewhere to land.
            //
            // Deliberately NOT applied to the volume/brightness OSDs: those are
            // glanced at and gone in a second, and eating a click during a
            // volume change would be worse than the card staying.
            anchors {
                top: !Config.options.bar.bottom || root.noticeMode
                bottom: Config.options.bar.bottom || root.noticeMode
                left: root.noticeMode
                right: root.noticeMode
            }
            mask: Region {
                item: root.noticeMode ? noticeClickCatcher : osdValuesWrapper
            }

            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0
            margins {
                top: Appearance.sizes.barHeight
                bottom: Appearance.sizes.barHeight
            }

            implicitWidth: columnLayout.implicitWidth
            implicitHeight: columnLayout.implicitHeight
            visible: osdLoader.active

            // One press, anywhere, closes it. Declared before the column so
            // the card and its own hover/press handling stay on top.
            MouseArea {
                id: noticeClickCatcher
                anchors.fill: parent
                enabled: root.noticeMode
                onClicked: GlobalStates.osdVolumeOpen = false
            }

            ColumnLayout {
                id: columnLayout
                anchors.horizontalCenter: parent.horizontalCenter

                Item {
                    id: osdValuesWrapper
                    // Extra space for shadow
                    implicitHeight: contentColumnLayout.implicitHeight
                    implicitWidth: contentColumnLayout.implicitWidth
                    clip: true

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: GlobalStates.osdVolumeOpen = false
                        // A press is a request too, and the notice can be
                        // clicked before the pointer has settled on it.
                        onPressed: GlobalStates.osdVolumeOpen = false
                    }

                    Column {
                        id: contentColumnLayout
                        anchors {
                            top: parent.top
                            left: parent.left
                            right: parent.right
                        }
                        spacing: 0

                        Loader {
                            id: osdIndicatorLoader
                            source: root.indicators.find(i => i.id === root.currentIndicator)?.sourceUrl
                        }

                        Item {
                            id: protectionMessageWrapper
                            anchors.horizontalCenter: parent.horizontalCenter
                            implicitHeight: protectionMessageBackground.implicitHeight
                            implicitWidth: protectionMessageBackground.implicitWidth
                            opacity: root.protectionMessage !== "" ? 1 : 0

                            StyledRectangularShadow {
                                target: protectionMessageBackground
                            }
                            Rectangle {
                                id: protectionMessageBackground
                                anchors.centerIn: parent
                                color: Appearance.m3colors.m3error
                                property real padding: 10
                                implicitHeight: protectionMessageRowLayout.implicitHeight + padding * 2
                                implicitWidth: protectionMessageRowLayout.implicitWidth + padding * 2
                                radius: Appearance.rounding.normal

                                RowLayout {
                                    id: protectionMessageRowLayout
                                    anchors.centerIn: parent
                                    MaterialSymbol {
                                        id: protectionMessageIcon
                                        text: "dangerous"
                                        iconSize: Appearance.font.pixelSize.hugeass
                                        color: Appearance.m3colors.m3onError
                                    }
                                    StyledText {
                                        id: protectionMessageTextWidget
                                        horizontalAlignment: Text.AlignHCenter
                                        color: Appearance.m3colors.m3onError
                                        wrapMode: Text.Wrap
                                        text: root.protectionMessage
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── The volume pill, dropped from the top edge ───────────────────────
    //
    // Geometry and motion are copied from the dictation tell
    // (DictationIndicator.qml), not invented: a full-width surface so the pill
    // can be centred (a layer-shell surface has no horizontal centre anchor), a
    // few pixels of top margin so the shadow has room, and the same y/opacity
    // pair on the same bezier, so the two pills read as one mechanism rather
    // than two animations that happen to both be vertical.
    //
    // Empty mask, no keyboard focus: the volume keys keep working underneath,
    // which is the entire point of showing this without a pointer.
    PanelWindow {
        id: volumeDrop
        screen: root.focusedScreen
        color: "transparent"

        WlrLayershell.namespace: "quickshell:volumeTell"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0

        anchors {
            top: true
            left: true
            right: true
        }
        // Clear of the bar when the bar is there. At margin 6 the pill landed
        // squarely on the bar and hid the icons and tabs behind it, which is
        // the opposite of a tell: it covered the thing it was adding to.
        margins.top: 6 + (root.barOnScreen ? Appearance.sizes.barHeight : 0)
        implicitHeight: volumePill.height + 10
        // Never takes a click: everything under it stays live.
        mask: Region { item: null }
        // Kept mapped through the lift, so the pill does not vanish mid-animation.
        visible: root.volumeTellWanted || volumePill.opacity > 0.01

        Connections {
            target: root
            function onVolumeTellWantedChanged() {
                if (root.volumeTellWanted) {
                    volumeLift.stop();
                    volumeDropAnim.restart();
                } else {
                    volumeDropAnim.stop();
                    volumeLift.restart();
                }
            }
        }

        // A reload mid-volume (or a tell restored while already up) has no
        // animation to ride, so it is simply placed where it belongs.
        Component.onCompleted: {
            volumePill.y = root.volumeTellWanted ? 0 : -volumePill.height;
            volumePill.opacity = root.volumeTellWanted ? 1 : 0;
        }

        ParallelAnimation {
            id: volumeDropAnim
            NumberAnimation {
                target: volumePill
                property: "y"
                from: -volumePill.height
                to: 0
                duration: 180
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.15, 1.35, 0.4, 1.0]
            }
            NumberAnimation {
                target: volumePill
                property: "opacity"
                from: 0
                to: 1
                duration: 130
                easing.type: Easing.OutCubic
            }
        }

        ParallelAnimation {
            id: volumeLift
            NumberAnimation {
                target: volumePill
                property: "y"
                to: -volumePill.height
                duration: 150
                easing.type: Easing.InCubic
            }
            NumberAnimation {
                target: volumePill
                property: "opacity"
                to: 0
                duration: 150
                easing.type: Easing.InCubic
            }
        }

        StyledRectangularShadow {
            target: volumePill
            opacity: volumePill.opacity
        }

        Rectangle {
            id: volumePill
            anchors.horizontalCenter: parent.horizontalCenter
            y: -height
            opacity: 0
            implicitWidth: volumeRow.implicitWidth + 26
            implicitHeight: 36
            radius: Appearance.rounding.normal
            color: Appearance.colors.colBackgroundSurfaceContainer

            Row {
                id: volumeRow
                anchors.centerIn: parent
                spacing: 9

                // The glyph reflects the LEVEL, the way the bar's OSD always
                // has, so the shape alone says where the volume is.
                MaterialSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: (Audio.sink?.audio?.muted ?? false) ? "volume_off"
                        : Audio.currentVolume() <= 0.001 ? "volume_mute"
                        : Audio.currentVolume() < 0.5 ? "volume_down"
                        : "volume_up"
                    iconSize: 18
                    color: Appearance.colors.colOnSurface
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    font.pixelSize: Appearance.font.pixelSize.smallie
                    color: Appearance.colors.colOnSurface
                    text: Translation.tr("Volume")
                }

                // The theme's own progress bar, not a hand-drawn rectangle:
                // primary against the M3 container track, so it is the same
                // bar the rest of the shell draws.
                StyledProgressBar {
                    anchors.verticalCenter: parent.verticalCenter
                    valueBarWidth: 72
                    valueBarHeight: 4
                    value: Audio.currentVolume()
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    font.pixelSize: Appearance.font.pixelSize.smallie
                    font.weight: 600
                    color: Appearance.colors.colOnSurface
                    text: Math.round(Audio.currentVolume() * 100) + "%"
                }

                // Direction chip: which way the last step went, and how big it
                // was. Kept laid out while hidden (opacity, not visible) so the
                // pill does not change width as it appears.
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1
                    opacity: Math.abs(root.volumeDelta) > 0.001 ? 1 : 0
                    Behavior on opacity {
                        NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                    }

                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.volumeDelta > 0 ? "arrow_upward" : "arrow_downward"
                        iconSize: 14
                        color: root.volumeDelta > 0 ? Appearance.colors.colPrimary
                            : Appearance.colors.colError
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        text: Math.max(1, Math.round(Math.abs(root.volumeDelta) * 100))
                        color: root.volumeDelta > 0 ? Appearance.colors.colPrimary
                            : Appearance.colors.colError
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "osdVolume"

        // Which indicator is up, and whether the OSD is up at all -- the same
        // "read it without a pointer" affordance the services keep, because a
        // card that failed to load and a card nobody triggered look identical
        // in a screenshot of the rest of the screen.
        function state(): string {
            return `indicator=${root.currentIndicator} open=${GlobalStates.osdVolumeOpen} timeout=${osdTimeout.interval} volumeTell=${root.volumeTellWanted} delta=${root.volumeDelta} settling=${root.volumeSettling} bar=${root.barOnScreen}`;
        }

        // The volume pill, triggerable without a keypress so its geometry and
        // content can be checked from a script (the same reason `trigger`
        // exists for the OSD itself).
        function volumeTellShow(): void {
            root.showVolumeTell();
        }

        function trigger() {
            root.triggerOsd();
        }

        function hide() {
            GlobalStates.osdVolumeOpen = false;
        }

        function toggle() {
            GlobalStates.osdVolumeOpen = !GlobalStates.osdVolumeOpen;
        }
    }
    GlobalShortcut {
        name: "osdVolumeTrigger"
        description: "Triggers volume OSD on press"

        onPressed: {
            root.triggerOsd();
        }
    }
    GlobalShortcut {
        name: "osdVolumeHide"
        description: "Hides volume OSD on press"

        onPressed: {
            GlobalStates.osdVolumeOpen = false;
        }
    }
}
