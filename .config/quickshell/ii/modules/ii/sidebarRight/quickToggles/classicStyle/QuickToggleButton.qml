import qs.modules.common
import qs.modules.common.widgets
import QtQuick

GroupButton {
    id: button
    property string buttonIcon
    property string badge: ""
    baseWidth: 40
    baseHeight: 40
    clickedWidth: baseWidth + 20
    toggled: false
    buttonRadius: (altAction && toggled) ? Appearance?.rounding.normal : Math.min(baseHeight, baseWidth) / 2
    buttonRadiusPressed: Appearance?.rounding?.small

    contentItem: MaterialSymbol {
        anchors.centerIn: parent
        iconSize: 22
        fill: toggled ? 1 : 0
        color: toggled ? Appearance.m3colors.m3onPrimary : Appearance.colors.colOnLayer1
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: buttonIcon

        Behavior on color {
            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
        }
    }

    // Small badge on the icon (e.g. fan "a" while Auto is on).
    StyledText {
        visible: button.badge !== ""
        text: button.badge
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 4
        font.pixelSize: Appearance.font.pixelSize.smaller
        font.weight: Font.Bold
        color: toggled ? Appearance.m3colors.m3onPrimary : Appearance.colors.colOnLayer1
    }

}
