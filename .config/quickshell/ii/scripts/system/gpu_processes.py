#!/usr/bin/env python3
"""Per-process GPU utilisation, as JSON on stdout.

Why this file exists
--------------------
The task manager's GPU column used to be fed by `nvidia-smi pmon -c 1`, which
is the only NVIDIA interface that attributes work to a pid. On this machine
that column read 0% for every single row, and the reason is not the apps:
pmon printed `-` for `sm` on every client --

    # gpu  pid  type  sm  mem  enc  dec  jpg  ofa  command
        0  3695     G    -    -    -    -    -    -  Xorg

-- because the driver stopped reporting per-client shader utilisation on this
generation. `-` was parsed as "0", so a card driving the whole desktop looked
exactly like an idle one. (`nvidia-smi --query-gpu=utilization.gpu` said 0% at
the same moment, with the compositor plainly drawing.)

What the kernel DOES expose is per-file DRM engine time, in the fdinfo of every
process holding a graphics device open. For i915 here:

    # /proc/<pid>/fdinfo/<fd>
    drm-engine-render:   1234567890 ns
    drm-engine-copy:            0 ns
    drm-engine-video:     9876543 ns

Those are cumulative nanoseconds that file spent executing on that engine, so
two reads compared against the wall clock give the share of the card a process
used in between -- the same arithmetic the process table already does for CPU
time, on the GPU's own counters. It is the kernel's accounting, not an
estimate, and it works for Intel (i915/xe) and amdgpu. NVIDIA's proprietary
driver does not publish these, which is why pmon is still consulted -- but only
while it is actually answering with numbers.

Output
------
  {"available": true, "elapsed": 1.98,
   "pids": {"1234": {"pct": 12.3, "mem": 0}}}

`available` is false only when the machine published no engine counters at all
(no DRM driver that supports them), so a view can show "—" instead of a wall of
zeroes that would read as measured idleness -- the bug that started this.

`pct` is a percentage of the GPU, summed over every engine class and capped at
100: a process rendering and decoding at once is using both parts of the card,
but it still cannot use 120% of it.

State between samples lives in $XDG_RUNTIME_DIR (a few kB, removed on logout),
because the counters are cumulative: the rate is a difference, and a stateless
sampler would have to read every fdinfo twice per tick.

  --once / no state          print a zeroed table (first sample after login)
  II_GPU_PROC_STATE=path     override the state file (tests, two shells)
"""

import json
import os
import subprocess
import sys
import time

STATE = os.environ.get(
    "II_GPU_PROC_STATE",
    os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "ii-gpu-processes.json"),
)

ENGINE_PREFIX = "drm-engine-"


def engine_times(pid):
    """Engine nanoseconds for one pid, or None if it holds no graphics fd.

    One line per engine class, each holding the LARGEST value read for that
    class across the process's descriptors -- never the sum.

    Summing was the first version and it was wrong by exactly the number of
    descriptors: i915 reports the same per-file counters on every fd of the
    same DRM file, so Hyprland's twelve descriptors each said "render: 568 ms"
    and the sum claimed 6.8 seconds of work in a 2-second window. Every
    process with more than one output was pinned to the 100% cap, which is how
    a compositor came to read 100% of the GPU. The maximum is the process's
    actual engine time; the SUM is only over the engine CLASSES, which are
    separate hardware blocks that really do run in parallel.
    """
    base = f"/proc/{pid}/fdinfo"
    try:
        entries = os.listdir(base)
    except OSError:
        return None
    # (drm client id, engine class) -> largest ns seen. One DRM client can be
    # open on several descriptors (`dup`, one per output) and the kernel
    # reports the SAME counters on each of them; the client is the unit that
    # owns GPU work, so it is counted once. Different clients of the same
    # process are different work, so THOSE add up.
    latest = {}
    for entry in entries:
        client = None
        engine = None
        try:
            with open(f"{base}/{entry}") as handle:
                for line in handle:
                    if line.startswith("drm-client-id:"):
                        client = line.partition(":")[2].strip()
                    elif line.startswith(ENGINE_PREFIX):
                        # "drm-engine-render:  1234 ns"
                        name, _, value = line.partition(":")
                        fields = value.strip().split()
                        if not fields:
                            continue
                        try:
                            nanos = int(fields[0])
                        except ValueError:
                            continue
                        engine = name.strip()
                        key = (client, engine)
                        if nanos > latest.get(key, -1):
                            latest[key] = nanos
        except OSError:
            continue
    if not latest:
        return None
    return sum(latest.values())


