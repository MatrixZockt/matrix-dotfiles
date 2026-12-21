#!/usr/bin/env bash
# snip-cursor-lock.sh -- keep the pointer on the real panel while snipping.
#
# custom/pointer-edges.lua adds two thin headless outputs (HEADLESS-L and
# HEADLESS-R) so the pointer can travel past the left/right screen edge for
# the side-bar edge hover. While the region selector is open that extra travel
# is a bug: the selector surface only exists on the real monitor, so a fast
# pointer can leave it and the crosshair/drag stops working.
#
# Hyprland clamps the pointer to the layout of the existing monitors. Removing
# the two headless outputs for the lifetime of the selector makes the real
# panel the ONLY monitor in the layout, so the compositor itself keeps the
# pointer inside the screen no matter how fast or far it is moved.
#
#   on|lock    remove the edge strips (call BEFORE opening the selector)
#   off|unlock recreate them and park their workspaces at 101/102
#   status     print whether the strips are present

set -u

# Serialize on/off calls: closing and reopening the selector quickly must not
# let an old "off" recreate the strips after the new "on" removed them.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/snip-cursor-lock.lock"
flock 9

LEFT_NAME="HEADLESS-L"
RIGHT_NAME="HEADLESS-R"

park_strip_workspaces() {
    python3 - <<'PY'
import json
import subprocess

wanted = {"HEADLESS-L": 101, "HEADLESS-R": 102}
try:
    raw = subprocess.check_output(["hyprctl", "monitors", "-j"], text=True, timeout=2)
    monitors = json.loads(raw)
except Exception:
    monitors = []
for mon in monitors:
    name = mon.get("name", "")
    want = wanted.get(name)
    if not want:
        continue
    wid = (mon.get("activeWorkspace") or {}).get("id")
    if wid and 1 <= wid <= 100 and wid != want:
        code = ("hl.dispatch(hl.dsp.workspace.change_id({ workspace = %d, id = %d }))"
                % (wid, want))
        subprocess.run(["hyprctl", "eval", code],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
PY
}

strips_present() {
    hyprctl monitors 2>/dev/null | grep -q 'HEADLESS-'
}

# Removing outputs makes Hyprland recenter the pointer. Put it back where it
# was (clamped onto the real panel if it was parked in a strip).
restore_cursor() {
    local saved="$1"
    [ -n "$saved" ] || return 0
    python3 - "$saved" <<'PY'
import json
import subprocess
import sys

try:
    sx, sy = (float(v) for v in sys.argv[1].replace(" ", "").split(","))
    raw = subprocess.check_output(["hyprctl", "monitors", "-j"], text=True, timeout=2)
    monitors = json.loads(raw)
except Exception:
    sys.exit(0)

panel = None
for mon in monitors:
    if not str(mon.get("name", "")).startswith("HEADLESS"):
        panel = mon
        break
if not panel:
    sys.exit(0)

scale = float(panel.get("scale") or 1) or 1
mx = float(panel.get("x") or 0)
my = float(panel.get("y") or 0)
lw = float(panel.get("width") or 0) / scale
lh = float(panel.get("height") or 0) / scale
if lw <= 1 or lh <= 1:
    sys.exit(0)

tx = min(max(sx, mx + 1), mx + lw - 1)
ty = min(max(sy, my + 1), my + lh - 1)
code = 'hl.dispatch(hl.dsp.cursor.move({ x = "%d", y = "%d" }))' % (round(tx), round(ty))
subprocess.run(["hyprctl", "eval", code], stdout=subprocess.DEVNULL,
               stderr=subprocess.DEVNULL, timeout=2)
PY
}

case "${1:-status}" in
    on|lock)
        cursor_before="$(hyprctl cursorpos 2>/dev/null || true)"
        hyprctl output remove "$LEFT_NAME" >/dev/null 2>&1 || true
        hyprctl output remove "$RIGHT_NAME" >/dev/null 2>&1 || true
        # Wait briefly so the selector opens only after the layout has shrunk
        # to the real panel; the cursor then cannot enter a removed output.
        for _ in $(seq 1 75); do
            strips_present || break
            sleep 0.02
        done
        restore_cursor "$cursor_before"
        ;;
    off|unlock)
        hyprctl output create headless "$LEFT_NAME" >/dev/null 2>&1 || true
        hyprctl output create headless "$RIGHT_NAME" >/dev/null 2>&1 || true
        # The monitor rules (size/position) are stored by name and reapply to
        # the new outputs; park their workspaces once they exist.
        for _ in $(seq 1 25); do
            hyprctl monitors 2>/dev/null | grep -q "$LEFT_NAME" \
                && hyprctl monitors 2>/dev/null | grep -q "$RIGHT_NAME" && break
            sleep 0.02
        done
        park_strip_workspaces
        ;;
    status)
        if strips_present; then
            echo "strips: present"
        else
            echo "strips: removed (snip cursor lock active)"
        fi
        ;;
    *)
        echo "usage: $0 on|off|status" >&2
        exit 2
        ;;
esac
