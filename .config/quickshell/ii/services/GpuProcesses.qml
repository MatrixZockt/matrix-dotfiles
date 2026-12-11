pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common

/**
 * GpuProcesses — WHICH program is using the graphics card, not just how busy
 * the card is as a whole.
 *
 * The task manager could already answer "the card is at 35%" and not "because
 * of what". On a laptop with two graphics chips that gap is the whole question:
 * the card can read a third-busy with nothing deliberately opened, because the
 * desktop shell, the browser's compositor and a mail client's renderer all hold
 * the card open and redraw into it.
 *
 * WHERE THE NUMBERS COME FROM
 * ---------------------------
 * Two sources, because no single one covers a laptop with two graphics chips:
 *
 *   1. **DRM fdinfo, per process** (`scripts/system/gpu_processes.py`). Every
 *      process holding a graphics device open has cumulative per-engine
 *      nanosecond counters in `/proc/<pid>/fdinfo/<fd>`:
 *
 *          drm-engine-render:   1234567890 ns
 *          drm-engine-copy:            0 ns
 *
 *      Two reads against the wall clock give the share of the card that
 *      process used in between — the same rate arithmetic the process table
 *      already does for CPU. Works for Intel (i915/xe) and amdgpu, and it is
 *      the kernel's own accounting rather than an estimate.
 *
 *   2. **`nvidia-smi pmon -c 1`**, the only NVIDIA interface that names a PID
 *      for GRAPHICS clients, for work that runs on the dGPU. It is consulted
 *      only while it is answering with numbers: this driver prints `-` for
 *      `sm` on every client, and parsing that as "0" is exactly how the whole
 *      column read 0% for every app while the compositor was plainly drawing.
 *      The helper asks once per boot and stops asking if the answer is `-`
 *      everywhere, because each spawn wakes a card that had gone to sleep.
 *
 * Neither gives memory in bytes for a process; that stays where it was, in the
 * card-wide readout (SystemNow's VRAM row). This column is utilisation — the
 * number that answers "what is working".
 *
 * COST, AND WHY IT IS GATED
 * -------------------------
 * One short python spawn per sample (no nvidia-smi on a driver that does not
 * answer), gated by `setActive` — the same owner convention ProcessList and
 * HardwareStats use — at 2 s, the process table's own cadence. Closed task
 * manager, no spawns; an idle boot is never woken by this file.
 */
Singleton {
    id: root

    // ── Who is looking ───────────────────────────────────────────────────
    // A SET of owners rather than a flag, for the reason spelled out in
    // ProcessList: with more than one surface able to want these numbers, a
    // bool means the last writer decides for everybody.
    property var _owners: ({})
    readonly property bool active: Object.keys(root._owners).length > 0

    function setActive(owner, want): void {
        const next = Object.assign({}, root._owners);
        if (want)
            next[owner] = true;
        else
            delete next[owner];
        const wasActive = root.active;
        root._owners = next;
        // First surface in gets a reading straight away instead of an empty
        // column for two seconds.
        if (!wasActive && root.active)
            root.poll();
    }

    // ── State ────────────────────────────────────────────────────────────
    // True when the machine publishes per-process GPU counters at all. A
    // desktop that does (Intel, amdgpu, or a driver that answers pmon) reads
    // true even while everything is idle — that is a measurement of zero. Only
    // a machine with nothing to read shows "—", rather than a wall of zeroes
    // that would look like measured idleness — the bug this replaced.
    property bool available: false
    // pid -> { sm, mem }, replaced wholesale per sample.
    property var perPid: ({})
    // Bumped per sample so views (and ProcessList's row builder) re-evaluate.
    property int revision: 0

    /**
     * The card's utilisation for one row: the SUM over the row's processes.
     *
     * A grouped row is an application, and an application can be several
     * clients (a browser's gpu-process plus its renderers), so the row means
     * "what this app is doing to the card", which is the sum. Capped at 100
     * because two processes at 60% each is not 120% of a card.
     */
    function percentFor(pids): real {
        if (!pids || pids.length === 0)
            return 0;
        const table = root.perPid;
        let sum = 0;
        for (let i = 0; i < pids.length; i++) {
            const entry = table[pids[i]];
            if (entry)
                sum += entry.sm;
        }
        return Math.min(100, sum);
    }

    function parse(text): void {
        let data = null;
        try {
            data = JSON.parse(String(text ?? ""));
        } catch (error) {
            // A partial read is not a measurement: keep the last table rather
            // than blanking the column to zeroes.
            return;
        }
        if (!data || typeof data.pids !== "object" || data.pids === null)
            return;
        const next = {};
        const table = data.pids;
        for (const pid in table) {
            const entry = table[pid];
            if (!entry)
                continue;
            const pct = Number(entry.pct);
            next[pid] = {
                sm: Number.isFinite(pct) ? pct : 0,
                mem: Number(entry.mem ?? 0) || 0
            };
        }
        root.perPid = next;
        // Driven by the machine, not by the sample: a desktop that publishes
        // engine counters but happens to be idle is "0%", which is a reading.
        // Only a machine that publishes none at all gets the "—" column.
        root.available = data.available === true;
        root.revision++;
    }

    function poll(): void {
        if (pollProc.running)
            return;
        pollProc.running = true;
    }

    Process {
        id: pollProc
        command: ["python3", `${Directories.scriptPath}/system/gpu_processes.py`]
        stdout: StdioCollector {
            onStreamFinished: root.parse(this.text)
        }
        // A card that is asleep, a driver that is mid-reset: the read simply
        // yields nothing, and the last known table stays until a sample lands.
        stderr: StdioCollector {}
    }

    Timer {
        // The process table samples on the resources tick (~2 s); matching it
        // means one fresh set of numbers per table rebuild rather than numbers
        // that move under a table that is not being rebuilt.
        interval: 2000
        repeat: true
        running: root.active
        triggeredOnStart: true
        onTriggered: root.poll()
    }
}
