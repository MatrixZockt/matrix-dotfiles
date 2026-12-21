// Quick quiet, in the right sidebar.
//
// One row that puts the machine in Quiet at once -- the fastest way to stop
// the fans without opening the control centre -- and a second click puts back
// the mode that was on before. It runs the control centre's own headless
// switch instead of writing the config, because the shell's config write is
// debounced and the point of this row is that it acts now.
//
// The row is tinted while Quiet is on, so it shows the machine's state and not
// just the name of the next action. It lives here rather than on the top bar
// at the owner's request (the bar icon was asked to move into the sidebar).
import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets

RippleButton {
    id: root

    Layout.fillWidth: true
    implicitHeight: 46
    buttonRadius: Appearance.rounding.normal
    colBackground: Appearance.colors.colLayer1
    colBackgroundHover: Appearance.colors.colLayer1Hover
    colRipple: Appearance.colors.colLayer1Active

    readonly property bool quiet: (Config.options?.battery?.fanMode ?? "") === "quiet"

    onClicked: fanQuietToggle.running = true

    contentItem: RowLayout {
        anchors {
            fill: parent
            leftMargin: 12
            rightMargin: 12
        }
        spacing: 8

        MaterialSymbol {
            Layout.alignment: Qt.AlignVCenter
            text: "mode_fan"
            iconSize: Appearance.font.pixelSize.large
            fill: root.quiet ? 1 : 0
            color: root.quiet ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
        }
        StyledText {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            text: Translation.tr("Quiet fan")
            font.pixelSize: Appearance.font.pixelSize.normal
            color: root.quiet ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
        }
        StyledText {
            Layout.alignment: Qt.AlignVCenter
            text: root.quiet ? Translation.tr("On") : Translation.tr("Off")
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colOnLayer1Inactive
        }
    }

    Process {
        id: fanQuietToggle
        command: ["bash", "-c", "exec \"$HOME/.local/bin/razer-command-center\" --fan-quiet-toggle"]
    }
}
