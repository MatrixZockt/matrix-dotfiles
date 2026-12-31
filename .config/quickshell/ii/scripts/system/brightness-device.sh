#!/usr/bin/env bash
# ── KEYBOARD this laptop (this laptop-0510) patch: the RIGHT backlight ──────────────────
#
# This machine exposes TWO backlight devices: `intel_backlight` (the iGPU,
# which actually drives the built-in panel) and `nvidia_0` (the dGPU's
# controls, which change nothing you can see). Plain `brightnessctl` picks
# whichever the kernel lists first -- here that is nvidia_0 -- so every
# brightness change silently went to a device that does not drive the screen:
# the keys "fired", the display stayed the same.
#
# This script is the one canonical brightness entry point. It resolves the
# correct device from the DRM state instead of trusting enumeration order:
# find the connector named like the panel (eDP-*) that is `connected`, then
# take the backlight whose sysfs device sits under that connector's device
# (matches the iGPU backlight exactly, and would also pick a connected
# connector's backlight on other Optimus laptops).
#
# Usage:
#   brightness-device.sh device    print the resolved backlight device name
#   brightness-device.sh read      print "a b c CUR MAX" (Quickshell's parser)
#   brightness-device.sh set N     absolute brightness, N percent
#   brightness-device.sh step +N   relative change (+5 / -5), for keybinds
set -u

panel_conn="${BRIGHTNESS_PANEL:-}"

resolve_device() {
    # 1) A connected connector for the panel. In Optimus mode the panel is
    #    Intel eDP-1 (intel_backlight); after BIOS Dedicated GPU only it is
    #    NVIDIA eDP-2 (nvidia_0). Do not pin a connector name unless the
    #    caller explicitly set BRIGHTNESS_PANEL.
    local conn card d p conns
    if [ -n "$panel_conn" ]; then
        conns=( /sys/class/drm/*-"$panel_conn" )
    else
        conns=( /sys/class/drm/*-eDP-* )
    fi
    for conn in "${conns[@]}"; do
        [ -d "$conn" ] || continue
        [ "$(cat "$conn/status" 2>/dev/null)" = "connected" ] || continue
        d=$(readlink -f "$conn" 2>/dev/null) || continue
        for b in /sys/class/backlight/*; do
            [ -d "$b" ] || continue
            p=$(readlink -f "$b/device" 2>/dev/null) || continue
            # The backlight belongs to this connector, or to the GPU under it.
            case "$d" in
                "$p"|"$p"/*) basename "$b"; return 0 ;;
            esac
        done
    done
    # 2) Fallback: any firmware/raw device (those drive real panels; the
    #    nvidia_0-style nodes this machine also shows are the trap).
    for b in /sys/class/backlight/*; do
        case "$(cat "$b/type" 2>/dev/null)" in
            firmware|raw) basename "$b"; return 0 ;;
        esac
    done
    # 3) Last resort: whatever exists.
    ls /sys/class/backlight/ 2>/dev/null | head -1
}

dev=$(resolve_device)
[ -n "$dev" ] || { echo "no backlight device" >&2; exit 1; }

# Every percent 0..100 maps onto the whole raw range (0..raw_max) with
# rounding, so no percentage is skipped: on a 400-step panel 1% = 4 raw.
raw_max=$(cat "/sys/class/backlight/$dev/max_brightness" 2>/dev/null || echo 0)
case "$raw_max" in ''|*[!0-9]*) raw_max=0 ;; esac

mode="${1:-read}"
# ── Who asked ───────────────────────────────────────────────────────────
# Every write to this panel goes through here, so this is the one place that
# can name the caller. Written only for set/step (a read changes nothing) and
# kept small: /tmp/ii-brightness-calls.log is a trace, not a history.
log_call() {
    {
        printf '%s pid=%s ppid=%s parent=%s\n' "$(date +%H:%M:%S)" "$$" "$PPID" \
            "$(tr '\0' ' ' < "/proc/$PPID/cmdline" 2>/dev/null)"
    } >> /tmp/ii-brightness-calls.log 2>/dev/null || true
    # This write was asked for by the user (a key, the slider, the settings
    # page). /tmp/ii-brightness-asked is what tells the guard in
    # custom/scripts/brightness-guard that a change is legitimate: a change
    # with no stamp is undone by that program.
    : > /tmp/ii-brightness-asked 2>/dev/null || true
}
case "$mode" in
    device)
        echo "$dev"
        ;;
    read)
        cur=$(brightnessctl -d "$dev" g) || exit 1
        max=$(brightnessctl -d "$dev" m) || exit 1
        echo "a b c $cur $max"
        ;;
    set)
        log_call
        n="${2:-100}"
        case "$n" in ''|*[!0-9]*) echo "set: N must be 0-100" >&2; exit 2 ;; esac
        [ "$n" -gt 100 ] && n=100
        if [ "$raw_max" -gt 0 ]; then
            raw=$(( (raw_max * n + 50) / 100 ))
            [ "$raw" -lt 1 ] && [ "$n" -gt 0 ] && raw=1
            [ "$raw" -gt "$raw_max" ] && raw="$raw_max"
            exec brightnessctl -d "$dev" s "$raw" --quiet
        fi
        exec brightnessctl -d "$dev" s "${n}%" --quiet
        ;;
    step)
        log_call
        amt="${2:-+5}"
        case "$amt" in [+-][0-9]*) ;; *) echo "step: use +N or -N" >&2; exit 2 ;; esac
        if [ "$raw_max" -gt 0 ]; then
            cur=$(brightnessctl -d "$dev" g) || exit 1
            delta=$(( (raw_max * ${amt:1} + 50) / 100 ))
            if [ "${amt:0:1}" = "+" ]; then nxt=$(( cur + delta )); else nxt=$(( cur - delta )); fi
            [ "$nxt" -lt 1 ] && nxt=1
            [ "$nxt" -gt "$raw_max" ] && nxt="$raw_max"
            exec brightnessctl -d "$dev" s "$nxt" --quiet
        fi
        # brightnessctl's delta syntax is direction-encoded: up is "+N%",
        # down is "N%-" (a leading "-" would parse as command-line options).
        if [ "${amt:0:1}" = "+" ]; then
            exec brightnessctl -d "$dev" s "${amt}%" --quiet
        else
            exec brightnessctl -d "$dev" s "${amt:1}%-" --quiet
        fi
        ;;
    *)
        echo "usage: $0 read | set N | step +N" >&2
        exit 2
        ;;
esac
