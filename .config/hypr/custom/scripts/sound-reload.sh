#!/usr/bin/env bash
# sound-reload.sh -- SHIFT + SUPER + S. Restart the sound, so a stack that is
# stuck or silent comes back without a logout or a reboot.
#
# Two different faults both read as "there is no sound", and this fixes both:
#
#  1. THE SERVICES ARE STUCK. pipewire, pipewire-pulse and wireplumber are user
#     units with Restart=always (see ~/.config/systemd/user/*.service.d), but a
#     daemon blocked inside the kernel is not dead -- systemd sees it running
#     and never restarts it. That is the 2026-12-10 failure recorded in
#     after-resume.sh: pipewire blocked in snd_hdac_bus_get_response, SIGKILL
#     left it in D state, and no sound until a reboot. A restart is the only
#     thing that helps, and it belongs on a key.
#
#  2. THE AMPLIFIER IS OFF. The internal speakers on this laptop are turned on
#     by writing vendor registers at runtime (razer-speakers.service). A
#     suspend throws them away and every mixer still reads "fine" -- the
#     2026-11-13 report "my PC speakers are broken", where restarting that unit
#     brought the sound straight back. This is the same step after-resume.sh
#     runs on every wake.
#
# The volume and the mute are read FIRST and written back last: re-programming
# the codec resets the hardware Speaker control, so the sink volume would
# otherwise fall to the script's own default (measured: 66% -> 37%, -26 dB).
#
# Every step is bounded with `timeout`, because the stack this is meant to
# rescue is exactly the one that can hang. Each unit is checked before it is
# touched: this repo is shared, and a machine with neither unit must not turn
# a keypress into an error.
set -u

# ── Say it on screen ──────────────────────────────────────────────────────
#
# The same top-right signal card the "Cursor reclaimed" message uses (see
# fix-mouse.sh), so this key reads as the same kind of feedback: a bare glyph
# and two words, sized to the sentence. A desktop notification was the wrong
# surface for it -- it lands in the notification history and asks to be read,
# while this is a confirmation you glance at.
#
# Said TWICE on purpose, like fix-mouse: "Reloading sound" the moment the key
# is pressed, because the answer to "did that do anything?" has to arrive while
# the person is still looking at the screen and the steps below take a moment;
# then the outcome when the stack is back. The card REPLACES itself, so this is
# one card that changes, never two queued up.
#
# FIRE AND FORGET, and bounded: the shell may be the very thing that is stuck,
# and a key that hangs waiting for it is worse than one that stays quiet. If
# the shell is mute the card simply never appears.
notice() {
    timeout 2 qs -c "${qsConfig:-ii}" ipc call signalToast sayIcon "$1" "${2:-volume_up}" >/dev/null 2>&1 &
}

notice "Reloading sound"

# 1. Remember what to put back.
sink="$(timeout 3 pactl get-default-sink 2>/dev/null || true)"
vol=""
mute=""
if [ -n "$sink" ]; then
    vol="$(timeout 3 pactl get-sink-volume "$sink" 2>/dev/null | grep -oE '[0-9]+%' | head -1)"
    mute="$(timeout 3 pactl get-sink-mute "$sink" 2>/dev/null | grep -oE '(yes|no)' | head -1)"
fi

# 2. The speaker amplifier, where the machine has the unit.
if timeout 3 systemctl cat razer-speakers.service >/dev/null 2>&1; then
    timeout 40 systemctl restart razer-speakers.service >/dev/null 2>&1 || true
fi

# 3. The stack itself: the server first, then the two things that connect to
#    it, so its socket exists while they come up.
if timeout 3 systemctl --user cat pipewire.service >/dev/null 2>&1; then
    timeout 40 systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service >/dev/null 2>&1 || true
else
    # No user units: the daemons run on their own, so restart them by hand.
    timeout 10 pkill -x pipewire >/dev/null 2>&1 || true
    timeout 10 pkill -x pipewire-pulse >/dev/null 2>&1 || true
    timeout 10 pkill -x wireplumber >/dev/null 2>&1 || true
    sleep 1
    command -v pipewire >/dev/null 2>&1 &&
        setsid -f pipewire >/dev/null 2>&1 </dev/null || true
    command -v pipewire-pulse >/dev/null 2>&1 &&
        setsid -f pipewire-pulse >/dev/null 2>&1 </dev/null || true
    command -v wireplumber >/dev/null 2>&1 &&
        setsid -f wireplumber >/dev/null 2>&1 </dev/null || true
fi

# 4. Wait for a default sink to exist again. A volume write against nothing is
#    accepted and dropped, which is how a reload comes back at the default
#    level instead of the user's.
for _ in $(seq 1 40); do
    [ -n "$(timeout 2 pactl get-default-sink 2>/dev/null || true)" ] && break
    sleep 0.1
done

# 5. Put the volume and the mute back.
if [ -n "${vol:-}" ]; then
    timeout 3 pactl set-sink-volume "$sink" "$vol" >/dev/null 2>&1 || true
fi
case "${mute:-}" in
    yes) timeout 3 pactl set-sink-mute "$sink" 1 >/dev/null 2>&1 || true ;;
    no)  timeout 3 pactl set-sink-mute "$sink" 0 >/dev/null 2>&1 || true ;;
esac

# 6. The outcome. "Sound reloaded" with a tick when a sink is there, and an
#    honest "No sound device" when it is not -- a card that claimed success over
#    a silent machine would be worse than no card at all.
if [ -n "$(timeout 2 pactl get-default-sink 2>/dev/null || true)" ]; then
    notice "Sound reloaded" "check_circle"
else
    notice "No sound device" "volume_off"
fi
