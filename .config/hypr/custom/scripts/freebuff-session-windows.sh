#!/usr/bin/env bash
# Cycle focus between Freebuff Desktop windows -- or between the tabs of one
# stacked window, once they are stacked.
#
# WHY: Freebuff's chat is a hosted web page, and clicking a session tab makes it
# reload and re-handshake with their server (~5 s on this machine). A session
# moved to its own window has already paid that once, so switching between
# them is just a focus change -- the same thing Claude's app does when you pick
# another conversation. freebuff-session-group.sh then folds those windows into
# one tabbed window, and this key walks the tabs.
#
# WHICH ONE IT DOES: if the Freebuff windows all live in one Hyprland group, it
# advances that group's tab. Otherwise it focuses the next Freebuff window. The
# group check is on purpose -- group.next() is a no-op on an ungrouped window,
# so a single key cannot just always call it.
#
# Usage: freebuff-session-windows.sh [cycle|prev]
#
# Order is the window address, which is stable for the life of a window, so
# repeated presses walk the same ring in the same direction.
#
# WHY THE WINDOW PATH IS LUA: this Hyprland is the Lua-config build, where every
# legacy `hyprctl dispatch <name> <args>` string is parsed as Lua. The first
# version of this script called
#
#     hyprctl dispatch focuswindow address:0x...
#
# which does not merely fail quietly -- it comes back as
#
#     error: ... ')' expected near 'address'        (exit 7)
#
# so the key was a no-op. `hyprctl eval` with hl.dsp.focus is the form that
# actually dispatches here (same reason the freebuff-desktop launcher uses it).

set -uo pipefail
export LC_ALL=C

MODE="${1:-cycle}"
case "$MODE" in
    cycle|next) MODE=next ;;
    prev|back)  MODE=prev ;;
    *) echo "usage: ${0##*/} [cycle|prev]" >&2; exit 2 ;;
esac

out=$(python3 - "$MODE" <<'PY'
import json
import subprocess
import sys

mode = sys.argv[1]


def clients():
    out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True).stdout
    try:
        return json.loads(out or "[]")
    except ValueError:
        return []


def hypr_eval(lua):
    return subprocess.run(["hyprctl", "eval", lua], capture_output=True, text=True)


wins = [c for c in clients()
        if "freebuff" in ((c.get("class") or "") + (c.get("initialClass") or "")).lower()
        and c.get("mapped", True)]
if not wins:
    print("NO_WINDOW")
    sys.exit(1)

wins.sort(key=lambda c: c.get("address") or "")

# One stack already? Then the key means "next tab", not "next window".
groups = [tuple(sorted(c.get("grouped") or [])) for c in wins]
stacked = len(wins) > 1 and all(groups) and len(set(groups)) == 1

if stacked:
    call = "hl.dispatch(hl.dsp.group.next())" if mode == "next" else "hl.dispatch(hl.dsp.group.prev())"
    hypr_eval(call + " error('ok')")
    print("GROUP " + str(len(wins)))
    sys.exit(0)

# Not stacked: plain window switching, two steps so a window on another
# workspace is reachable (focus alone does nothing there).
active = json.loads(subprocess.run(["hyprctl", "activewindow", "-j"],
                                   capture_output=True, text=True).stdout or "{}")
addr = (active.get("address") or "").lower()
cur = next((i for i, w in enumerate(wins) if (w.get("address") or "").lower() == addr), -1)
if cur < 0:
    target = wins[0]
elif len(wins) == 1:
    target = wins[0]
elif mode == "prev":
    target = wins[((cur - 2) % len(wins)) + 1]
else:
    target = wins[(cur % len(wins)) + 1]

want = (target.get("address") or "").lower()
hypr_eval("""
local want = '%s'
for _, w in ipairs(hl.get_windows() or {}) do
    if (w.address or ''):lower() == want then
        if w.workspace and w.workspace.id then
            hl.dispatch(hl.dsp.focus({ workspace = w.workspace.id }))
        end
        hl.dispatch(hl.dsp.focus({ window = w }))
        error('ok')
    end
end
error('missing')
""" % want)
print("WINDOW %d" % len(wins))
PY
)
rc=$?

case "$out" in
    GROUP\ *)  printf 'freebuff-session-windows: tab -> %s\n' "${out#GROUP }" ;;
    WINDOW\ *) printf 'freebuff-session-windows: window -> %s\n' "${out#WINDOW }" ;;
    NO_WINDOW) echo "freebuff-session-windows: no Freebuff window" >&2; exit 1 ;;
    *)         printf 'freebuff-session-windows: %s\n' "$out" >&2; exit "$rc" ;;
esac
