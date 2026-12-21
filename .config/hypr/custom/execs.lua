-- Your own autostart programs.
--
-- Inside the "hyprland.start" hook = starts once, when you log in:
-- hl.on("hyprland.start", function()
--     hl.exec_cmd("nextcloud")
-- end)
--
-- Outside the hook = runs immediately, on every config reload:
-- hl.exec_cmd("some-daemon")

-- ── Why the shell launch is NOT in a `hl.on("hyprland.start")` hook ──────
--
-- Hyprland's Lua port keeps ONE handler per event: the first registration
-- wins and later ones are dropped. hyprland/execs.lua registers
-- "hyprland.start" first, so the hook that used to live here NEVER ran -- the
-- proof is in the process list after a login: that file's two
-- `wl-paste --type ... --watch` watchers are running, while the
-- `wl-paste --watch cliphist store` line that sat beside the shell launch in
-- this very hook was nowhere to be found. Two consequences: the old external
-- file manager chain and (later) the shell launcher were both dead code, and
-- the desktop came up as a bare compositor with no bar, no sidebars and no
-- popup apps -- which reads as "my Hyprland configs stopped loading".
--
-- File scope is the fix. Statements outside a hook run every time the config
-- is parsed, including the very first parse at login, and `hl.exec_cmd`
-- spawns the child from Hyprland itself, so it survives whatever ran the
-- config. Everything started here must therefore be idempotent: shell.sh
-- exits immediately when a `qs -c ii` is already alive, so a config reload
-- can never stack a second bar, and if the shell ever crashes a reload (or
-- the next login) brings it straight back.
-- The desktop's light/dark decision, applied BEFORE anything can be launched.
--
-- This is FIRST on purpose, and it is the fix for "an app I open during login
-- comes up light and stays light". Every toolkit here decides light vs dark
-- exactly once, at startup, from gsettings or from a file: org.gnome.desktop.interface
-- color-scheme for GTK4/libadwaita, gtk-application-prefer-dark-theme in
-- settings.ini for GTK3, QT_QPA_PLATFORMTHEME for Qt. Nothing re-reads any of
-- it later, so an app launched in the ~14s between Hyprland starting and the
-- shell loading (shell.sh below) used to parse whatever was on disk at that
-- moment -- and if that was the light state from the previous session, no
-- amount of the shell applying the dark palette afterwards could correct it
-- from inside the running app.
--
-- So the state is pushed to disk at session start, not at shell start. The
-- script takes no mode argument: it reads ~/.local/state/quickshell/theme-mode,
-- the same file custom/theme.lua reads for the compositor's own chrome, so the
-- window borders and the applications begin in agreement. With no argument it
-- also no-ops when the desktop is already in that mode, so this is safe to run
-- on every config reload as well as at login.
--
-- It must stay above shell.sh: the shell's own call is then a no-op rather
-- than a late correction, which is the whole point.
hl.exec_cmd("$HOME/.config/quickshell/ii/scripts/colors/sync-desktop-theme.sh")

hl.exec_cmd("$HOME/.config/quickshell/ii/scripts/launch/shell.sh")

-- Keep the keyboard layout file in sync with what the settings app stores.
-- The generated file (custom/keyboard.lua) is what Hyprland actually reads; this
-- just guarantees it matches the shell config after a config reset or a manual
-- edit of config.json. Runs on every start and reload, and writes the file only
-- if the content actually changed.
hl.exec_cmd("$HOME/.config/quickshell/ii/scripts/keyboard/apply.sh --no-reload")

