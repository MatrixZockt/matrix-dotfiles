#!/usr/bin/env bash
# Bitwarden, opened so the FIRST press shows the window.
#
# The app has "start to tray" enabled in its own settings (`startToTray` in
# ~/.config/Bitwarden/data.json), and it means it literally: a cold start maps
# no window at all. The tray icon appears, the vault runs, nothing is on screen.
# A start while an instance is ALREADY running is different -- the new process
# hands over to the running one and the running one shows itself -- which is
# why the app has always needed two clicks.
#
# Measured on this machine: a cold start maps no window, a second start makes
# the running instance show its window, and a window closed with X may end up
# parked in the tray vault (`special:tray`) with no window on a desktop.
#
# So this does the second click itself, and keeps trying until a window is
# actually visible: waiting a fixed short time and nudging ONCE could miss a
# cold start whose first instance was still reading its data directory. The
# repeat stops the moment any Bitwarden window exists.
#
# It also refuses to add a pointless start when a window is already open: the
# app would ignore it, so the launcher focuses what is there instead. A parked
# window is moved back to the current desktop.
set -u

app="${BITWARDEN_BIN:-bitwarden-desktop}"
nudge_ms=1500
timeout_ms=20000

# Prints one line per Bitwarden window: "<address>\t<wsid>\t<wsname>".
# `hyprctl clients -j` is one JSON blob, so it is parsed rather than grepped --
# the field order in that blob is not ours to rely on. The match is the
# Electron WM class (StartupWMClass=Bitwarden in the .desktop file), the same
# thing the float rule in hypr/rules.lua keys on. A browser tab merely titled
# "... - Bitwarden" carries a different class and cannot pass for the app.
bitwarden_windows() {
    hyprctl clients -j 2>/dev/null | python3 -c '
import json, sys
try:
    clients = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for c in clients:
    if c.get("class") == "Bitwarden":
        ws = c.get("workspace") or {}
        print(c.get("address", ""), ws.get("id", "-"), ws.get("name", ""), sep="\t")
'
}

# Show an existing window: bring a parked one out of the vault and onto the
# current desktop, otherwise focus it where it is. The workspace switch comes
# first because focusing a window on another workspace is a silent no-op (the
# shell's own focus helper, GlobalStates.qml, does the same two steps).
show_existing() {
    local addr="$1" wsid="$2" wsname="$3"
    if [ "$wsname" = "special:tray" ]; then
        local target
        target=$(hyprctl activeworkspace -j 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    w = d.get("id", 0)
    print(w if isinstance(w, int) and w > 0 else "")
except Exception:
    sys.exit(0)
')
        [ -n "$target" ] || target=1
        hyprctl dispatch "hl.dsp.window.move({ workspace = ${target}, follow = true, window = \"address:${addr}\" })" >/dev/null 2>&1
    else
        case "$wsid" in
            ''|'-'|*[!0-9]*) ;;
            *) hyprctl dispatch "hl.dsp.focus({ workspace = ${wsid} })" >/dev/null 2>&1 ;;
        esac
    fi
    hyprctl dispatch "hl.dsp.focus({ window = hl.get_window(\"address:${addr}\") })" >/dev/null 2>&1
}

line="$(bitwarden_windows | head -1)"
if [ -n "$line" ]; then
    IFS=$'\t' read -r addr wsid wsname <<<"$line"
    show_existing "$addr" "$wsid" "$wsname"
    exit 0
fi

start_ms=$(date +%s%3N)
deadline_ms=$(( start_ms + timeout_ms ))
last_nudge=$start_ms

"$app" "$@" &
started=$!

# Poll rather than sleep a guessed amount: on a warm profile the window is up
# in well under a second, and a cold start that has not mapped one yet gets
# another nudge every nudge_ms until it does.
while :; do
    line="$(bitwarden_windows | head -1)"
    if [ -n "$line" ]; then
        IFS=$'\t' read -r addr wsid wsname <<<"$line"
        # It appeared in the tray vault rather than on a desktop: bring it out.
        [ "$wsname" = "special:tray" ] && show_existing "$addr" "$wsid" "$wsname"
        # Stay with the app, as open.sh does: the pid chain from the shell's
        # launcher down to the window's process is what tells the compositor
        # this window was opened from here (and should join the layout rather
        # than float like the browser extension's copy).
        wait "$started" 2>/dev/null
        exit 0
    fi
    now=$(date +%s%3N)
    if [ $(( now - last_nudge )) -ge "$nudge_ms" ]; then
        last_nudge=$now
        # The start the user used to make by hand: it finds the instance
        # above, hands over, and that instance shows its window. Repeated
        # because a cold start may not be listening yet on the first try.
        "$app" "$@" >/dev/null 2>&1
    fi
    [ "$now" -ge "$deadline_ms" ] && break
    sleep 0.1
done

# No window in 20s. Leave the app running (it may still be migrating or
# waiting on a slow profile) rather than kill a vault that is about to appear.
kill -0 "$started" 2>/dev/null || exit 1
wait "$started" 2>/dev/null
exit 0
