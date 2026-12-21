import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.services
import qs.modules.common
import qs.modules.common.widgets

/**
 * One output or input device in Settings > Sound, with its own controls:
 * default-device button, mute, volume, and (for outputs that have one) the
 * headset's hardware level in dB. Every device gets a row, not only the
 * current default, so each output and input can be set here.
 */
ColumnLayout {
    id: root

    required property var node
    required property bool forInput

    readonly property bool isDefault: {
        if (!root.node)
            return false;
        const current = root.forInput ? Pipewire.defaultAudioSource : Pipewire.defaultAudioSink;
        return current?.id === root.node.id;
    }
    readonly property bool muted: root.node?.audio?.muted ?? false
    readonly property real volume: Audio.nodeVolumeFraction(root.node)

    readonly property string hardwareScript: Quickshell.shellPath("scripts/audio/hardware-volume.py")
    property bool hardwareAvailable: false
    property real hardwareDb: 0
    property real hardwareDbMin: -64
    property real hardwareDbMax: 0
    property real hardwareFraction: 1

    Layout.fillWidth: true
    spacing: 4

    PwObjectTracker {
        objects: root.node ? [root.node] : []
    }

    function applyHardware(raw) {
        let data = null;
        try { data = JSON.parse(String(raw ?? "").trim()); } catch (error) { data = null; }
        if (!data || data.ok !== true) {
            root.hardwareAvailable = false;
            return;
        }
        root.hardwareDbMin = Number(data.dbmin);
        root.hardwareDbMax = Number(data.dbmax);
        root.hardwareDb = Number(data.db);
        const span = root.hardwareDbMax - root.hardwareDbMin;
        root.hardwareFraction = span > 0
            ? Math.max(0, Math.min(1, (root.hardwareDb - root.hardwareDbMin) / span))
            : 1;
        root.hardwareAvailable = true;
    }

    function refreshHardware() {
        if (root.forInput || !root.node)
            return;
        hardwareReadProcess.running = false;
        hardwareReadProcess.running = true;
    }

    function setHardwareDb(fraction) {
        const clamped = Math.max(0, Math.min(1, fraction));
        const db = root.hardwareDbMin + clamped * (root.hardwareDbMax - root.hardwareDbMin);
        root.hardwareFraction = clamped;
        root.hardwareDb = db;
        hardwareWriteProcess.command = [
            "python3", root.hardwareScript,
            "--sink", String(root.node?.name ?? ""),
            "set", db.toFixed(2)
        ];
        hardwareWriteProcess.running = false;
        hardwareWriteProcess.running = true;
    }

    onNodeChanged: {
        root.hardwareAvailable = false;
        hardwareRefreshTimer.restart();
    }

    Component.onCompleted: hardwareRefreshTimer.restart()

    Timer {
        id: hardwareRefreshTimer
        interval: 150
        repeat: false
        onTriggered: root.refreshHardware()
    }

    Timer {
        interval: 3000
        repeat: true
        running: !root.forInput && root.node !== null
        onTriggered: {
            if (!hardwareSlider.pressed && !hardwareWriteProcess.running)
                root.refreshHardware();
        }
    }

    Process {
        id: hardwareReadProcess
        command: ["python3", root.hardwareScript, "--sink", String(root.node?.name ?? ""), "get"]
        stdout: StdioCollector {
            onStreamFinished: root.applyHardware(this.text)
        }
    }

    Process {
        id: hardwareWriteProcess
        command: ["true"]
        stdout: StdioCollector {
            onStreamFinished: root.applyHardware(this.text)
        }
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: deviceColumn.implicitHeight + 16
        radius: Appearance.rounding.normal
        color: root.isDefault ? Appearance.colors.colLayer2 : Appearance.colors.colLayer1

        ColumnLayout {
            id: deviceColumn
            anchors.fill: parent
            anchors.margins: 8
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                MaterialSymbol {
                    text: root.forInput ? "mic" : "speaker"
                    iconSize: Appearance.font.pixelSize.large
                    color: root.isDefault ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                }
                StyledText {
                    Layout.fillWidth: true
                    text: Audio.friendlyDeviceName(root.node)
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer0
                    elide: Text.ElideRight
                }
                RippleButton {
                    visible: !root.isDefault
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    buttonRadius: Appearance.rounding.small
                    colBackground: "transparent"
                    colBackgroundHover: Appearance.colors.colLayer1Hover
                    onClicked: {
                        if (root.forInput)
                            Audio.setDefaultSource(root.node);
                        else
                            Audio.setDefaultSink(root.node);
                    }
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "check_circle"
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colOnLayer0
                    }
                    StyledToolTip {
                        text: Translation.tr("Use as default")
                    }
                }
                StyledText {
                    visible: root.isDefault
                    text: Translation.tr("Default")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colPrimary
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                RippleButton {
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    buttonRadius: Appearance.rounding.small
                    colBackground: "transparent"
                    colBackgroundHover: Appearance.colors.colLayer1Hover
                    onClicked: root.node.audio.muted = !root.muted
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: root.muted ? "volume_off" : "volume_up"
                        iconSize: Appearance.font.pixelSize.normal
                        color: root.muted ? Appearance.colors.colOutline : Appearance.colors.colOnLayer0
                    }
                    StyledToolTip {
                        text: root.muted ? Translation.tr("Unmute") : Translation.tr("Mute")
                    }
                }
                StyledSlider {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    value: root.volume
                    onMoved: Audio.setNodeVolumeFraction(root.node, value)
                    configuration: StyledSlider.Configuration.S
                }
                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 42
                    horizontalAlignment: Text.AlignRight
                    text: root.muted ? Translation.tr("Muted")
                        : `${Math.round(root.volume * 100)}%`
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: root.muted ? Appearance.colors.colOutline : Appearance.colors.colPrimary
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                visible: !root.forInput && root.hardwareAvailable

                Item {
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "headphones"
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colOnLayer0
                    }
                    StyledToolTip {
                        text: Translation.tr("Headphones hardware level (dB)")
                    }
                }
                StyledSlider {
                    id: hardwareSlider
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    value: root.hardwareFraction
                    onMoved: root.setHardwareDb(value)
                    configuration: StyledSlider.Configuration.S
                }
                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 58
                    horizontalAlignment: Text.AlignRight
                    text: `${root.hardwareDb.toFixed(1)} dB`
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colPrimary
                }
            }
        }
    }
}
