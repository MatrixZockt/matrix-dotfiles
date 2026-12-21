#!/bin/bash
# Restart the desktop shell (quickshell ii). Lives outside /tmp so a wiped
# tmpdir can't leave us "verifying" against a shell that never restarted.
#
# Hardened against the double-instance race: two racing `qs` processes fight
# over layer surfaces and the global-shortcut registration, which is how the
# SUPER key "died" once. Kill EVERY old instance and WAIT until the process
# table is clean before starting the new one.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

# The pointer's theme, stated here as well as in scripts/launch/shell.sh -- this
# launcher bypasses that script (`setsid qs` below) and so used to hand the
# shell whatever its own parent had. That parent can be a session started
# before the borderless Bibata themes were removed, i.e. it can name
# `Bibata-Modern-Ice-NoLine`, which is not installed: every app the shell then
# launches inherits a theme that resolves to nothing and draws a fallback
# pointer (the plain white arrow reported inside some apps). One installed name,
# never swapped per mode or per window.
export XCURSOR_THEME=Bibata-Modern-Ice

# Take the shell's ATTACHED helpers down with it, before the shell itself.
#
# pkill below ends `qs` and nothing else: every long-lived helper the shell
# spawned -- the `nmcli monitor` wrapper, `udevadm monitor`, the `wl-paste`
# watchers, the python input watcher -- stays behind, reparented to init, still
# holding memory and a D-Bus connection to a shell that no longer exists. One
# set leaked per restart until this was added (measured 2026-10-16: sixteen
# `nmcli monitor` processes at once). Order matters: the parent link is what
# identifies a helper as the shell's, and it is gone the moment the shell dies.
# Applications are spared -- they detach with `setsid` and the helper only takes
# processes still attached to the shell's session (see shell-tree.sh, and its
# `--self-test`).
tree_helper="$HOME/.config/quickshell/ii/scripts/launch/shell-tree.sh"
if [ -r "$tree_helper" ]; then
    # shellcheck source=/dev/null
    . "$tree_helper"
    stopped=$(shell_tree_stop "$(pgrep -f '[q]s -c ii' 2>/dev/null | tr '\n' ' ')")
    [ "$stopped" -gt 0 ] && echo "stopped $stopped attached helper process(es)"
fi

pkill -f '[q]s -c ii' 2>/dev/null
for _ in $(seq 1 24); do
    pgrep -f '[q]s -c ii' >/dev/null || break
    sleep 0.25
done
if pgrep -f '[q]s -c ii' >/dev/null; then
    pkill -9 -f '[q]s -c ii' 2>/dev/null
    sleep 0.5
fi

# Kill the shell's own clipboard watcher, which shell_tree_stop cannot reach.
#
# The watcher is `wl-paste --watch bash -c "cat >/dev/null; echo changed"`,
# started by Cliphist.qml. It is a child of `qs`, so tree stop should take it --
# but it can be reparented to init in the gap before pkill runs, and then it
# survives forever: one per restart, all of them waking on every clipboard
# change (measured 2026-12-13: 32 of them at once, after the Ctrl+V freeze).
#
# Match on the MISSING --type argument. The plain-text and image watchers are
# started by hyprland (execs.lua) and DO carry `--type`; they must survive a
# shell restart, because only hyprland restarts them -- a logout does. Filtering
# this way kills the shell's watcher and nothing else.
#
# Two checks, both read from /proc, not one fuzzy match: argv[0] must BE
# wl-paste (so a shell whose command line mentions the pattern is never hit),
# and the whole argv must carry no --type.
for _pid in $(pgrep -f wl-paste 2>/dev/null); do
    _argv=$(tr '\0' '\n' < "/proc/$_pid/cmdline" 2>/dev/null)
    [ -n "$_argv" ] || continue
    case "$(printf '%s\n' "$_argv" | head -1)" in
        */wl-paste|wl-paste) ;;                           # only the real binary
        *) continue ;;
    esac
    case "$_argv" in *--watch*) ;; *) continue ;; esac    # a watcher only
    case "$_argv" in *--type*) continue ;; esac           # hyprland's, keep
    kill "$_pid" 2>/dev/null
    echo "stopped the shell's stray clipboard watcher (pid $_pid)"
done

# Through shell.sh, NOT `qs -c ii` directly.
#
# This line used to be `setsid qs -c ii`, which made this file a THIRD launcher
# with its own environment: everything shell.sh pins for the shell and every app
# it launches -- XCURSOR_THEME, PATH with ~/.local/bin, and XDG_DATA_DIRS with
# the flatpak export dirs -- simply did not apply to a restart from here. The
# symptom is a desktop that behaves differently depending on which launcher
# started it, which is how the cursor and the app search have each broken before
# (see the XCURSOR_THEME note above: it is stated twice for this exact reason).
#
# shell.sh is the one place those pins live, and after the pkill above there is
# no shell for its guard to find, so it starts one. Its stamp-file check ("a
# shell started in the last 10 s") is the only thing that can make this a no-op,
# and a restart within 10 s of the last start is a duplicate by definition.
setsid bash "$HOME/.config/quickshell/ii/scripts/launch/shell.sh" \
    > /tmp/qs-restart.log 2>&1 < /dev/null &
sleep 4
count=$(pgrep -cf '[q]s -c ii')
new=$(pgrep -f '[q]s -c ii' | head -1)
if [ -n "$new" ] && [ "$count" -eq 1 ]; then
    echo "shell restarted: pid $new (single instance)"
elif [ -n "$new" ]; then
    echo "WARNING: $count instances running (pids: $(pgrep -f '[q]s -c ii' | tr '\n' ' '))" >&2
else
    echo "ERROR: shell did not come up; see /tmp/qs-restart.log" >&2
    exit 1
fi
