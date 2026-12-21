import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

/**
 * Full-desktop live translation HUD.
 *
 * REQUESTED (2026-12-12): "i dont want a screenshot with SUPER and t but instead
 * i want there to be the same style as if the recording is started, it shows a
 * border around the entire desktop and a small 'translating' label in the top
 * right where i can also change the translation language ... (downloading it
 * offline should also be possible and deleting them from a popup menu from the
 * small box in the top right shown)".
 *
 * So this is deliberately NOT a window and NOT a screenshot flow:
 *   * a border around the whole output, the way region recording draws one;
 *   * one small chip in the top-right corner that says what is happening;
 *   * the chip opens a menu that changes the target language, downloads that
 *     language for offline use, or deletes a downloaded one.
 *
 * The translation itself is done by Kizurium (see
 * scripts/translate/kizurium-live.sh for why it is launched through a wrapper).
 * This file only drives and draws it: the session is a separate process, so it
 * survives a shell reload and can be stopped from the chip or from the key.
 *
 * Input: the surface must never steal a click from the desktop it is covering.
 * PanelWindow's mask is the input region, so it is set to the chip/panel item
 * alone -- everywhere else the surface is click-through, and the border items
 * sit outside the mask entirely.
 */
Scope {
    id: root

    readonly property string script: Directories.scriptPath + "/translate/kizurium-live.sh"
    readonly property string storeRoot: Quickshell.env("HOME")
        + "/.local/share/kizurium-translator/bergamot-models"

    // Mirrors the wrapper's pid file, refreshed by `status` below.
    property bool active: false
    property string target: "ja"
    // "auto" is the app's detect-the-language setting.
    property string source: "auto"
    // The session's own state, read from its log: while it has no cards on
    // screen it is still reading the screen, and the chip says so with a
    // spinner instead of a dot that pretends something is already happening.
    // "shown" once it has cards up.
    property string phase: "waiting"
    // Which half of the menu is showing: "to" (target) or "from" (source).
    property string menuTab: "to"
    property string notice: ""
    // Set while an install/delete is running, so the menu can say what it is
    // doing instead of appearing frozen.
    property string busy: ""

    // `bt` is the code Mozilla's Bergamot catalogue uses for the language; it
    // differs from Google's for Chinese (zh-Hans). Offline packs come in two
    // directions, and they are NOT interchangeable: "en-ja" translates English
    // into Japanese, "ja-en" translates Japanese into English. The menu keeps
    // both, because a screen you are reading may be either.
    readonly property var languages: [
        { code: "en", bt: "en", label: "English", native: "English" },
        { code: "ja", bt: "ja", label: "Japanese", native: "日本語" },
        { code: "ko", bt: "ko", label: "Korean", native: "한국어" },
        { code: "zh", bt: "zh-Hans", label: "Chinese", native: "中文" },
        { code: "de", bt: "de", label: "German", native: "Deutsch" },
        { code: "fr", bt: "fr", label: "French", native: "Français" },
        { code: "es", bt: "es", label: "Spanish", native: "Español" },
        { code: "pt", bt: "pt", label: "Portuguese", native: "Português" },
        { code: "it", bt: "it", label: "Italian", native: "Italiano" },
        { code: "ru", bt: "ru", label: "Russian", native: "Русский" },
        { code: "tr", bt: "tr", label: "Turkish", native: "Türkçe" }
    ]

    function labelFor(code) {
        for (var i = 0; i < languages.length; i++)
            if (languages[i].code === code)
                return languages[i].native;
        return code.toUpperCase();
    }

    function entryFor(code) {
        for (var i = 0; i < languages.length; i++)
            if (languages[i].code === code)
                return languages[i];
        return null;
    }

    // The two pack names for one language, in the order the menu uses them.
    // English is the pivot language of every pack, so it has no "en-en" or
    // "en-en" pair of its own; it uses the network backend.
    function toPair(code) {
        const e = root.entryFor(code);
        return e && code !== "en" ? "en-" + e.bt : "";
    }
    function fromPair(code) {
        const e = root.entryFor(code);
        return e && code !== "en" ? e.bt + "-en" : "";
    }

    // ── Talking to the session process ──────────────────────────────────────
    Process {
        id: statusProc
        command: ["bash", "-c", root.script + " status"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = this.text.trim();
                root.active = t.indexOf("running") === 0;
                const m = /pid=(\d+)/.exec(t);
                const pid = m ? m[1] : "";
                if (pid !== root.sessionPid) {
                    root.sessionPid = pid;
                    if (pid !== "") {
                        root.chipShown = false;
                        raiseTimer.stop();
                        raiseTimer.start();
                    }
                }
            }
        }
    }

    property string sessionPid: ""
    // The chip window is only mapped once the session's own overlay is up.
    property bool chipShown: false

    // Kizurium's overlay is a layer surface mapped after the shell, so it joins
    // the END of the overlay layer and lands ABOVE the chip (measured with
    // `hyprctl layers`). It means to be click-through, but its empty input region
    // does not survive GTK4's per-frame recomputation, so a chip below it never
    // sees a click.
    //
    // Layer order is map order. So the chip window is mapped once the session's
    // own overlay is already up -- never remapped: hiding and showing an
    // already-mapped window was tried and that window then took no input at all,
    // while a single late map keeps it above Kizurium and clickable. Each
    // language change starts a new session, hence a new (late) map.
    Timer {
        id: raiseTimer
        interval: 1800
        onTriggered: root.chipShown = root.active
    }

    // The session is a separate process, so the one authority on whether it is
    // live is the process itself. Polling is cheap (one short shell command) and
    // it keeps the HUD honest after a crash, a logout, or a start from the key
    // while the shell was reloading.
    Timer {
        interval: 1200
        repeat: true
        running: true
        onTriggered: if (!statusProc.running) statusProc.running = true
    }

    // The menu speaks in languages; the session speaks in a target, a source,
    // and only accepts a full restart. `from` is optional so the To tab can
    // keep the source the user chose in the From tab.
    function restartWith(code, from) {
        root.target = code;
        if (from !== undefined && from !== "")
            root.source = from;
        root.phase = "waiting";
        root.notice = "";
        root.busy = "Switching to " + root.labelFor(code) + "…";
        applyProc.command = ["bash", "-c",
            root.script + " stop; " + root.script + " start "
            + code + " " + root.source];
        applyProc.running = true;
    }

    // Which Bergamot pack the row under the cursor needs: "to" means the
    // English→language model, "from" the language→English one.
    function packFor(code) {
        return root.menuTab === "to" ? root.toPair(code) : root.fromPair(code);
    }

    function isPicked(code) {
        return root.menuTab === "to" ? code === root.target : code === root.source;
    }

    // The session's target/source live in its config file, and the menu has to
    // open showing what is actually running rather than what this file
    // defaults to -- the session outlives a shell reload.
    Process {
        id: cfgRead
        running: true
        command: ["bash", "-c",
            "awk -F'\"' '/^target/{print \"target=\" $2} /^source/{print \"source=\" $2}' "
            + "\"$HOME/.config/kizurium-translator/config.toml\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = this.text.split("\n");
                for (var i = 0; i < lines.length; i++) {
                    const t = lines[i].trim();
                    if (t.indexOf("target=") === 0 && t.length > 7)
                        root.target = t.slice(7);
                    else if (t.indexOf("source=") === 0 && t.length > 7)
                        root.source = t.slice(7);
                }
            }
        }
    }

    // Whether the last thing the session did was put cards on screen or ask the
    // network for a translation. One short read of the tail of its log, which
    // already records both.
    Process {
        id: phaseProc
        command: ["bash", "-c",
            "tail -n 120 \"$HOME/.local/state/kizurium-translator/live-hud.log\" 2>/dev/null"
            + " | grep -E 'category=|shown=' | tail -1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = this.text.trim();
                if (t === "") return;
                // `shown=52/55 cards=...` is the session reporting cards up.
                root.phase = t.indexOf("shown=") >= 0 ? "shown" : "waiting";
            }
        }
    }

    Timer {
        interval: 900
        repeat: true
        running: root.active
        onTriggered: if (!phaseProc.running) phaseProc.running = true
    }

    // Language packs: Kizurium ships Mozilla Bergamot models per pair, and each
    // is a directory under bergamot-models. `--bergamot-install` fetches one and
    // verifies it against the model repository's checksum; deleting the
    // directory removes it, which is exactly what `--bergamot-remove` does but
    // without needing a second CLI call to be spelled out here.
    Process {
        id: applyProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.notice = this.text.trim().split("\n").slice(-1)[0] ?? "";
                root.busy = "";
                qmCheck.running = true;
            }
        }
        stderr: StdioCollector {
            onStreamFinished: if (this.text.trim() !== "") root.busy = ""
        }
    }

    Process {
        id: packProc
        stdout: StdioCollector {
            onStreamFinished: {
                const tail = this.text.trim().split("\n").slice(-1)[0] ?? "";
                root.notice = tail;
                root.busy = "";
                qmCheck.running = true;
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (this.text.trim() !== "")
                    root.notice = this.text.trim().split("\n").slice(-1)[0];
                root.busy = "";
                qmCheck.running = true;
            }
        }
    }

    // Which targets are already on disk. One `test -d` per language is boring
    // and exact; the alternative was parsing a status command's prose.
    property var downloaded: ({})
    Process {
        id: qmCheck
        running: true
        command: ["bash", "-c",
            "cd \"" + root.storeRoot + "\" 2>/dev/null || exit 0; "
            + "for d in en-* *-en; do [ -d \"$d\" ] && echo \"$d\"; done; true"]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = {};
                const lines = this.text.split("\n");
                for (var i = 0; i < lines.length; i++) {
                    const c = lines[i].trim();
                    if (c !== "") out[c] = true;
                }
                root.downloaded = out;
            }
        }
    }

    // `pair` is a Bergamot model name, e.g. "en-ja" or "ja-en".
    function download(pair) {
        root.busy = "Downloading " + pair + " for offline use…";
        // The Bergamot runtime is what actually runs these models; installing it
        // is idempotent and only needed once, so it rides along with the first
        // pack instead of being a separate step the user has to know about.
        packProc.command = ["bash", "-c",
            "KIZURIUM_TRANSLATOR=1 kizurium-translator --bergamot-runtime-install >/dev/null 2>&1; "
            + "kizurium-translator --bergamot-install " + pair];
        packProc.running = true;
    }

    function remove(pair) {
        root.busy = "Deleting " + pair + "…";
        packProc.command = ["bash", "-c",
            "rm -rf \"" + root.storeRoot + "/" + pair + "\" && echo 'Deleted " + pair + "'"];
        packProc.running = true;
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData
            color: "transparent"

            WlrLayershell.namespace: "quickshell:liveTranslate"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0

            anchors {
                top: true
                left: true
                right: true
                bottom: true
            }

            visible: root.active
            // A pure marker. It draws the border and nothing else, so it must
            // never take a click: the desktop underneath keeps every press.
            mask: Region { item: null }

            readonly property var monitor: Hyprland.monitorFor(win.modelData)
            readonly property bool focused: !!win.monitor
                && Hyprland.focusedMonitor?.name === win.monitor.name
            readonly property color accent: Appearance.colors.colPrimary

            // ── The border ─────────────────────────────────────────────────
            // Four 2px edges over the whole output: the same tell as a running
            // region recording, so "the screen is being watched" reads the same
            // both times.
            Repeater {
                model: [
                    { t: true, l: true, r: true, b: false },   // top
                    { t: false, l: true, r: true, b: true },   // bottom
                    { t: true, l: true, r: false, b: true },   // left
                    { t: true, l: false, r: true, b: true }    // right
                ]
                Rectangle {
                    required property var modelData
                    anchors.top: modelData.t ? parent.top : undefined
                    anchors.bottom: modelData.b ? parent.bottom : undefined
                    anchors.left: modelData.l ? parent.left : undefined
                    anchors.right: modelData.r ? parent.right : undefined
                    height: (modelData.t || modelData.b) ? 2 : undefined
                    width: (modelData.l || modelData.r) ? 2 : undefined
                    color: win.accent
                    opacity: win.focused ? 0.9 : 0.35
                }
            }

        }

    }

    // ── The chip, in a window of its own ───────────────────────────────────
    //
    // Its own Variants, not a second window in the border's: put both in one
    // delegate and only the last of them gets mapped (measured -- the border
    // surface simply stops appearing in `hyprctl layers`).
    Variants {
        model: Quickshell.screens

        //
        // Not carved out of the border surface with a mask. That was tried and
        // it does not take input here: the mask reports the right rectangle and
        // the surface settles at 1707x1067, yet clicks aimed at the chip fall
        // straight through to the window underneath -- with an item-derived
        // Region and with explicit x/y/width/height alike. A small anchored
        // window has its own rectangle as the input region, so the chip answers
        // the pointer without any masking at all.
        //
        // 56px from the top keeps it clear of the bar: while it sat at 31px a
        // click landed on the bar's tray instead of the chip (measured).
        PanelWindow {
            id: chipWin
            required property var modelData
            screen: modelData
            color: "transparent"

            WlrLayershell.namespace: "quickshell:liveTranslateChip"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0

            anchors {
                top: true
                right: true
            }
            margins {
                top: 56
                right: 14
            }

            visible: root.active && root.chipShown
            // Without an explicit mask the surface seems to take no pointer
            // input at all here: clicks on the chip reach nothing.
            mask: Region { item: hud }
            readonly property color accent: Appearance.colors.colPrimary
            implicitWidth: hud.implicitWidth
            implicitHeight: hud.implicitHeight

            property bool menuOpen: false

            Item {
                id: hud
                // Sized to whichever is wider, so opening the menu grows the
                // window to the right of the chip instead of shrinking it.
                implicitWidth: Math.max(chip.implicitWidth, menu.opened ? menu.width : 0)
                implicitHeight: chip.height + (menu.opened ? menu.height + 8 : 0)

                Rectangle {
                    id: chip
                    anchors.top: parent.top
                    anchors.right: parent.right
                    implicitWidth: chipRow.implicitWidth + 26
                    implicitHeight: 34
                    radius: Appearance.rounding.full
                    color: Appearance.colors.colBackgroundSurfaceContainer
                    border.width: 1
                    border.color: ColorUtils.transparentize(chipWin.accent, 0.6)

                    Row {
                        id: chipRow
                        anchors.centerIn: parent
                        spacing: 8

                        // While the session has nothing on screen it is
                        // reading, and reading takes seconds: a ring that
                        // turns says that, where a dot blinking on and off
                        // said nothing and looked like a glitch. Once cards
                        // are up the dot takes over and the ring goes away.
                        Item {
                            id: spinner
                            anchors.verticalCenter: parent.verticalCenter
                            width: 12
                            height: 12
                            visible: root.phase !== "shown"

                            Canvas {
                                anchors.fill: parent
                                onPaint: {
                                    const ctx = getContext("2d");
                                    ctx.reset();
                                    ctx.clearRect(0, 0, width, height);
                                    ctx.strokeStyle = chipWin.accent;
                                    ctx.lineWidth = 2;
                                    ctx.lineCap = "round";
                                    ctx.beginPath();
                                    ctx.arc(width / 2, height / 2, width / 2 - 1,
                                        -0.35 * Math.PI, 0.85 * Math.PI);
                                    ctx.stroke();
                                }
                                onWidthChanged: requestPaint()
                                onHeightChanged: requestPaint()
                                Connections {
                                    target: chipWin
                                    function onAccentChanged() { requestPaint(); }
                                }
                            }

                            // The arc is fixed; the item turns, which is what
                            // makes it read as motion rather than a mark.
                            RotationAnimator on rotation {
                                running: spinner.visible && root.active
                                from: 0
                                to: 360
                                duration: 850
                                loops: Animation.Infinite
                            }
                        }

                        // A live-looking dot: the chip has to read as "on" at a
                        // glance, the way the recording pill does.
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 8
                            height: 8
                            radius: 4
                            color: chipWin.accent
                            visible: root.phase === "shown"
                            SequentialAnimation on opacity {
                                running: root.active && root.phase === "shown"
                                loops: Animation.Infinite
                                NumberAnimation { to: 0.35; duration: 900 }
                                NumberAnimation { to: 1.0; duration: 900 }
                            }
                        }

                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colOnSurface
                            text: "Translating"
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            implicitWidth: dirText.implicitWidth + 14
                            implicitHeight: 20
                            radius: Appearance.rounding.small
                            color: ColorUtils.transparentize(chipWin.accent, 0.82)

                            StyledText {
                                id: dirText
                                anchors.centerIn: parent
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: 600
                                color: chipWin.accent
                                // Both directions, because both are choices: a
                                // Japanese screen read as English is a different
                                // setting from an English screen read as
                                // Japanese, and the chip shows the one in force.
                                text: (root.source === "auto"
                                        ? "AUTO" : root.source.toUpperCase())
                                    + " → " + root.labelFor(root.target)
                            }
                        }

                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: chipWin.menuOpen ? "keyboard_arrow_up" : "keyboard_arrow_down"
                            iconSize: 18
                            color: Appearance.colors.colOnSurfaceVariant
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: chipWin.menuOpen = !chipWin.menuOpen
                    }
                }

                // ── The menu ───────────────────────────────────────────────
                Rectangle {
                    id: menu
                    anchors.top: chip.bottom
                    anchors.topMargin: 8
                    anchors.right: parent.right
                    // `opened` is the menu's presence in the layout: the window
                    // is sized from it, so it cannot depend on `visible` alone
                    // (which is what the fade would follow).
                    readonly property bool opened: chipWin.menuOpen
                    visible: opened
                    width: 268
                    implicitHeight: menuColumn.implicitHeight + 24
                    radius: Appearance.rounding.normal
                    color: Appearance.colors.colBackgroundSurfaceContainer
                    border.width: 1
                    border.color: ColorUtils.transparentize(chipWin.accent, 0.7)

                    Column {
                        id: menuColumn
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: 12
                        }
                        spacing: 6

                        // Which half of the list is showing. "To" picks what
                        // the screen is translated into, "from" what it is
                        // read as -- and both need their own offline pack,
                        // because a model only runs one way.
                        Row {
                            width: menuColumn.width
                            spacing: 6

                            Repeater {
                                model: [
                                    { key: "to", label: "Translate to" },
                                    { key: "from", label: "Translate from" }
                                ]

                                Rectangle {
                                    required property var modelData
                                    width: (menuColumn.width - 6) / 2
                                    height: 28
                                    radius: Appearance.rounding.small
                                    color: root.menuTab === modelData.key
                                        ? ColorUtils.transparentize(chipWin.accent, 0.78)
                                        : "transparent"

                                    StyledText {
                                        anchors.centerIn: parent
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        font.weight: root.menuTab === modelData.key ? 600 : 400
                                        color: root.menuTab === modelData.key
                                            ? chipWin.accent
                                            : Appearance.colors.colOnSurfaceVariant
                                        text: modelData.label
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.menuTab = modelData.key
                                    }
                                }
                            }
                        }

                        Repeater {
                            // The From side can also leave the language to the
                            // reader. It has no pack of its own -- detection
                            // runs locally -- so it shows no install icons.
                            model: root.menuTab === "from"
                                ? [{ code: "auto", label: "Detect", native: "Auto" }].concat(root.languages)
                                : root.languages

                            Rectangle {
                                id: langRow
                                required property var modelData
                                // The pack this row would need: english→code on
                                // the To side, code→english on the From side.
                                readonly property string pair: modelData.code === "auto"
                                    ? "" : root.packFor(modelData.code)
                                readonly property bool have: pair !== ""
                                    && !!root.downloaded[pair]

                                width: menuColumn.width
                                height: 30
                                radius: Appearance.rounding.small
                                color: root.isPicked(modelData.code)
                                    ? ColorUtils.transparentize(chipWin.accent, 0.8)
                                    : "transparent"

                                Row {
                                    anchors {
                                        left: parent.left
                                        leftMargin: 8
                                        verticalCenter: parent.verticalCenter
                                    }
                                    spacing: 8

                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        color: Appearance.colors.colOnSurface
                                        text: modelData.native
                                    }
                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: Appearance.colors.colOnSurfaceVariant
                                        text: modelData.label
                                    }
                                }

                                // Per-language offline packs. Not installed:
                                // one download button. Installed: a filled
                                // "downloaded" mark to say the pack is local,
                                // and a small red bin beside it so this one
                                // language can go without touching the rest.
                                Row {
                                    anchors {
                                        right: parent.right
                                        rightMargin: 4
                                        verticalCenter: parent.verticalCenter
                                    }
                                    spacing: 2
                                    visible: langRow.pair !== ""

                                    MaterialSymbol {
                                        iconSize: 16
                                        color: langRow.have
                                            ? chipWin.accent
                                            : Appearance.colors.colOnSurfaceVariant
                                        text: langRow.have
                                            ? "download_done" : "download_for_offline"
                                    }

                                    Item {
                                        width: 18
                                        height: 24
                                        visible: langRow.have

                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            iconSize: 15
                                            color: Appearance.colors.colError
                                            text: "delete"
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.remove(langRow.pair)
                                        }
                                    }

                                    // Only the download is a button; once the
                                    // pack is here the icon is a state, and
                                    // deleting it is the bin's job.
                                    MouseArea {
                                        width: 18
                                        height: 24
                                        enabled: !langRow.have
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.download(langRow.pair)
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    // Left of the pack icons, so choosing a
                                    // language and managing its pack never
                                    // fight for the same click.
                                    anchors.rightMargin: 58
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        chipWin.menuOpen = false;
                                        if (root.menuTab === "from")
                                            root.restartWith(root.target, modelData.code);
                                        else
                                            root.restartWith(modelData.code, root.source);
                                    }
                                }
                            }
                        }

                        Rectangle {
                            width: menuColumn.width
                            height: 1
                            color: ColorUtils.transparentize(Appearance.colors.colOnSurface, 0.85)
                        }

                        // Ending the session. Offline packs are handled per
                        // language in the list above, so this is the only
                        // action left down here.
                        Rectangle {
                            width: menuColumn.width
                            height: 30
                            radius: Appearance.rounding.small
                            color: ColorUtils.transparentize(Appearance.colors.colError, 0.85)

                            StyledText {
                                anchors.centerIn: parent
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colError
                                text: "Stop translating"
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    chipWin.menuOpen = false;
                                    stopProc.running = true;
                                }
                            }
                        }

                        StyledText {
                            width: menuColumn.width
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colOnSurfaceVariant
                            wrapMode: Text.Wrap
                            visible: text !== ""
                            text: root.busy !== "" ? root.busy : root.notice
                        }
                    }
                }
            }

            Process {
                id: stopProc
                command: ["bash", "-c", root.script + " stop"]
            }
        }
    }
}