-- Workspace sanity sweep: if a previous lock/shell restart left a window on
-- the lock screen's sentinel workspace (2147483647 - N) it is invisible from
-- every desktop the bar can show -- the "my window jumped to a desktop that
-- does not exist" report. Idempotent: it does nothing when nothing is
-- stranded. See custom/scripts/workspace-sanity.sh.
-- X11 app DPI.
--
-- custom/general.lua turns on xwayland:force_zero_scaling, so X11 apps draw
-- 1:1 into the panel instead of being upscaled (that upscale is what made
-- them pixelated). 1:1 on a ~198 DPI panel would leave them at two-thirds
-- size unless their toolkit is told the DPI, and Xft.dpi is that instruction
-- -- an X11-only one, so it cannot double-scale a Wayland app. The script
-- reads the scale from ~/.cache/display/scale and writes Xft.dpi with xprop
-- (xrdb, which would normally do this, is not installed and is not needed).
--
-- It waits for XWayland itself (up to ~20s) because this file is parsed
-- before the X server is necessarily up, and it is idempotent: on a config
-- reload it re-sets the same value. apply-display.sh calls it too, so a scale
-- change in Settings > Display updates X11 apps without a re-login.
hl.exec_cmd("$HOME/.config/hypr/custom/scripts/x11-dpi.sh")

hl.exec_cmd("$HOME/.config/hypr/custom/scripts/workspace-sanity.sh")

-- Freebuff Desktop is deliberately NOT started at login. (Removed 2026-10-04
-- at the user's request.)
--
-- It used to be autostarted from here through
-- custom/scripts/freebuff-autostart.sh. That entry had already cost a login's
-- worth of GPU-process SIGABRTs -- the wrapper exists precisely because the
-- app's GPU process aborts on this box (see the header of
-- ~/.local/bin/freebuff-desktop) -- and on 2026-10-04 it never even got that
-- far: it sat out its 30 s wait for a WAYLAND_DISPLAY that Hyprland never
-- handed its autostart children, logged
--
--     FAIL: no WAYLAND_DISPLAY after 30s, giving up
--
-- and exited. A crash-prone app booting itself is not worth having.
--
-- The script itself is kept, and is still the supported way to start it by
-- hand, where the session is warm and it behaves:
--
--     freebuff-autostart.sh            launch if not already running
--     freebuff-autostart.sh --now      skip the waiting, launch immediately
--     freebuff-autostart.sh --status   report, change nothing
--
-- ~/.local/bin/freebuff-desktop remains the plain one-window launcher used by
-- the app menu and the terminal.

-- Black border while the pointer is on a window's resize edge.  DISABLED
-- 2026-10-16, with the grab it advertised.
--
-- Paired with `resize_on_border` / `extend_border_grab_area` in
-- custom/general.lua: Hyprland made the edge draggable and this made it
-- visible, so the black frame only ever appeared on an edge that would really
-- accept a drag. Both are gone now -- a border that turned black was the half
-- of the report a person actually SEES ("double clicking the border grabs it"),
-- and a cue for a drag that no longer exists would be worse than no cue: it
-- would keep promising a grab that does not happen.
--
-- The scripts stay, unused, because they are the working half if the grab is
-- ever wanted back: window-border-hint.sh (single-instance wrapper) and
-- window-border-hint.py. Re-enabling means this line AND putting
-- resize_on_border back in custom/general.lua -- and re-reading the note there
-- first, because the band is what made it feel broken, not the feature.
-- hl.exec_cmd("$HOME/.config/hypr/custom/scripts/window-border-hint.sh &")

