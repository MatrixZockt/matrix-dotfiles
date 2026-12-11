#!/usr/bin/env bash
# Attributes the cost of a Freebuff session switch.
#
# Samples every 250 ms and prints one line per second with the per-second deltas of:
#   rend  – the chat renderer process CPU (main JS thread is the bulk of it)
#   orch  – the orchestrator (bun) process CPU
#   rd/wr – bytes the orchestrator read and wrote (SQLite + pipes + network)
#   frame – the renderer's rchar (what the UI itself pulls in)
#
# Reading it while you click a session:
#   orch high + rend low            -> local data work (DB read / JSON parse)
#   rend high + orch low            -> the UI rendering the thread
#   both near zero while it hangs   -> waiting on a network round-trip
#
# Usage: freebuff-switch-attrib.sh [seconds]   (default 90)

set -uo pipefail
export LC_ALL=C

DUR=${1:-90}
TICK=$(getconf CLK_TCK)
REND=$(pgrep -f -- '--type=renderer' -n 2>/dev/null || true)
# The chat renderer is the one with by far the largest RSS; pick that.
REND=$(for p in $(pgrep -f -- '--type=renderer' 2>/dev/null); do
  [ -r "/proc/$p/status" ] && printf '%s %s\n' "$(awk '/^VmRSS/{print $2}' "/proc/$p/status")" "$p"
done | sort -rn | head -1 | awk '{print $2}')
ORCH=$(pgrep -f -- 'resources/orchestrator/orchestrator.js' | head -1)
[ -z "$REND" ] && { echo "no Freebuff renderer found" >&2; exit 1; }
[ -z "$ORCH" ] && { echo "no Freebuff orchestrator found" >&2; exit 1; }

echo "# renderer=$REND orchestrator=$ORCH sampling ${DUR}s @ 1s"
printf '%-9s %8s %8s %11s %11s %11s\n' time rend% orch% orch_read orch_write ui_read

cpu() { awk '{print $14 + $15}' "/proc/$1/stat" 2>/dev/null; }
io()  { awk -v k="$2" '$1 == k":" {print $2}' "/proc/$1/io" 2>/dev/null; }

r0=$(cpu "$REND"); o0=$(cpu "$ORCH")
or0=$(io "$ORCH" rchar); ow0=$(io "$ORCH" wchar); ur0=$(io "$REND" rchar)

end=$((SECONDS + DUR))
while [ "$SECONDS" -lt "$end" ]; do
  sleep 1
  r1=$(cpu "$REND"); o1=$(cpu "$ORCH")
  or1=$(io "$ORCH" rchar); ow1=$(io "$ORCH" wchar); ur1=$(io "$REND" rchar)
  printf '%-9s %7s%% %7s%% %10sM %10sM %10sM\n' \
    "$(date +%H:%M:%S)" \
    "$(awk -v d=$((r1 - r0)) -v t=$TICK 'BEGIN{printf "%.1f", d*100/t}')" \
    "$(awk -v d=$((o1 - o0)) -v t=$TICK 'BEGIN{printf "%.1f", d*100/t}')" \
    "$(( (or1 - or0) / 1048576 ))" "$(( (ow1 - ow0) / 1048576 ))" "$(( (ur1 - ur0) / 1048576 ))"
  r0=$r1; o0=$o1; or0=$or1; ow0=$ow1; ur0=$ur1
done
