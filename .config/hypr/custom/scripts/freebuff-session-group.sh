#!/usr/bin/env bash
# Stack every Freebuff window into ONE window with a tab bar of sessions.
#
# THE PROBLEM THIS SOLVES: Freebuff's chat is a hosted web page. Clicking a
# session tab reloads that page and waits for their cloud handshake -- measured
# at 3.6-5.8 s per switch here. A session moved to its own window has already
# paid that once, so it switches instantly, but then you are staring at four
# separate windows, which is not what the app looks like when you use it in the
# cloud (one window, every project listed).
#
# Hyprland groups give both: the windows become tabs of a single window frame.
# The group bar IS the project list, and picking a tab is a focus change, not a
# page load -- the same reason the cloud app feels instant.
#
# Usage:
#   freebuff-session-group.sh [group]    stack all Freebuff windows into one
#   freebuff-session-group.sh ungroup    pull them back apart
#
# WHY THIS IS A SCRIPT AND NOT ONE KEYBIND: merging is not a single dispatcher.
# `group.toggle` only ever makes a group of one window (verified here), and
# `group.move_window` reorders inside a group instead of joining one. The call
# that actually joins is `window.move({ into_group = "<direction>" })`, and the
# direction is where the target group happens to sit in the tiling -- so the
# script tries every direction and checks the result in `hyprctl clients` after
# each one. All of that was measured on this machine against two throwaway
# windows before this file was written.
#
# Also measured, so do not "simplify" these away:
#  * `hl.dsp.window.move({window = w, ...})` takes a real window object; a
#    client address as a string is only used to FIND that object in Lua.
#  * Windows must share a workspace to be groupable, so they are all moved to
#    the active one first (the group then lives where you are).
#  * `into_group` is a no-op when no group is in that direction, which is what
#    makes trying all four directions safe. `into_or_create_group` is NOT used
#    on purpose: if it found a non-Freebuff neighbour it would swallow it.

set -uo pipefail
export LC_ALL=C

MODE="${1:-group}"
case "$MODE" in
    group|stack)   MODE=group ;;
    ungroup|split) MODE=ungroup ;;
    *) echo "usage: ${0##*/} [group|ungroup]" >&2; exit 2 ;;
esac

exec python3 - "$MODE" <<'PY'
import json
import subprocess
import sys
import time

MODE = sys.argv[1]
DIRECTIONS = ("u", "d", "l", "r")


def clients():
    out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True).stdout
    try:
        return json.loads(out or "[]")
    except ValueError:
        return []


def hypr_eval(lua):
    return subprocess.run(["hyprctl", "eval", lua], capture_output=True, text=True)


def freebuff_windows():
    wins = []
    for c in clients():
        klass = ((c.get("class") or "") + (c.get("initialClass") or "")).lower()
        if "freebuff" in klass and c.get("mapped", True):
            wins.append(c)
    wins.sort(key=lambda c: c.get("address") or "")
    return wins


def dispatch(body, arg=""):
    """Run one Lua statement (or expression list) and report failure."""
    lua = "function __f(w)\n%s\nend\nfor _, w in ipairs(hl.get_windows() or {}) do\n" \
          "  if (w.address or ''):lower() == '%s' then __f(w) return end\nend\n" \
          "error('freebuff-session-group: window %s is gone')" % (body, arg, arg)
    res = hypr_eval(lua)
    err = (res.stderr or res.stdout or "").strip()
    return not err or "is gone" not in err


def focus(addr):
    return dispatch(
        "  if w.workspace and w.workspace.id then hl.dispatch(hl.dsp.focus({ workspace = w.workspace.id })) end\n"
        "  hl.dispatch(hl.dsp.focus({ window = w }))",
        addr,
    )


def move_to_active_workspace(addr):
    return dispatch(
        "  local ws = hl.get_active_workspace()\n"
        "  if ws then hl.dispatch(hl.dsp.window.move({ workspace = ws.id, window = w })) end",
        addr,
    )


def group_toggle():
    hypr_eval("hl.dispatch(hl.dsp.group.toggle()) error('ok')")


def into_group(addr, direction):
    return dispatch(
        "  hl.dispatch(hl.dsp.window.move({ into_group = '%s' }))" % direction,
        addr,
    )


def out_of_group(addr):
    return dispatch(
        "  hl.dispatch(hl.dsp.window.move({ out_of_group = true }))",
        addr,
    )


def group_of(addr):
    for c in clients():
        if (c.get("address") or "").lower() == addr.lower():
            return tuple(sorted(c.get("grouped") or []))
    return ()


def shares_group(addr, home):
    """True once the window sits in a group together with the home window.

    Checked by membership, not by comparing arrays: the moment a window joins,
    home's own `grouped` list grows, so an equality test against the group as it
    was before the merge would never match.
    """
    members = [a.lower() for a in group_of(addr)]
    return len(members) > 1 and home.lower() in members


def main():
    wins = freebuff_windows()
    if not wins:
        print("freebuff-session-group: no Freebuff window", file=sys.stderr)
        return 1

    if MODE == "ungroup":
        if len(wins) == 1 and not group_of(wins[0]["address"]):
            print("freebuff-session-group: already separate")
            return 0
        for c in wins:
            focus(c["address"])
            out_of_group(c["address"])
            time.sleep(0.15)
        print("freebuff-session-group: ungrouped %d window(s)" % len(wins))
        return 0

    if len(wins) < 2:
        print("freebuff-session-group: only one Freebuff window -- nothing to stack\n"
              "  pop a session out first (right-click its tab -> Move to New Window)", file=sys.stderr)
        return 1

    home = wins[0]["address"]
    # Everything onto the workspace you are looking at: a group lives inside one
    # workspace, and windows elsewhere cannot be joined to it.
    for c in wins:
        move_to_active_workspace(c["address"])
    time.sleep(0.4)

    focus(home)
    group_toggle()
    time.sleep(0.3)
    home_group = group_of(home)
    if not home_group:
        print("freebuff-session-group: could not open a group on the first window", file=sys.stderr)
        return 1

    stacked, failed = 1, []
    for c in wins[1:]:
        addr = c["address"]
        if shares_group(addr, home):
            stacked += 1
            continue
        joined = False
        for direction in DIRECTIONS:
            focus(addr)
            into_group(addr, direction)
            time.sleep(0.2)
            if shares_group(addr, home):
                joined = True
                break
        if joined:
            stacked += 1
        else:
            failed.append(addr)

    focus(home)
    print("freebuff-session-group: %d of %d window(s) in one stack" % (stacked, len(wins)))
    if failed:
        print("  could not join: %s" % ", ".join(failed), file=sys.stderr)
        return 1
    print("  SUPER + ALT + ` cycles the tabs; SUPER + ALT + D fills the screen")
    return 0


sys.exit(main())
PY
