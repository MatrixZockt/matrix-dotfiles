import qs.modules.common
import qs.modules.common.functions
import Qt5Compat.GraphicalEffects
import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications

MaterialShape { // App icon
    id: root
    property var appIcon: ""
    property var summary: ""
    property var urgency: NotificationUrgency.Normal
    property bool isUrgent: urgency === NotificationUrgency.Critical
    property var image: ""
    // A BARE glyph for a signal (the clipboard's "copied" card): no app icon,
    // no image, and no filled shape behind it. A notification's icon is a
    // picture of WHO sent it and sits on a coloured disc; a copy confirmation
    // is not from an app and has nothing to identify, so it wears the verb --
    // `content_copy` for text, `image` for an image -- directly on the card.
    property string bareIcon: ""
    property real materialIconScale: 0.57
    property real appIconScale: 0.8
    property real smallAppIconScale: 0.49
    property real materialIconSize: implicitSize * materialIconScale
    property real appIconSize: implicitSize * appIconScale
    property real smallAppIconSize: implicitSize * smallAppIconScale

    implicitSize: 38 * scale

    function resolvedIconSource() {
        let icon = String(root.appIcon ?? "");
        // Old saved Claude entries carry its asar file URL, which does not
        // resolve; point them at the installed desktop icon instead.
        if (icon.toLowerCase().includes("claude")
            && (icon.startsWith("file:") || icon.includes(".asar")))
            icon = "claude-desktop";
        return Quickshell.iconPath(icon, Quickshell.shellPath("assets/icons/fluent/app-generic.svg"));
    }
    property list<var> urgentShapes: [
        MaterialShape.Shape.VerySunny,
        MaterialShape.Shape.SoftBurst,
    ]
    shape: isUrgent ? urgentShapes[Math.floor(Math.random() * urgentShapes.length)] : MaterialShape.Shape.Circle

    color: root.bareIcon !== "" ? "transparent"
        : (isUrgent ? Appearance.colors.colPrimaryContainer : Appearance.colors.colSecondaryContainer)
    Loader {
        id: bareIconLoader
        active: root.bareIcon !== ""
        anchors.fill: parent
        sourceComponent: MaterialSymbol {
            anchors.fill: parent
            text: root.bareIcon
            color: Appearance.colors.colOnLayer1
            iconSize: root.implicitSize * 0.62
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }
    Loader {
        id: materialSymbolLoader
        active: root.bareIcon === "" && root.appIcon == "" && root.image == ""
        anchors.fill: parent
        sourceComponent: MaterialSymbol {
            text: {
                const defaultIcon = NotificationUtils.findSuitableMaterialSymbol("")
                const guessedIcon = NotificationUtils.findSuitableMaterialSymbol(root.summary)
                return (root.urgency == NotificationUrgency.Critical && guessedIcon === defaultIcon) ?
                    "priority_high" : guessedIcon
            }
            anchors.fill: parent
            color: isUrgent ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnSecondaryContainer
            iconSize: root.materialIconSize
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }
    Loader {
        id: appIconLoader
        active: root.bareIcon === "" && root.image == "" && root.appIcon != ""
        anchors.centerIn: parent
        sourceComponent: IconImage {
            id: appIconImage
            implicitSize: root.appIconSize
            asynchronous: true
            source: root.resolvedIconSource()
        }
    }
    Loader {
        id: notifImageLoader
        active: root.bareIcon === "" && root.image != ""
        anchors.fill: parent
        sourceComponent: Item {
            anchors.fill: parent
            StyledImage {
                id: notifImage
                anchors.fill: parent
                readonly property int size: parent.width

                source: root.image
                fillMode: Image.PreserveAspectCrop
                cache: false
                antialiasing: true
                asynchronous: true

                layer.enabled: true
                layer.effect: OpacityMask {
                    maskSource: Rectangle {
                        width: notifImage.size
                        height: notifImage.size
                        radius: Appearance.rounding.full
                    }
                }
            }
            Loader {
                id: notifImageAppIconLoader
                active: root.appIcon != ""
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                sourceComponent: IconImage {
                    implicitSize: root.smallAppIconSize
                    asynchronous: true
                    source: root.resolvedIconSource()
                }
            }
        }
    }
}