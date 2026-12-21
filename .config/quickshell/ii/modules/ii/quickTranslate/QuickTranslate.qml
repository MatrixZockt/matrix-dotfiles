import qs
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

/**
 * SUPER+T quick translate screen.
 *
 * In text mode (default) the border is click-through except the top-right
 * controls. You select words normally in any application (mouse drag or
 * Shift+Arrow keys); the Wayland primary selection is read, translated, and
 * shown in the notification-style card. The screen stays open until you close
 * it with SUPER+T, the X button, or (in rectangle mode) Esc.
 *
 * Clicking the small rectangle button switches to rectangle mode: the surface
 * takes the pointer so you can drag a crop rectangle, which is OCR'd and
 * translated. Click the button again to go back to normal text selection.
 *
 * The card has a pin button. Closing the screen hides the card unless it is
 * pinned; a pinned card stays until you close it or unpin it.
 */
Scope {
    id: root

    property bool selecting: false
    property bool rectMode: false
    property bool captureHidden: false
    property bool busy: false
    property bool popupVisible: false
    property bool pinned: false
    property bool ignoreExit: false
    property string resultText: ""
    property string errorText: ""
    property string target: "ja"
    property string source: "auto"
    property string pendingGeometry: ""
    property string pendingSelectionText: ""
    property string lastPrimaryText: ""
    property string lastTranslatedText: ""
    property string pendingMode: "geom"
    property var popupScreen: null

    readonly property var realScreens: Quickshell.screens.filter(s => !String(s.name).startsWith("HEADLESS"))
    readonly property string pythonPath: Quickshell.env("HOME")
        + "/.local/share/kizurium-translator/venv/bin/python"
    readonly property string scriptPath: Quickshell.env("HOME")
        + "/.config/quickshell/ii/scripts/translate/quick-translate.py"
    readonly property real cardWidth: Math.min(
        Appearance.sizes.notificationPopupWidth - Appearance.sizes.elevationMargin * 2,
        Math.max(260, (root.popupScreen?.width ?? 1707) - 40))
    readonly property color accent: Appearance.colors.colPrimary

    readonly property var languageNames: ({
        en: "English", ja: "日本語", ko: "한국어", zh: "中文",
        de: "Deutsch", fr: "Français", es: "Español", pt: "Português",
        it: "Italiano", ru: "Русский", tr: "Türkçe"
    })

    function labelFor(code) {
        return root.languageNames[String(code)] ?? String(code).toUpperCase();
    }

    function directionText() {
        return (root.source === "auto" ? "AUTO" : String(root.source).toUpperCase())
            + " → " + root.labelFor(root.target);
    }

    function ensureConfig() {
        if (!cfgRead.running)
            cfgRead.running = true;
    }

    function focusedScreen() {
        const fm = Hyprland.focusedMonitor;
        return root.realScreens.find(s => Hyprland.monitorFor(s)?.name === fm?.name)
            ?? root.realScreens[0] ?? null;
    }

    function resetSelectionWatch() {
        root.lastPrimaryText = "";
        root.pendingSelectionText = "";
        selectionDebounce.stop();
    }

    function openSelection() {
        root.busy = false;
        root.captureHidden = false;
        root.rectMode = false;
        if (!root.pinned) {
            root.popupVisible = false;
            root.resultText = "";
            root.errorText = "";
        }
        root.resetSelectionWatch();
        root.popupScreen = root.focusedScreen();
        root.selecting = true;
        root.ensureConfig();
    }

    function cancelSelection() {
        root.selecting = false;
        root.captureHidden = false;
        root.rectMode = false;
        root.busy = false;
        root.resetSelectionWatch();
        captureDelay.stop();
        restoreTimer.stop();
        if (translateProc.running) {
            root.ignoreExit = true;
            translateProc.running = false;
        }
        if (!root.pinned)
            root.popupVisible = false;
    }

    function closePopup() {
        root.pinned = false;
        root.popupVisible = false;
    }

    function togglePinned() {
        root.pinned = !root.pinned;
        if (!root.pinned && !root.selecting)
            root.popupVisible = false;
    }

    function toggleRectMode() {
        root.rectMode = !root.rectMode;
        root.resetSelectionWatch();
        if (!root.pinned)
            root.popupVisible = false;
    }

    function toggle() {
        if (root.selecting) {
            root.cancelSelection();
            return;
        }
        root.openSelection();
    }

    function beginTranslation(screen, hideSurface) {
        root.popupScreen = screen;
        root.popupVisible = false;
        root.resultText = "";
        root.errorText = "";
        root.busy = true;
        root.pendingMode = "geom";
        if (hideSurface) {
            root.captureHidden = true;
            captureDelay.start();
        }
    }

    // The selection rectangle is local to one monitor; add the monitor's
    // logical origin so grim gets a global geometry.
    function startRectTranslation(screen, x, y, w, h) {
        const mon = Hyprland.monitorFor(screen);
        const ox = Number(mon?.x ?? 0);
        const oy = Number(mon?.y ?? 0);
        const gx = Math.round(ox + x);
        const gy = Math.round(oy + y);
        const gw = Math.max(1, Math.round(w));
        const gh = Math.max(1, Math.round(h));
        root.pendingGeometry = `${gx},${gy} ${gw}x${gh}`;
        root.beginTranslation(screen, true);
    }

    function translateSelectedText(text) {
        const trimmed = String(text ?? "").trim();
        if (!trimmed || trimmed === root.lastTranslatedText) return;
        root.lastTranslatedText = trimmed;
        root.popupScreen = root.focusedScreen() ?? root.popupScreen;
        root.busy = true;
        root.pendingMode = "selection";
        root.pendingSelectionText = trimmed;
        translateProc.out = "";
        translateProc.err = "";
        translateProc.command = [
            root.pythonPath,
            root.scriptPath,
            "selection",
            trimmed
        ];
        translateProc.running = true;
    }

    function handlePrimary(text) {
        const t = String(text ?? "");
        if (!root.selecting || root.rectMode) return;
        if (!t.trim() || t === root.lastPrimaryText) return;
        root.lastPrimaryText = t;
        if (bodyEdit.selectedText && bodyEdit.selectedText.length > 0)
            return;
        root.pendingSelectionText = t;
        selectionDebounce.restart();
    }

    function finishTranslation(exitCode) {
        root.busy = false;
        root.captureHidden = false;
        restoreTimer.stop();
        if (root.ignoreExit) {
            root.ignoreExit = false;
            return;
        }
        if (!root.selecting && !root.pinned) {
            root.popupVisible = false;
            return;
        }
        const out = String(translateProc.out ?? "").trim();
        if (exitCode === 0 && out.length > 0) {
            root.resultText = out;
            root.errorText = "";
        } else {
            const lines = String(translateProc.err ?? "").split("\n")
                .map(l => l.trim()).filter(l => l.length > 0);
            let msg = lines.length > 0 ? lines[lines.length - 1] : "";
            const idx = msg.indexOf("error:");
            if (idx >= 0) msg = msg.slice(idx + 6).trim();
            root.resultText = "";
            root.errorText = msg.length > 0 ? msg : "Could not translate the selected text.";
        }
        root.popupVisible = true;
    }

    Process {
        id: cfgRead
        command: ["bash", "-c",
            "awk -F'\"' '/^target/{print \"target=\" $2} /^source/{print \"source=\" $2}' "
            + "\"$HOME/.config/kizurium-translator/config.toml\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = String(this.text ?? "").split("\n");
                for (let i = 0; i < lines.length; i++) {
                    const t = lines[i].trim();
                    if (t.indexOf("target=") === 0 && t.length > 7)
                        root.target = t.slice(7);
                    else if (t.indexOf("source=") === 0 && t.length > 7)
                        root.source = t.slice(7);
                }
            }
        }
    }

    Component.onCompleted: {
        root.ensureConfig();
        primaryWatch.running = true;
    }

    // Always watch the normal Wayland primary selection (the text your app
    // highlights with the mouse or Shift+Arrow keys). Each new selection is
    // emitted immediately, separated by a NUL byte.
    Process {
        id: primaryWatch
        command: [
            "wl-paste", "--primary", "--no-newline", "--watch",
            "bash", "-c", "cat; printf '\\000'"
        ]
        stdout: SplitParser {
            splitMarker: "\u0000"
            onRead: data => root.handlePrimary(String(data ?? ""))
        }
    }

    Timer {
        id: selectionDebounce
        interval: 260
        repeat: false
        onTriggered: {
            if (!root.selecting || root.rectMode) return;
            if (root.busy) {
                selectionDebounce.restart();
                return;
            }
            root.translateSelectedText(root.pendingSelectionText);
        }
    }

    // The rectangle overlay must be unmapped before grim captures the area.
    Timer {
        id: captureDelay
        interval: 160
        repeat: false
        onTriggered: {
            if (!root.busy || root.pendingMode !== "geom") return;
            translateProc.out = "";
            translateProc.err = "";
            translateProc.command = [
                root.pythonPath,
                root.scriptPath,
                "geom",
                root.pendingGeometry
            ];
            translateProc.running = true;
            restoreTimer.restart();
        }
    }

    Timer {
        id: restoreTimer
        interval: 650
        repeat: false
        onTriggered: if (root.selecting) root.captureHidden = false;
    }

    Process {
        id: translateProc
        property string out: ""
        property string err: ""
        command: []
        stdout: StdioCollector {
            onStreamFinished: translateProc.out = String(this.text ?? "")
        }
        stderr: StdioCollector {
            onStreamFinished: translateProc.err = String(this.text ?? "")
        }
        onExited: (exitCode, exitStatus) => {
            // Let both collectors finish before reading their text.
            Qt.callLater(() => root.finishTranslation(exitCode));
        }
    }

    IpcHandler {
        target: "quickTranslate"

        // qs -c ii ipc call quickTranslate toggle
        function toggle(): void {
            root.toggle();
        }

        function close(): void {
            root.cancelSelection();
            if (!root.pinned) root.closePopup();
        }

        function pin(): void {
            root.togglePinned();
        }

        function state(): string {
            return `selecting=${root.selecting} rect=${root.rectMode} busy=${root.busy} popup=${root.popupVisible} pinned=${root.pinned}`;
        }
    }

    // ── Full-screen border, one surface per real monitor ──────────────────
    Variants {
        model: root.realScreens

        delegate: Loader {
            id: selectorLoader
            required property var modelData
            active: root.selecting && !root.captureHidden

            sourceComponent: PanelWindow {
                id: selWin
                screen: selectorLoader.modelData
                color: "transparent"

                WlrLayershell.namespace: "quickshell:quickTranslateSelect"
                WlrLayershell.layer: WlrLayer.Overlay
                // Text mode: never take keyboard from the app. Rectangle mode:
                // take input so the drag box and Esc work.
                WlrLayershell.keyboardFocus: root.rectMode
                    ? WlrKeyboardFocus.Exclusive
                    : WlrKeyboardFocus.None
                exclusionMode: ExclusionMode.Ignore
                exclusiveZone: 0

                anchors {
                    top: true
                    left: true
                    right: true
                    bottom: true
                }

                // Rectangle mode covers the whole screen; text mode is
                // click-through except the top-right controls.
                Region {
                    id: fullMask
                    x: 0
                    y: 0
                    width: selWin.width
                    height: selWin.height
                }
                Region {
                    id: controlsMask
                    x: Math.max(0, selWin.width - 460)
                    y: 46
                    width: Math.min(460, selWin.width)
                    height: 54
                }
                mask: root.rectMode ? fullMask : controlsMask

                readonly property var monitor: Hyprland.monitorFor(selWin.screen)
                readonly property bool focused: !!selWin.monitor
                    && Hyprland.focusedMonitor?.name === selWin.monitor.name
                readonly property color accent: Appearance.colors.colPrimary

                property real startX: 0
                property real startY: 0
                property real curX: 0
                property real curY: 0
                property bool dragging: false
                readonly property real regionX: Math.min(startX, curX)
                readonly property real regionY: Math.min(startY, curY)
                readonly property real regionWidth: Math.abs(curX - startX)
                readonly property real regionHeight: Math.abs(curY - startY)

                // The same 2px full-output border as live translation.
                Repeater {
                    model: [
                        { t: true, l: true, r: true, b: false },
                        { t: false, l: true, r: true, b: true },
                        { t: true, l: true, r: false, b: true },
                        { t: true, l: false, r: true, b: true }
                    ]
                    Rectangle {
                        required property var modelData
                        anchors.top: modelData.t ? parent.top : undefined
                        anchors.bottom: modelData.b ? parent.bottom : undefined
                        anchors.left: modelData.l ? parent.left : undefined
                        anchors.right: modelData.r ? parent.right : undefined
                        height: (modelData.t || modelData.b) ? 2 : undefined
                        width: (modelData.l || modelData.r) ? 2 : undefined
                        color: selWin.accent
                        opacity: selWin.focused ? 0.9 : 0.35
                    }
                }

                // Rectangle selection box, only in rectangle mode.
                Rectangle {
                    id: selectionBox
                    visible: selWin.dragging && root.rectMode
                    x: selWin.regionX
                    y: selWin.regionY
                    width: selWin.regionWidth
                    height: selWin.regionHeight
                    radius: 2
                    color: ColorUtils.transparentize(selWin.accent, 0.88)
                    border.width: 2
                    border.color: selWin.accent
                }

                // Top-right chip and controls.
                Row {
                    id: controls
                    z: 2
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: 56
                    anchors.rightMargin: 14
                    spacing: 8

                    Rectangle {
                        id: chip
                        implicitWidth: chipRow.implicitWidth + 26
                        implicitHeight: 34
                        radius: Appearance.rounding.full
                        color: Appearance.colors.colBackgroundSurfaceContainer
                        border.width: 1
                        border.color: ColorUtils.transparentize(selWin.accent, 0.6)

                        Row {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 8

                            Item {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 12
                                height: 12

                                Canvas {
                                    anchors.fill: parent
                                    onPaint: {
                                        const ctx = getContext("2d");
                                        ctx.reset();
                                        ctx.clearRect(0, 0, width, height);
                                        ctx.strokeStyle = selWin.accent;
                                        ctx.lineWidth = 2;
                                        ctx.lineCap = "round";
                                        ctx.beginPath();
                                        ctx.arc(width / 2, height / 2, width / 2 - 1,
                                            -0.35 * Math.PI, 0.85 * Math.PI);
                                        ctx.stroke();
                                    }
                                    onWidthChanged: requestPaint()
                                    onHeightChanged: requestPaint()
                                }

                                RotationAnimator on rotation {
                                    running: true
                                    from: 0
                                    to: 360
                                    duration: 850
                                    loops: Animation.Infinite
                                }
                            }

                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colOnSurface
                                text: root.busy ? "Translating" : "Translate"
                            }

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                implicitWidth: dirText.implicitWidth + 14
                                implicitHeight: 20
                                radius: Appearance.rounding.small
                                color: ColorUtils.transparentize(selWin.accent, 0.82)

                                StyledText {
                                    id: dirText
                                    anchors.centerIn: parent
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: 600
                                    color: selWin.accent
                                    text: root.directionText()
                                }
                            }
                        }
                    }

                    // Small rectangle-mode button.
                    Rectangle {
                        id: modeButton
                        width: 34
                        height: 34
                        radius: Appearance.rounding.full
                        color: root.rectMode
                            ? selWin.accent
                            : Appearance.colors.colBackgroundSurfaceContainer
                        border.width: 1
                        border.color: ColorUtils.transparentize(selWin.accent, 0.6)

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: "crop_free"
                            iconSize: 18
                            color: root.rectMode
                                ? Appearance.colors.colOnPrimary
                                : selWin.accent
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleRectMode()
                        }
                    }

                    // Close button: closes the whole SUPER+T screen.
                    Rectangle {
                        id: closeButton
                        width: 34
                        height: 34
                        radius: Appearance.rounding.full
                        color: Appearance.colors.colBackgroundSurfaceContainer
                        border.width: 1
                        border.color: ColorUtils.transparentize(selWin.accent, 0.6)

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: "close"
                            iconSize: 18
                            color: closeBtnMouse.containsMouse
                                ? Appearance.colors.colOnSurface
                                : Appearance.colors.colSubtext
                        }

                        MouseArea {
                            id: closeBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.cancelSelection()
                        }
                    }
                }

                // Hint at the bottom.
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 36
                    implicitWidth: hintRow.implicitWidth + 24
                    implicitHeight: 32
                    radius: Appearance.rounding.full
                    color: Appearance.colors.colBackgroundSurfaceContainer
                    border.width: 1
                    border.color: ColorUtils.transparentize(selWin.accent, 0.75)

                    Row {
                        id: hintRow
                        anchors.centerIn: parent
                        spacing: 8

                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.rectMode ? "crop_free" : "text_fields"
                            iconSize: 16
                            color: selWin.accent
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colOnSurface
                            text: root.rectMode
                                ? "Drag to select a rectangle"
                                : "Select text in any app to translate"
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                            text: root.rectMode
                                ? "· Esc or × to close"
                                : "· SUPER+T or × to close"
                        }
                    }
                }

                MouseArea {
                    id: mouseArea
                    z: 1
                    anchors.fill: parent
                    visible: root.rectMode
                    enabled: root.rectMode
                    focus: root.rectMode
                    cursorShape: Qt.CrossCursor
                    acceptedButtons: Qt.LeftButton
                    hoverEnabled: true

                    onPressed: (mouse) => {
                        if (mouse.button !== Qt.LeftButton) return;
                        selWin.startX = mouse.x;
                        selWin.startY = mouse.y;
                        selWin.curX = mouse.x;
                        selWin.curY = mouse.y;
                        selWin.dragging = true;
                        mouseArea.forceActiveFocus();
                    }

                    onPositionChanged: (mouse) => {
                        if (!selWin.dragging) return;
                        selWin.curX = Math.max(0, Math.min(mouse.x, selWin.width));
                        selWin.curY = Math.max(0, Math.min(mouse.y, selWin.height));
                    }

                    onReleased: (mouse) => {
                        if (!selWin.dragging) return;
                        selWin.dragging = false;
                        selWin.curX = Math.max(0, Math.min(mouse.x, selWin.width));
                        selWin.curY = Math.max(0, Math.min(mouse.y, selWin.height));
                        const x = Math.min(selWin.startX, selWin.curX);
                        const y = Math.min(selWin.startY, selWin.curY);
                        const w = Math.abs(selWin.curX - selWin.startX);
                        const h = Math.abs(selWin.curY - selWin.startY);
                        if (w >= 8 && h >= 8)
                            root.startRectTranslation(selWin.screen, x, y, w, h);
                    }

                    Keys.onPressed: (event) => {
                        if (event.key === Qt.Key_Escape) {
                            root.cancelSelection();
                            event.accepted = true;
                        }
                    }

                    Component.onCompleted: forceActiveFocus()
                }
            }
        }
    }

    // ── Result card, styled like the notification popup ────────────────────
    PanelWindow {
        id: popupWin
        screen: root.popupScreen
        visible: root.popupVisible
        color: "transparent"

        WlrLayershell.namespace: "quickshell:quickTranslatePopup"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0

        anchors {
            top: true
            right: true
        }
        margins {
            top: 104
            right: 14
        }

        mask: Region { item: card }
        implicitWidth: cardHost.width + Appearance.sizes.elevationMargin * 2
        implicitHeight: cardHost.height + Appearance.sizes.elevationMargin * 2

        Item {
            id: cardHost
            anchors.centerIn: parent
            width: card.width
            height: card.height

            StyledRectangularShadow {
                target: card
            }

            Rectangle {
                id: card
                width: root.cardWidth
                height: col.implicitHeight + 24
                radius: Appearance.rounding.normal
                color: Appearance.m3colors.m3surfaceContainerHigh
                clip: true

                ColumnLayout {
                    id: col
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: 12
                    }
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: "translate"
                            iconSize: 20
                            color: root.accent
                        }

                        StyledText {
                            Layout.alignment: Qt.AlignVCenter
                            text: "Translate"
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.Bold
                            color: Appearance.colors.colOnSurface
                        }

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: badgeText.implicitWidth + 14
                            implicitHeight: 20
                            radius: Appearance.rounding.small
                            color: ColorUtils.transparentize(root.accent, 0.82)

                            StyledText {
                                id: badgeText
                                anchors.centerIn: parent
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: 600
                                color: root.accent
                                text: root.directionText()
                            }
                        }

                        Item { Layout.fillWidth: true }

                        // Pin: keep this card when the translation screen closes.
                        Item {
                            Layout.alignment: Qt.AlignVCenter
                            width: 26
                            height: 26

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: root.pinned ? "keep" : "keep"
                                iconSize: 18
                                color: root.pinned
                                    ? root.accent
                                    : (pinMouse.containsMouse
                                        ? Appearance.colors.colOnSurface
                                        : Appearance.colors.colSubtext)
                            }
                            MouseArea {
                                id: pinMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.togglePinned()
                            }
                        }

                        Item {
                            Layout.alignment: Qt.AlignVCenter
                            width: 26
                            height: 26

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "close"
                                iconSize: 18
                                color: closeMouse.containsMouse
                                    ? Appearance.colors.colOnSurface
                                    : Appearance.colors.colSubtext
                            }
                            MouseArea {
                                id: closeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.closePopup()
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: ColorUtils.transparentize(Appearance.colors.colOnSurface, 0.85)
                    }

                    Flickable {
                        id: bodyFlick
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.max(20, Math.min(bodyEdit.contentHeight, 320))
                        contentWidth: width
                        contentHeight: bodyEdit.contentHeight
                        clip: true
                        interactive: contentHeight > height
                        boundsBehavior: Flickable.StopAtBounds

                        TextEdit {
                            id: bodyEdit
                            width: bodyFlick.width
                            text: root.errorText !== "" ? root.errorText : root.resultText
                            color: root.errorText !== ""
                                ? Appearance.colors.colError
                                : Appearance.colors.colOnSurface
                            font.family: Appearance.font.family.main
                            font.pixelSize: Appearance.font.pixelSize.small
                            readOnly: true
                            selectByMouse: true
                            wrapMode: TextEdit.Wrap
                            selectionColor: Appearance.colors.colPrimary
                            selectedTextColor: Appearance.colors.colOnPrimary
                        }
                    }
                }
            }
        }
    }
}
