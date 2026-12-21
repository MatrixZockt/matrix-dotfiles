#!/usr/bin/env bash
# Where did this window come from?
#
#   launch-source.sh <pid>   ->   asked | script | none
#
# The rule this answers (user, 2026-12-14): when a different app turns up over
# a fullscreen one, the fullscreen app gives the screen back -- unless a SCRIPT
# opened that app. A printout of "asked" or "script" is what makes that one
# decision possible; "none" means open.sh never started it at all, i.e. an app
# spawned it itself (a link, an OAuth hand-off), which is the other half of
# "a different app" and takes the screen.
#
# The answer comes from open.sh's launch registry, because the process
# environment cannot be read: Chromium and Electron clear their own dumpable
# flag, so /proc/<pid>/environ is Permission denied for exactly the apps this
# matters for. The registry's fourth column is the source -- `asked` when the
# shell asked for the launch (a click), absent for every other caller.
#
# The pid is walked UP the process tree: open.sh records the pid of the wrapper
# it started, and the app that owns the window may be one or two forks below
# it. The walk stops at 12 steps or at init, whichever comes first.
set -u

pid="${1:-0}"
registry="${XDG_RUNTIME_DIR:-/tmp}/ii-super-launched"
# The same 45 seconds the compositor's sweep uses: long enough for a slow app
# to map, short enough that a stale line cannot claim a window opened later.
window_secs=45

declare -A marks=()
now=$(date +%s)
if [ -r "$registry" ]; then
    while read -r p ts _ws mark; do
        case "${p:-}" in ''|*[!0-9]*) continue ;; esac
        [ $((now - ${ts:-0})) -le "$window_secs" ] || continue
        if [ "${mark:-}" = "asked" ]; then
            marks[$p]=asked
        else
            marks[$p]=script
        fi
    done <"$registry"
fi

for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    case "${pid:-}" in ''|0|1) break ;; esac
    if [ -n "${marks[$pid]:-}" ]; then
        echo "${marks[$pid]}"
        exit 0
    fi
    stat_line="$(cat "/proc/$pid/stat" 2>/dev/null)" || break
    [ -n "$stat_line" ] || break
    # The comm field is parenthesised and may contain spaces, so cut through
    # the LAST ')' and take the first field after it: that is ppid.
    rest="${stat_line##*) }"
    pid="${rest%% *}"
    case "${pid:-}" in ''|*[!0-9]*) break ;; esac
done

echo none
