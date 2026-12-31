import QtQuick
import qs.modules.common
import qs.modules.common.widgets
import qs.services

QuickToggleButton {
    id: root
    toggled: FanMode.active
    buttonIcon: "mode_fan"
    badge: FanMode.badge
    onClicked: FanMode.cycle()

    StyledToolTip {
        text: Translation.tr("Fan: %1 — click for Quiet → Balanced → Boost").arg(FanMode.label)
    }
}
