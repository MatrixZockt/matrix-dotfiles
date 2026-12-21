#!/usr/bin/env bash
# The command `wl-paste --type text --watch` runs for every text copy.
#
# Two things it must do that the rewriter itself cannot:
#
#   1. DRAIN STDIN. `wl-paste --watch` writes the clipboard payload to this
#      process's stdin and then waits for it to exit. A command that never reads
#      leaves the pipe full at 64 KB, and a command that reads it while the
#      parent is still waiting deadlocks. `cat >/dev/null` finishes the transfer
#      and costs nothing.
#
#   2. BOUND THE REWRITER. The watcher serves every later copy, so one run that
#      hangs stops the plain-text rewrite for the rest of the session. That is
#      exactly what happened on 2026-12-13: a run sat for 40 minutes, rich
#      `text/html` copies stopped being stripped, and Ctrl+V in Brave froze
#      because Chromium hangs on a rich paste. Ten seconds is far longer than a
#      rewrite needs and far shorter than a session.
#
# See clipboard-plain.sh for what the rewrite is for.
timeout 2 cat >/dev/null
exec timeout 10 "$HOME/.config/hypr/custom/scripts/clipboard-plain.sh"