def start_time(pid):
    """Kernel start time of a pid, in clock ticks -- pid reuse detector."""
    try:
        with open(f"/proc/{pid}/stat") as handle:
            line = handle.read()
    except OSError:
        return None
    end = line.rfind(")")
    if end < 0:
        return None
    fields = line[end + 2:].split()
    if len(fields) < 20:
        return None
    try:
        return int(fields[19])
    except ValueError:
        return None


def load_state():
    try:
        with open(STATE) as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save_state(data):
    try:
        directory = os.path.dirname(STATE)
        if directory:
            os.makedirs(directory, exist_ok=True)
        tmp = f"{STATE}.{os.getpid()}.tmp"
        with open(tmp, "w") as handle:
            json.dump(data, handle)
        os.replace(tmp, STATE)
    except OSError:
        # A read-only or full runtime dir means the next sample starts over
        # rather than the table freezing on stale numbers.
        pass


def pmon_table():
    """{pid: sm%} from nvidia-smi, or None when the driver will not say.

    `-` is pmon's "no activity reported", which on a driver that never reports
    is indistinguishable from idle -- so a table where EVERY value is `-` is
    treated as "this driver does not answer", not as "nothing is running".
    """
    try:
        result = subprocess.run(
            ["nvidia-smi", "pmon", "-c", "1"],
            capture_output=True, text=True, timeout=8,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    table = {}
    numeric = False
    for line in result.stdout.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        fields = line.split()
        if len(fields) < 5:
            continue
        try:
            pid = int(fields[1])
        except ValueError:
            continue
        raw = fields[3]
        if raw == "-":
            table[pid] = 0.0
            continue
        try:
            table[pid] = float(raw)
            numeric = True
        except ValueError:
            continue
    return table if numeric else None


def main():
    now = time.monotonic()
    previous = load_state()
    previous_times = previous.get("pids") or {}
    previous_clock = previous.get("t")
    pmon_ok = bool(previous.get("pmon_ok"))

    current = {}
    starts = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        pid = int(entry)
        total = engine_times(pid)
        if total is None:
            continue
        current[pid] = total
        starts[pid] = start_time(pid)

    elapsed = None
    if isinstance(previous_clock, (int, float)):
        elapsed = now - previous_clock

    pids = {}
    if elapsed is not None and 0.05 < elapsed < 60:
        elapsed_ns = elapsed * 1e9
        for pid, total in current.items():
            before = previous_times.get(str(pid))
            # No previous reading, or the pid was reused by a different
            # process: its counters started at zero, so its share of this
            # window is its whole total.
            if before is None or previous.get("starts", {}).get(str(pid)) != starts.get(pid):
                before = 0
            delta = total - before
            if delta < 0:
                delta = total
            pids[str(pid)] = {
                "pct": round(min(100.0, 100.0 * delta / elapsed_ns), 1),
                "mem": 0,
            }

    # NVIDIA clients: only while pmon is known to answer with numbers. The
    # first sample asks once; a driver that replies `-` everywhere is not asked
    # again this boot, because each spawn wakes the card out of its low-power
    # state for a number that is always missing.
    if pmon_ok or elapsed is None or "pmon_ok" not in previous:
        table = pmon_table()
        if table is not None:
            pmon_ok = True
            for pid, sm in table.items():
                key = str(pid)
                entry = pids.get(key, {"pct": 0.0, "mem": 0})
                entry["pct"] = round(min(100.0, max(entry["pct"], sm)), 1)
                pids[key] = entry
        elif pmon_ok:
            pmon_ok = False

    save_state({
        "t": now,
        "pids": {str(pid): total for pid, total in current.items()},
        "starts": {str(pid): start for pid, start in starts.items()},
        "pmon_ok": pmon_ok,
    })

    json.dump({
        # The column is only meaningful if the machine publishes counters. A
        # machine whose only GPU is NVIDIA keeps the old behaviour: the caller
        # shows "—" rather than pretending to have measured zero.
        "available": bool(current) or pmon_ok,
        "elapsed": round(elapsed, 2) if elapsed else 0,
        "pids": pids,
    }, sys.stdout)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
