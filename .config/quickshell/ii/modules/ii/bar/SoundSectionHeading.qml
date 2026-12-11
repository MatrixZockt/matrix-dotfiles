import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts

/**
 * A column heading in the sound popup: the word, and the one switch that
 * belongs to it.
 *
 * The microphone's switch is its mute, because a muted mic is what that column
 * is reached for far more often than a different mic. The output column passes
 * `showMute: false` and keeps its mute beside the level slider instead, where
 * the level it silences is.
 *
 * Its own file for the same reason as SoundDeviceCard: an inline component in
 * SoundPanel.qml was refused by this build, and a file-based type always
 * resolves.
 */
RowLayout {
    id: heading

    required property string label
    required property bool showMute
    required property bool muted

    spacing: 4

    StyledText {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        text: heading.label
        font.pixelSize: Appearance.font.pixelSize.smaller
        color: Appearance.colors.colSubtext
    }

    // 30x30, the same as every other icon button in the sound popup (the
    // output mute beside the slider, the hear-yourself button, the header's
    // tune and close). It was 28 here and 32 there, so the hover fill -- which
    // IS the button's own rect -- changed size and position depending on which
    // button the pointer was on, and a box that does not match the button it
    // belongs to reads as a highlight under the wrong thing.
    RippleButton {
        Layout.preferredWidth: 30
        Layout.preferredHeight: 30
        visible: heading.showMute
        buttonRadius: Appearance.rounding.small
        colBackground: "transparent"
        colBackgroundHover: Appearance.colors.colLayer1Hover
        onClicked: Audio.toggleMicMute()
        contentItem: MaterialSymbol {
            anchors.centerIn: parent
            text: heading.muted ? "mic_off" : "mic"
            iconSize: Appearance.font.pixelSize.normal
            color: heading.muted ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
        }
        StyledToolTip {
            text: heading.muted ? Translation.tr("Unmute microphone") : Translation.tr("Mute microphone")
        }
    }
}
