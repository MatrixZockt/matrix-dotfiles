import QtQuick
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets

QuickToggleModel {
    id: root

    name: Translation.tr("Fan")
    toggled: FanMode.active
    icon: "mode_fan"
    badge: FanMode.badge
    statusText: FanMode.label
    readonly property color tint: FanMode.tint

    mainAction: () => FanMode.cycle()
    tooltipText: Translation.tr("Fan: Quiet → Balanced → Boost — click to change")
}
