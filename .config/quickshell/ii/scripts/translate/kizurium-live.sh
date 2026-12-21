#!/usr/bin/env bash
# Full-desktop live screen translation, toggled from a keybind.
#
#   kizurium-live.sh toggle        start the session, or stop it if running
#   kizurium-live.sh start [lang] [from]
#                                  start it (default: config target/source)
#   kizurium-live.sh stop
#   kizurium-live.sh status
#
# WHY THIS WRAPPER EXISTS (2026-12-12)
#
# 1. "SUPER + T opens a blank screen instead of the actual screen."
#    Kizurium's overlay is a GTK4 layer-shell window whose own stylesheet makes
#    it transparent (priority APPLICATION, 600). This dotfiles' gtk-4.0/gtk.css
#    paints every window opaque at USER priority (800):
#        window, window.background { background-color: @desktop_bg; }
#    so the overlay lost and painted #141313 over the whole desktop -- measured:
#    a full-output capture came back as solid (20,19,19), which is @desktop_bg.
#    Because the overlay hides the screen it is translating, grim then captured
#    that flat colour, OCR found no text and the window sat on "Waiting for
#    translation" forever. Verified fix: run the app against a private
#    XDG_CONFIG_HOME whose gtk.css does not paint windows -> the same session is
#    see-through (desktop visible in the capture). Scoping it here keeps the
#    user's other GTK4 apps themed exactly as before.
#
# 2. The overlay is sized in LOGICAL pixels but grim, called without -s, returns
#    PHYSICAL pixels (1.5x on this 2560x1600 panel), so every card landed 1.5x
#    too far right/down and too large. ~/.local/bin/grim adds -s 1 when
#    KIZURIUM_GRIM_LOGICAL is set, which is exactly the overlay's space.
#
# 3. The region selector (--toggle) is not used at all: the request is a whole
#    desktop session, not a drag-a-region screenshot. We pass the focused
#    monitor's geometry instead.

set -uo pipefail

SELF="$0"
BIN="${KIZURIUM_BIN:-$HOME/.local/bin/kizurium-translator}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/kizurium-translator"
PIDFILE="$STATE/live-hud.pid"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/kizurium-translator/config.toml"
LOG="$STATE/live-hud.log"

# The private GTK config. gtk-4.0/gtk.css is created empty on purpose: an absent
# rule cannot outrank anything, and nothing else in the tree depends on it.
GTK_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/kizurium-translator/gtk-host"

die() { printf '%s\n' "$*" >&2; exit 1; }

prepare_gtk_host() {
    mkdir -p "$GTK_HOME/gtk-4.0" "$GTK_HOME/kizurium-translator" "$STATE"
    if [ ! -f "$GTK_HOME/gtk-4.0/gtk.css" ]; then
        : > "$GTK_HOME/gtk-4.0/gtk.css"
    fi
    # Kizurium reads its settings from XDG_CONFIG_HOME, which we are redirecting,
    # so the real config has to be visible in the private tree.
    ln -sfn "$CONFIG" "$GTK_HOME/kizurium-translator/config.toml"
}

running_pid() {
    [ -f "$PIDFILE" ] || return 1
    local pid
    pid="$(cat "$PIDFILE" 2>/dev/null)" || return 1
    [ -n "${pid:-}" ] || return 1
    # A PID file outlives a crash; the command line is what proves it is ours.
    if [ -r "/proc/$pid/cmdline" ] && tr '\0' ' ' < "/proc/$pid/cmdline" | grep -q "kizurium"; then
        printf '%s' "$pid"
        return 0
    fi
    rm -f "$PIDFILE"
    return 1
}

focused_region() {
    # Hyprland reports width/height in PHYSICAL pixels and scale separately; the
    # layer shell and grim -g both speak LOGICAL pixels, so divide.
    hyprctl monitors -j 2>/dev/null | "${PYTHON:-python3}" -c '
import json, sys
try:
    mons = json.load(sys.stdin)
except Exception:
    sys.exit(1)
m = next((m for m in mons if m.get("focused")), mons[0] if mons else None)
if not m:
    sys.exit(1)
s = float(m.get("scale") or 1.0)
w = int(round(m["width"] / s))
h = int(round(m["height"] / s))
print("%d,%d %dx%d" % (m["x"], m["y"], w, h))
'
}

start_session() {
    local lang="${1:-}"
    local from="${2:-}"
    [ -x "$BIN" ] || die "kizurium-translator not found at $BIN"
    if pid="$(running_pid)"; then
        printf 'already running (pid %s)\n' "$pid"
        return 0
    fi
    prepare_gtk_host

    if [ -f "$CONFIG" ]; then
        # The live session reads its languages once at startup, so the config is
        # the single source of truth and the session is always (re)started from
        # it. "auto" is how the app spells "detect the source language".
        [ -n "$lang" ] && sed -i -E "s/^target = \".*\"\$/target = \"$lang\"/" "$CONFIG"
        [ -n "$from" ] && sed -i -E "s/^source = \".*\"\$/source = \"$from\"/" "$CONFIG"
    fi

    local geom
    geom="$(focused_region)" || die "could not read the focused monitor geometry"
    [ -n "$geom" ] || die "empty monitor geometry"

    XDG_CONFIG_HOME="$GTK_HOME" \
    KIZURIUM_GRIM_LOGICAL=1 \
        setsid "$BIN" --live --region "$geom" >>"$LOG" 2>&1 &
    local pid=$!
    printf '%s' "$pid" > "$PIDFILE"
    printf 'started pid=%s region=%s\n' "$pid" "$geom"
}

stop_session() {
    local pid
    if pid="$(running_pid)"; then
        kill -TERM "$pid" 2>/dev/null
        for _ in $(seq 1 30); do
            [ -d "/proc/$pid" ] || break
            sleep 0.1
        done
        [ -d "/proc/$pid" ] && kill -9 "$pid" 2>/dev/null
        rm -f "$PIDFILE"
        printf 'stopped pid=%s\n' "$pid"
    else
        # The app keeps its own pid file for sessions it believes are live; a
        # mismatch here (crash, logout) would otherwise refuse every new start.
        "$BIN" --stop >/dev/null 2>&1
        printf 'not running\n'
    fi
}

case "${1:-toggle}" in
    toggle)
        if running_pid >/dev/null; then stop_session; else start_session "${2:-}"; fi
        ;;
    start)  start_session "${2:-}" "${3:-}" ;;
    stop)   stop_session ;;
    status)
        if pid="$(running_pid)"; then printf 'running pid=%s\n' "$pid"; else printf 'stopped\n'; fi
        ;;
    region) focused_region ;;
    *) die "usage: $(basename "$SELF") {toggle|start [lang]|stop|status|region}" ;;
esac