-- GONE 2026-10-22: the adaptive rim daemon (cursor-adapt.py/.sh) and the
-- borderless Bibata themes it drove.
--
-- It sampled the background under the pointer with `grim` and swapped between
-- a solid pointer and a rimmed one. Both the themes and the daemon are removed
-- on request: the pointer is now the STOCK Bibata-Modern-Ice artwork -- white
-- body, black rim -- everywhere, with nothing able to swap it mid-session.
--
-- It never worked here anyway: it drove the pointer with `hyprctl setcursor`,
-- which is a NO-OP on this build (`grim -c` vs `grim` diffs of the same region
-- gave byte-identical silhouettes for three different theme names). XCURSOR_THEME
-- in hyprland/env.lua is what actually resolves the cursor, and it is read at
-- process start, so the theme is fixed for the session by design.
--
-- ── Re-asserted on every config load (2026-10-28): "mouse still not fixed" ──
--
-- That no-op claim was measured with grim silhouettes and does not hold for
-- what the pointer RENDERS: an XFixes capture over every X11 client on this
-- session (tradingview, WhatsApp, discord, Claude, Freebuff) found the
-- compositor serving a NON-Bibata arrow -- 24x24, hotspot (3,1), fnv1a
-- 7dade83d1d33d863 -- while the theme every config names is Bibata-Modern-Ice
-- at hotspot (5,1). One `hyprctl setcursor Bibata-Modern-Ice 24` and the same
-- capture reads 5,1 / fnv1a 0303dcbb4c889593 for ALL five apps, identical to
-- each other, and it still reads that way after `hyprctl reload`.
--
-- So setcursor is the compositor's half of the same decision env.lua makes for
-- clients, and it is cheap: one spawn per config LOAD (login and reload), not
-- per keypress or per event. Env alone cannot fix a pointer the compositor
-- already resolved wrong, and setcursor alone cannot fix a client that never
-- got XCURSOR_THEME -- which is why both live here.
hl.exec_cmd("hyprctl setcursor Bibata-Modern-Ice 24")
--

-- Polkit authentication agent.
--
-- Nothing on this desktop registered one, so polkitd had nowhere to send an
-- authorization request. pkexec fell back to a textual agent and died on the
-- missing controlling terminal instead of prompting, and udisks2/gvfs had no
-- way to mount the Windows SSD from a file manager at all.
--
-- The wrapper keeps it single-instance across config reloads, and no-ops
-- silently until hyprpolkit-agent is actually installed.
hl.exec_cmd("$HOME/.config/hypr/custom/scripts/polkit-agent.sh &")

-- Panel care: cap the OLED's peak drive, every session.
--
-- The display is an OLED, so a sustained large bright field is cumulative wear
-- rather than free light -- a document page or a light-mode app left open is
-- real. custom/scripts/panel-care.py installs a screen shader that compresses
-- highlights into 0.90 and leaves everything below 0.72 exactly as it was, so
-- the dark desktop is untouched and only the brightest thing on screen is
-- given up. SUPER+SHIFT+O turns it off; SUPER+SHIFT+ALT+O runs the uniform wash
-- that evens out a ghost once it has appeared.
--
-- File scope, not a `hyprland.start` hook -- see the note at the top of this
-- file, which is why the shell launch lives here too. `on` is idempotent: it
-- records the shader it replaced once, so running it on every reload can never
-- lose the original. It also heals a wash whose process was killed mid-run,
-- which is the case worth having a login-time call for at all: the alternative
-- is a grey screen nobody can explain.
-- Optimized for iGPU: only heal an interrupted wash at login/reload instead
-- of keeping the full-screen ceiling shader active on every frame. The ceiling
-- can still be switched on with the existing panel-care shortcut/toggle.
hl.exec_cmd("$HOME/.config/hypr/custom/scripts/panel-care.py heal")

