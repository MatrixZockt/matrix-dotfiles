#!/usr/bin/env bash
# audio-health.sh -- does the audio stack ANSWER?
#
# Exit 0 when the stack is healthy, 1 when it is wedged. Prints one line saying
# what it found, on either path, so the caller can log the reason.
#
# WHY THIS IS ITS OWN SCRIPT. It is a probe, and a probe that cannot be run on
# its own cannot be shown to work. On 2026-11-30 PipeWire deadlocked again: all
# three units reported `active`, `pactl info`, `pactl list` and `wpctl status`
# blocked forever, so Discord enumerated NO input devices and showed the mic as
# missing. The watchdog had an audio guard for this and it never fired, because
# its probe was `wpctl status` and nothing had ever verified that probe against
# a wedged stack. Here the probe is a separate executable, so a wedged stack
# can be SIMULATED (put a `pactl` that sleeps on PATH) and the answer checked.
#
# WHAT IS PROBED, AND WHY BOTH HALVES:
#
#   wpctl status  -- talks to pipewire core. This is what the shell's own
#                    volume/device handling uses (services/Audio.qml).
#   pactl info    -- talks to pipewire-pulse. This is what every ordinary app
#                    uses, and it is the socket Electron/Discord enumerate
#                    through. The two halves can wedge INDEPENDENTLY: a frozen
#                    pulse server leaves working volume keys and a Discord
#                    with no devices at all.
#   default source -- a stack that answers but has no input node is just as
#                    unusable for a mic, and it is one cheap call to tell.
#
# Two misses in a row are still required by the caller before anything is
# restarted, because a first-call-after-login or a machine under load is slow
# rather than broken. This script only reports; it never restarts anything.

set -uo pipefail

PROBE_TIMEOUT="${AUDIO_HEALTH_TIMEOUT:-4}"

fail() { printf 'wedged: %s\n' "$*"; exit 1; }
ok()   { printf 'ok: %s\n' "$*"; exit 0; }

# A dead process is a different fault from a deadlock (systemd will notice and
# restart it), but to whatever is asking, silence is silence.
pgrep -x pipewire >/dev/null 2>&1 || fail "pipewire is not running"
pgrep -x pipewire-pulse >/dev/null 2>&1 || fail "pipewire-pulse is not running"

# `timeout -s KILL`: a wedged daemon ignores SIGTERM, and a probe that waits for
# a polite shutdown never returns -- that is precisely how the deadlock was
# confirmed the first time.
timeout -s KILL "$PROBE_TIMEOUT" wpctl status >/dev/null 2>&1 \
    || fail "wpctl status did not answer within ${PROBE_TIMEOUT}s"

timeout -s KILL "$PROBE_TIMEOUT" pactl info >/dev/null 2>&1 \
    || fail "pactl info did not answer within ${PROBE_TIMEOUT}s"

src="$(timeout -s KILL "$PROBE_TIMEOUT" pactl get-default-source 2>/dev/null)" \
    || fail "pactl get-default-source did not answer"
[ -n "$src" ] || fail "no default source is set"

ok "wpctl + pactl answered, default source ${src}"
