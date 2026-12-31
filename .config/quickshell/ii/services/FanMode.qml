pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services

/**
 * Fan control shared with the Razer Command Center:
 *   Auto ON  - Smooth curve from Quiet (2000 RPM) below 55 C upward.
 *   Auto OFF - each mode uses its own manual RPM (battery.fanRpmQuiet /
 *              fanRpmNormal / fanRpmBoost).
 *
 * The saved setting lives in battery.fanControl + battery.fanAuto. The Razer
 * Command Center's Fan page and the shell's fan buttons read and write the
 * same keys and call the same helper, so both sides stay in sync.
 */
Singleton {
    id: root

    readonly property bool auto: Config.options?.battery?.fanAuto ?? true
    // Auto is always Quiet; otherwise quiet | normal | boost.
    readonly property string mode: {
        if (root.auto) return "quiet"
        const m = Config.options?.battery?.fanControl ?? "normal"
        return (m === "quiet" || m === "boost") ? m : "normal"
    }
    // Small "a" shown on the fan icon while Auto is on.
    readonly property string badge: root.auto ? "a" : ""
    readonly property int rpm: switch (root.mode) {
        case "quiet": return Config.options?.battery?.fanRpmQuiet ?? 2000
        case "boost": return Config.options?.battery?.fanRpmBoost ?? 4800
        default: return Config.options?.battery?.fanRpmNormal ?? 2700
    }
    readonly property bool active: root.mode !== "normal" || !root.auto

    readonly property string label: {
        if (root.auto) return Translation.tr("Quiet · Auto")
        const name = root.mode === "quiet" ? Translation.tr("Quiet")
            : root.mode === "boost" ? Translation.tr("Boost")
            : Translation.tr("Balanced")
        return Translation.tr("%1 · %2 RPM").arg(name).arg(root.rpm)
    }

    // Balanced uses the bar's normal white ink (transparent tint); Quiet is
    // green and Boost is orange, whether Auto is on or off.
    readonly property color tint: switch (root.mode) {
        case "quiet": return "#a2bb84"
        case "boost": return "#ff6d1f"
        default: return "transparent"
    }

    // Quiet -> Balanced -> Boost -> Quiet.
    readonly property var cycleOrder: ["quiet", "normal", "boost"]

    function cycle() {
        const i = root.cycleOrder.indexOf(root.mode)
        const next = root.cycleOrder[(i + 1) % root.cycleOrder.length]
        root.setMode(next)
    }

    function setMode(value) {
        const order = ["quiet", "normal", "boost"]
        if (!order.includes(value)) return
        // Update the icon immediately, like the performance toggle does.
        // The helper writes the same value to disk a moment later.
        if (Config.options?.battery)
            Config.options.battery.fanControl = value
        fanProcess.command = [
            "bash", "-c",
            `exec "$HOME/.local/bin/razer-command-center" --fan-control '${value}'`
        ]
        fanProcess.running = false
        fanProcess.running = true
    }

    Process {
        id: fanProcess
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0)
                console.warn(`[FanMode] setting fan mode failed (exit ${exitCode})`)
        }
    }
}