-- ── Dictation: hold SUPER alone to talk ───────────────────────────────────
-- The detector is NOT a Hyprland bind on purpose (see custom/keybinds.lua):
-- binds on SUPER fire for chords too, and this build's Lua bind drops
-- `long_press`. dictate-daemon.py reads the keyboards directly, so SUPER+Q and
-- every other SUPER gesture stay exactly as they were, and it only arms when
-- SUPER is held ALONE.
--
-- OWNERSHIP MOVED TO SYSTEMD (2026-11-09). This file used to spawn both
-- processes itself, which covered login and config reloads -- and nothing else.
-- When systemd-oomd killed the process group during a running session, there
-- was no login and no reload to re-run these lines, and dictation stayed dead
-- without a word of error. dictate-server.service and dictate-daemon.service
-- (systemd --user, Restart=always) are now the owners: they start at login, at
-- default.target, and come back within a second of being OOM-killed or
-- crashing. The `start` below is only an idempotent nudge for the case of a
-- reload right after the units were (re)installed -- `systemctl --user start`
-- on a running unit is a no-op, so a reload can never stack a second recorder.
-- The daemon keeps its pidfile guard, and the server checks the port, so even a
-- nudge that raced a start is harmless. Logs: journalctl --user -u dictate-daemon
-- -u dictate-server (the daemon also keeps daemon.log under
-- $XDG_RUNTIME_DIR/ii-dictate/).
-- The units are optional (extras/optional/systemd/user). Without them this is a
-- no-op instead of two failed starts in the journal on every login.
--
-- ── BACK ON (2026-11-28, on request) ─────────────────────────────────────
-- Dictation was unkeybound for a day on 2026-11-27 (daemon stopped, nudge
-- commented out). It is switched back on here: the nudge below is live again
-- and dictate-daemon.service is enabled, so hold-SUPER-alone records, stops on
-- release, transcribes and types -- and the service comes back after a crash,
-- an OOM kill or the next login without waiting for a reload.
--
-- To switch it off again: comment the two lines below, then
--   systemctl --user disable --now dictate-daemon.service
-- (disable, not just stop: enabled + stopped would come back at the next login).
-- dictate-server.service can stay running either way -- it is only the whisper
-- endpoint on 127.0.0.1:8917 and cannot be triggered on its own.
hl.exec_cmd("[ -f \"$HOME/.config/systemd/user/dictate-server.service\" ] "
    .. "&& systemctl --user start dictate-server.service dictate-daemon.service")

-- ── Files: keep one copy WARM so SUPER + E is instant ────────────────────
-- The file manager is a real QML app and paid ~1.8 s of QML parsing on every
-- press (measured: 1929 ms / 1791 ms to a window). `filemanager.sh spare`
-- starts a fully constructed copy whose window was never mapped; SUPER + E
-- claims it over IPC, so a press is a map instead of a load, and the launcher
-- preloads the next one as it answers. See that script's header.
--
-- `sleep 6`: the spare needs a Wayland socket, and this file is parsed while
-- Hyprland is still coming up -- the same race shell.sh waits out. Late is
-- fine and early is not: if it does start too soon and dies, the next SUPER + E
-- cold-starts once and preloads a fresh copy on its way out.
-- Idempotent (`spare` exits when one already exists), so a config reload does
-- not stack a second 130 MB process.
hl.exec_cmd([[bash -c 'sleep 6; exec "$HOME/.config/quickshell/ii/scripts/launch/filemanager.sh" spare' &]])

-- ── Single-finger double-tap-and-drag (2026-12-21) ──────────────────────
-- general.lua turns tap_and_drag OFF to stop libinput 1.32's right-click
-- bug (right click followed by an automatic left click). That also turns
-- off single-finger double-tap-and-hold drag, which browsers use to move a
-- tab. This daemon watches the touchpad passively and adds only the
-- single-finger drag back on a virtual mouse; see its header for the exact
-- tap/movement gates. It takes an exclusive lock file and exits when one
-- copy is already running, so the per-reload parse cannot stack copies.
hl.exec_cmd("$HOME/.config/hypr/custom/scripts/touchpad-tapdrag.py")

-- ── Agent turn notifications ────────────────────────────────────────────
-- The Freebuff CLI has no notification setting and never calls notify-send,
-- so a finished turn is silent; kitty and quickshell are both fine. This
-- follows each chat log for the "Main prompt finished" line and notifies. It
-- holds an exclusive lock and exits if a copy runs, so the per-reload parse
-- below cannot stack watchers.
hl.exec_cmd("$HOME/.local/bin/freebuff-notify")
