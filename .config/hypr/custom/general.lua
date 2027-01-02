-- Your own general settings.
-- This file is loaded AFTER the base config, so what you set here wins.
-- This is the update-safe place for personal preferences.

-- Display scaling
-- This panel is ~198 DPI (2560x1600), so at the base config's scale 1 every
-- element is drawn very small. 1.5 is the default: comfortably larger, and
-- the middle of the two scales this machine was usually lived at.
--
-- 1.5 divides NEITHER panel dimension into whole logical pixels
-- (2560/1.5 = 1706.67), and that is fine -- see the note on the reader below.
--
-- The scale is VALUE-DRIVEN, read from ~/.cache/display/scale (one number, a
-- clean divisor of the panel). That file is what a vendor control app
-- and the shell's own Settings > Display page write, so a change there
-- survives every reboot and every reload WITHOUT this file being rewritten --
-- the same generation pattern as custom/keyboard.lua and
-- custom/performance.lua, but simpler: the file holds only the value, and it
-- is read here, where the monitor rules need it.
--
-- The scale-check switches that used to live here now live in custom/env.lua,
-- which is loaded before the monitor rules so they take effect on the scale.
-- The panel's connector NAME is not stable across boots: this machine's
-- cardN numbering follows GPU probe order, and the panel's connector name
-- follows its card (card1-eDP-1 vs card2-eDP-2 -- both observed on this
-- machine, one boot apart). The panel is whichever eDP-* exists, so match
-- both spellings. Without this, a boot where the iGPU probes second renames
-- the panel to eDP-2 and it silently falls through to the scale-1 catch-all
-- below -- every app and the whole desktop rendering at 62% size.
local scaleValue = 1.5
-- The scales that may be applied: exactly the ones Settings > Display offers,
-- and nothing else. An explicit list rather than a rule, because the rule this
-- replaced was simply false.
--
-- It used to accept a value only if it divided 2560 AND 1600 into whole
-- logical pixels, on the stated grounds that "Hyprland rejects fractional
-- scales that do not divide into whole logical pixels". It does not. Hyprland's
-- `scale` is a plain float multiplier -- 1.5 is an ordinary value, and the
-- config itself proves the point: custom/env.lua sets
-- `debug.disable_scale_checks = true`, which switches OFF the very check the
-- comment claims Hyprland enforces. The rule therefore did nothing except
-- make 150% impossible to select, while looking like a guard.
--
-- The allowlist keeps the part that was real: a garbage or typo'd value must
-- never reach the monitor rule, because a rule Hyprland will not accept leaves
-- the panel on the base config's scale 1 -- the "everything tiny" failure.
local ALLOWED_SCALES = { [1.0] = true, [1.25] = true, [1.5] = true, [1.6] = true, [2.0] = true }
do
    local f = io.open((os.getenv("HOME") or "") .. "/.cache/display/scale", "r")
    if f then
        local v = tonumber(f:read("*l"))
        f:close()
        if v and v >= 1 and v <= 3 and ALLOWED_SCALES[v] then
            scaleValue = v
        end
    end
end
local function monitorRule(output, mode)
    -- NOTE: `disabled` is deliberately NOT set here. A previous revision of
    -- this file carried `disabled = true`, which matches BOTH eDP spellings
    -- and therefore switched the machine's only physical output off at every
    -- boot. Hyprland kept running fine (it happily serves a session with zero
    -- outputs), so the symptom was a completely black screen on login with no
    -- error anywhere: the compositor was healthy, it just had nothing to draw
    -- on. If the panel ever needs to be turned off again, do it at runtime
    -- with `hyprctl keyword monitor eDP-1,disable` instead -- never as a
    -- standing rule in the config, or the next login is black again.
    --
    -- On the MODE: `preferred` is deliberate, and the panel's refresh rate is
    -- NOT this file's business. This EDID exposes exactly one DRM mode
    -- (2560x1600@240), so no rule here can name a lower rate -- and the panel
    -- is meant to drop to 60Hz on the power-saver profile, which only
    -- `hyprctl eval hl.monitor(...)` can express. That is `power-autoswitch`'s
    -- job (see its header: power-saver 60Hz, balanced/performance preferred),
    -- and it re-asserts the refresh whenever it has drifted from what the
    -- profile asks for. Naming a rate here would only fight it.
    --
    -- ── 10-bit scanout (added 2026-10-15) ────────────────────────────────
    -- The panel is a 10 bpc part -- EDID base block says 10 bpc, the
    -- DisplayID block says native 12 bpc / RGB 10 bpc encoding -- and this
    -- desktop was feeding it an 8-bit XRGB8888 buffer, with Hyprland warning
    -- at every start: "Wide color gamut is enabled but the display is not in
    -- 10bit mode". Every dark grey it drew therefore arrived with 256 codes
    -- per channel on a panel that can resolve 1024. `bitdepth = 10` is the
    -- switch: the scanout format becomes XRGB2101010 and i915's `max bpc`
    -- connector property goes 8 -> 10.
    --
    -- WHAT IT DOES NOT DO: remove the grain this OLED shows in flat dark
    -- greys. Measured with grim reading back the compositor's OWN scanout
    -- buffer: a flat #1f1f1f comes back as ONE exact colour (31,31,31) over
    -- 968540 pixels -- no dither pattern, no second value -- so that speckle
    -- is added after the digital signal, by the panel. 10 bpc buys smoother
    -- dark GRADIENTS (banding steps); the grain is physical and stays.
    --
    -- Verified to hold at BOTH rates this machine runs, which was not a given:
    -- 10 bpc at 2560x1600@240 needs ~29.5 Gbit/s of active video against the
    -- ~25.9 Gbit/s a 4-lane DP 1.4 link carries, so 240 Hz can only keep 10
    -- bits per channel through DSC (60 Hz rides uncompressed, ~6.8 Gbit/s).
    -- Measured after asking for it: currentFormat XRGB2101010 and `max bpc`
    -- 10 at 60 Hz AND at 240 Hz.
    --
    -- WHY IT HAS TO BE HERE and not only at runtime: measured 2026-10-15, any
    -- `hyprctl reload` -- which apply-display.sh runs for every scale or
    -- quality change -- re-applies THIS rule, and with the key absent the
    -- output drops straight back to XRGB8888 / 8 bpc. A refresh change
    -- (`hl.monitor()` over `hyprctl eval`) is not destructive the same way:
    -- it leaves the monitor on whatever depth it already had. So this line is
    -- what makes 10-bit survive reload, re-login and boot, and
    -- `power-autoswitch` restates the same value in its own eval so the two
    -- writers of this rule cannot disagree. Change one, change the other.
    hl.monitor({
        output = output,
-- Position is PINNED, not "auto": since 2026-12-14 the layout also holds
    -- two thin headless strips at the sides (custom/pointer-edges.lua, the
    -- extra pointer travel at the left and right edges). With "auto" the panel
    -- is placed in the first free spot, which is to the RIGHT of the strips:
    -- the layout became strip / strip / panel and every reload walked the panel
    -- further right. 0x0 is also what power-autoswitch already writes.
        mode = mode or "preferred",
        position = "0x0",
        scale = scaleValue,
        -- 10 bpc, the panel's native depth. See the block above for what it
        -- buys (dark gradients) and what it does not (the panel's own grain).
        bitdepth = 10,
    })
end
monitorRule("eDP-1")
monitorRule("eDP-2")

-- ── X11 apps render NATIVE, not upscaled (2026-10-10) ─────────────────────
--
-- Why every X11 app looked pixelated on this panel.
--
-- The monitor scale above is 1.5. XWayland cannot hand an X11 client a 1.5x
-- canvas -- an X11 screen is a whole number of pixels -- so Hyprland picks one
-- of two bad answers, and this machine was getting the worse one:
--
--   force_zero_scaling = false  (what the base config sets, and what was in
--                                force here until now)
--     -> XWayland's root window is the LOGICAL size, 1707x1067, and the
--        compositor blows every X11 window up by 1.5 to fill 2560x1600.
--        Add xwayland:use_nearest_neighbor (true by default in Hyprland 0.56)
--        and that upscale drops pixels instead of filtering them, which is
--        exactly the "terrible pixel quality" report: uneven glyph stems,
--        1px separators that come out 1px in some places and 2px in others.
--        Measured before this change, off the composited framebuffer of a GTK
--        window drawing 1-logical-px on/1-off stripes: the pattern arrived as
--        1 on / 2 off (period 3, hard edges, no intermediate values) -- the
--        screen was not showing the pixels the app drew.
--
--   force_zero_scaling = true   (this file)
--     -> XWayland's root window is the PANEL, 2560x1600, and X11 apps draw
--        straight into it. No scaling, no filtering, no dropped pixels: the
--        app's pixels reach the panel unchanged. Verified the same way after
--        the change (see the note in custom/scripts/x11-dpi.sh): the stripe
--        pattern came back 1 on / 1 off, period 2, i.e. 1:1.
--
-- The catch, and why the base config chose false: at 1:1 on a ~198 DPI panel
-- an X11 app's own UI is drawn at "1x" and looks half-size next to the 1.5x
-- Wayland desktop. So crisp-only would have traded blur for tiny -- which is
-- the report that got force_zero_scaling switched off in the first place.
-- The whole point of this block is that it no longer has to be either:
--
--   * custom/env.lua exports the X11-app scale (Steam's own desktop-UI knob,
--     Qt's rounding policy) for everything Hyprland launches.
--   * custom/scripts/x11-dpi.sh sets Xft.dpi on the X server at login, which
--     is where GTK, Qt, Firefox and JetBrains on X11 read their DPI from.
--
-- With those two in place an X11 app draws at native resolution AND at 1.5x
-- size: sharp and the right scale. Wayland apps are untouched by all of this
-- (they get their scale from the compositor and were already correct), and
-- Electron/Chromium apps -- which do speak wp_fractional_scale_v1, so this
-- desk was never blurring them -- are unaffected either way.
--
-- A scale change in Settings > Display re-applies Xft.dpi from the new value
-- (apply-display.sh calls x11-dpi.sh), but force_zero_scaling itself needs
-- XWayland to restart: it is read when the X server is created. A re-login
-- does it; `hyprctl eval 'hl.config({xwayland={enabled=false}})'` followed by
-- the same with `true` restarts it in place.
-- STAYS true (re-checked 2026-10-20, briefly flipped to false and put back).
--
-- This block was worth re-testing because Freebuff now runs through XWayland
-- to get the GPU (see ~/.local/bin/freebuff-desktop), and the question was
-- whether that path was soft. It is not:
--
--   true  -> X root = 2560x1600 (measured with `xrandr --current`), i.e. the
--            panel's real pixels. A 1.5x window is 1267 X pixels wide and
--            reaches the panel unchanged. Sharp.
--   false -> X root = 1707x1067 (measured the same way), every X window
--            upscaled 1.5x by the compositor. Blurry.
--
-- Chromium/Electron on X11 pick that scale up on their own (Xft.dpi, set by
-- custom/scripts/x11-dpi.sh) -- the GPU Freebuff window came up at the same
-- 845x1010 layout size as the Wayland one, at 1267x1514 real pixels. The
-- launcher names --force-device-scale-factor explicitly so this does not
-- depend on Xft.dpi being right.
--
-- Restart needed: it is read when the X server is created.
-- `hyprctl eval 'hl.config({xwayland={enabled=false}})'` then the same with
-- `true`, or just re-login.
hl.config({
    xwayland = {
        force_zero_scaling = true,
    },
})

-- Keep the panel out of HDR mode for fullscreen HDR video. Each switch is a full
-- screen reset, which showed as black blinking in fullscreen Brave (2027-01-02).
-- HDR video then plays in normal brightness, as it does in a window.
hl.config({
    render = {
        cm_auto_hdr = 0,
    },
})

-- Keyboard layouts are NOT set here any more. They live in the shell config
-- (keyboard.layouts) and are written to custom/keyboard.lua by
-- scripts/keyboard/apply.sh, so the settings app can manage them. That file is
-- loaded right after this one, so it wins over the base config's "us".
hl.config({

    -- Gap between two tiled windows, halved from the base config's 4.
    --
    -- Both neighbours already draw their own 1px border, so the visible line
    -- between two windows is the gap plus BOTH borders: at 4 that was a 6px
    -- seam, which reads as a thick divider rather than a shared edge. At 2 the
    -- seam is 4px -- borders and a hair of space, the way a tiled desktop
    -- normally looks. gaps_out (the distance to the screen edge) stays at the
    -- base config's 5, so the outer margin still frames the layout.
    general = {
        gaps_in = 2,

    -- ── The mouse cannot move a window, and it can no longer resize one. ──
    --
    -- Attached (tiled) windows are FIXED in place. The way you move a window is a
    -- three-finger swipe (the built-in "move" gesture registered in
    -- hyprland/general.lua), and the way you take one to another desktop is
    -- SUPER + four-finger swipe (custom/general.lua). Nothing else.
    --
    -- EDGE RESIZE IS OFF AGAIN (2026-10-16), by request: "double clicking on the
    -- border of a desktop app grabs it". It was switched on 2026-09-28 for the
    -- same person, so this is a reversal, not a correction -- and the reason it
    -- went back is worth recording, because the setting was never the problem:
    -- WHERE the grab zone sits is.
    --
    -- Measured, not guessed (`extend_border_grab_area = 10` was live, border 1px):
    -- driving a real press-and-drag through a synthetic mouse at four points
    -- against a tiled window's left edge,
    --   * 4px INSIDE the edge      -- nothing happens. The application keeps it.
    --   * exactly ON the 1px border -- nothing happens.
    --   * 2px OUTSIDE the edge      -- THE WINDOW IS GRABBED. The focused window's
    --                                 edge follows the drag (844px wide -> 587px)
    --                                 and the neighbour takes the space (845 ->
    --                                 1102). The layout re-splits as it moves.
    --   * middle of the window      -- nothing (control).
    -- So the whole 10px band lives OUTSIDE the window, straddling the 2px gap
    -- between two tiled windows -- which is exactly where a hand lands when it
    -- aims at the border, and why aiming carefully at the border still grabbed
    -- the window. Widening the window's own share of the band was not an option
    -- either: a press INSIDE the window is the application's, and taking it would
    -- break sliders, text selection and every control that sits near an edge.
    --
    -- What this costs: no UNMODIFIED press can grab a window any more -- which is
    -- the request. The paths that remain need a modifier held, and the one that
    -- is verified is the keyboard: after this change, SUPER+ALT+RIGHT resized a
    -- test window 844px -> 804px, the documented 40px a press. SUPER+arrows does
    -- the same thing (custom/keybinds.lua), and the SUPER + right-button bind
    -- there is left exactly as it was -- it was never what grabbed a window,
    -- since it requires SUPER.
    --
    -- One honest gap: a synthetic SUPER + right-button drag did not resize
    -- anything in testing, with the modifier sent from a keyboard device (that
    -- injection itself is proven -- the SUPER+ALT+RIGHT above used it). So the
    -- mouse-resize bind is NOT claimed to work from here; the keyboard path is
    -- the one that was measured. Nothing about it is relied on to stop the grab.
    --
    -- `smart_resizing` (dwindle block below) stays: the keyboard and
    -- SUPER-modified paths use it to anchor the drag to the edge nearest the
    -- cursor, and with no unmodified grab left it costs nothing.
    resize_on_border = false,
    extend_border_grab_area = 0,
    },

    -- Corner-follows-the-cursor resize (dwindle, a sibling of `general`).
    -- This table REPLACES the base dwindle block wholesale (config tables
    -- here do not merge -- the touchpad table above taught that the hard
    -- way), so every base dwindle key is restated. smart_resizing IS the
    -- requested rule: the corner/edge of the window nearest the CURSOR is
    -- the one the SUPER + two-finger press-drag resize moves.
    dwindle = {
        preserve_split = true,
        smart_split = false,
        smart_resizing = true,
    },

    -- `binds:drag_threshold` used to be set to 10 here, to support dragging a
    -- window with the plain left mouse button. That bind was removed (see
    -- custom/keybinds.lua): the threshold cannot distinguish a title-bar grab
    -- from a drag inside an application, so ordinary click-drags moved windows
    -- around. Without a plain-button drag bind the setting does nothing.
    --
    -- Window MOVE dragging is gone (the SUPER+LMB bind was unbound in
    -- custom/keybinds.lua); the one drag that remains is the SUPER +
    -- two-finger press RESIZE (see the general block above), and keyboard
    -- resizing lives in custom/keybinds.lua.

    -- A touch softer than the base config's 10.
    --
    -- The shell's popups and the task manager now blur the LIVE desktop (their
    -- layer rules turn xray off), and at size 10 that live content turned to
    -- mush -- you could no longer tell what was open behind the popup, which is
    -- the whole point of a card floating over your desktop. 8 keeps the
    -- background readable. This is global: every other blurred surface (the
    -- launcher, notifications, the session menu) softens with it.
    decoration = {
        blur = {
            size = 8,
        },
    },

    -- Touchpad scrolling: continuous, not stepped.
    --
    -- `emulate_discrete_scroll` defaults to 1, which makes Hyprland chop the
    -- touchpad's continuous motion into discrete wheel notches. That is why
    -- two-finger scrolling felt like it was sticking: every few pixels the
    -- gesture is rounded to a notch, so the content lurches and pauses instead
    -- of following your fingers. 0 passes the motion through as it arrives.
    --
    -- `scroll_factor` is dropped from the base config's 0.7 (and this file's
    -- earlier 1.0) to 0.5: the touchpad was too hot for general scrolling.
    -- Natural scrolling (two fingers up moves the page down) stays on -- that is
    -- a matter of taste, and the base config already had it on.
    input = {
        emulate_discrete_scroll = 0,
        touchpad = {
            natural_scroll = true,
            disable_while_typing = true,
            clickfinger_behavior = true,
            scroll_factor = 0.7,
            -- Tap gestures: tap-to-click (a tap is a click) and tap-and-drag
            -- (double-tap-and-hold drags INSIDE apps -- sliders, text
            -- selection, the sidebar's controls). This table REPLACES the base
            -- config's touchpad block, so every key must be restated here:
            -- anything left out silently falls back to the fork's default,
            -- which is how tap-to-click died and every tap gesture with it.
            -- Windows are NOT dragged by this: there is no plain mouse-drag
            -- bind (both were unbound), so a synthesized held button only
            -- ever reaches applications.
            --
            -- `drag_lock` is OFF (it was on, 2026-09-29, on request). Its whole
            -- purpose is the opposite of what a drag should do on this desktop:
            -- after a hold it KEEPS the drag alive with no finger on the pad,
            -- so lifting off left the drag hanging for about a second -- long
            -- enough that a drag that was over still looked live, and a drag
            -- that hit the end of a slider or list kept moving after the hand
            -- had already left. With it off, the synthesized button is
            -- released the instant the last finger lifts, for every
            -- application, which is the only behaviour a drag can have
            -- consistently. Clickfinger stays: that is the two-finger press
            -- used for the edge resize, and it is unrelated to release timing.
            -- ── Tap gestures stay ON. The phantom clicks are NOT taps. ───
            --
            -- REPORTED: "something is definitely using my cursor all the
            -- time, it's being clicked with selected etc" -- clicks and text
            -- selections appearing with nothing on the pad.
            --
            -- Turning these two off was tried on 2026-12-09 and reverted the
            -- same day, because it does not stop the clicks: they are not
            -- taps. They arrive from the kernel as real BTN_LEFT
            -- press/release pairs on the pad's own node. Measured off
            -- /dev/input/event16: 26 contacts and 3 clicks in 30 s, and in a
            -- 45 s window 15 whole seconds carried contacts while ZERO
            -- keystrokes were typed -- nobody typing, nobody touching. A tap
            -- setting has nothing to suppress there; libinput is handed a
            -- button, not a gesture.
            --
            -- WHY NO OPTION IN THIS FILE CAN FIX IT. The pad's HID report
            -- descriptor -- read straight out of
            -- /sys/bus/hid/devices/0018:06CB:CF0F.0005/report_descriptor --
            -- gives each finger exactly five fields: Confidence, Tip Switch,
            -- Contact ID, X and Y. There is no pressure usage and no width or
            -- height usage anywhere in those 680 bytes, which is why the
            -- kernel exposes no ABS_PRESSURE, no ABS_MT_PRESSURE and no
            -- ABS_MT_TOUCH_MAJOR. libinput's palm rejection, its pressure
            -- threshold and its size threshold all key off exactly those
            -- axes, so on this pad a real finger and electrical noise are
            -- byte-for-byte identical. That is why nothing here ever helped.
            --
            -- The fix belongs in libinput's device quirks, not in the
            -- compositor config: /etc/libinput/local-overrides.quirks with
            -- ModelTouchpadPhantomClicks, which drops button events that
            -- arrive with no finger down. These two stay ON because tapping
            -- is how this desktop is used.
            -- 2026-12-23: back to the STANDARD tap-and-drag setting. The
            -- custom touchpad daemon that emulated double-tap-drag while
            -- tap_and_drag was off had to let the first tap click through,
            -- so a double-tap fired a single click AND then a double click,
            -- and dragging selected whole words instead of letters. libinput's
            -- own tap-and-drag holds the first tap's button press until the
            -- second touch decides tap vs drag: a double-tap-drag is one held
            -- button (letter selection), and a plain double tap is just two
            -- clicks. Standard settings: tap-to-click on, tap-and-drag on,
            -- drag-lock off.
            tap_to_click = true,
            tap_and_drag = true,
            drag_lock = false,
            -- WHICH BUTTON an N-finger tap presses. This key was missing, and
            -- `hyprctl getoption input:touchpad:tap_button_map` answered
            -- [[EMPTY]] -- so a two-finger tap synthesised NO button at all.
            -- Every app in the config that offers a right-click menu (the
            -- file manager's Places rows and file rows, every context menu)
            -- was therefore unreachable by touchpad, no matter what it did
            -- with the press. This is the exact failure the comment above
            -- warns about, one key further down: the table REPLACES the base
            -- block, and what is left out silently disappears.
            --
            -- 1 / 2 / 3 fingers -> left / right / middle, the standard map,
            -- spelled the way the compositor reads it: `lrm`.
            --
            -- The previous value here was the literal "1,2,3". Hyprland's own
            -- help text for this key is "[lrm/lmr]" and anything else hits
            --     Tap button mapping unknown
            -- in the compositor (that string is in /usr/bin/Hyprland, next to
            -- the load path), which means the value was IGNORED and libinput's
            -- default left in place. That also explains why the earlier
            -- experiments here -- "1,2,0", "1,2,-1" -- "changed nothing
            -- observable": none of those were valid either, so none of them
            -- were ever applied. `lrm` is the map this line always meant.
            --
            -- The third entry is what makes a THREE-finger tap arrive at the
            -- focused application as a MIDDLE CLICK, and middle click is
            -- "paste the PRIMARY selection" in every text field on the
            -- desktop. That is a real bug on this machine: a three-finger
            -- tap inside an input pasted whatever text happened to be
            -- selected elsewhere (a page of settings, dumped into a prompt
            -- box). Confirmed with `wl-paste --primary`, which returns
            -- exactly the blob that appeared -- so the application was
            -- pasting its own PRIMARY, and the clipboard history was never
            -- involved (every Cliphist paste call was logged while the bug
            -- was live: zero hits).
            --
            -- It is LEFT as "3" anyway, because the third entry is not what
            -- fixes it. Setting it to 0 (and to -1) changed nothing
            -- observable, which says the tap button is not being decided
            -- here at all -- `clickfinger_behavior` below is the more likely
            -- author, and that one is load-bearing: it is what makes a
            -- two-finger PRESS a right button, which is the resize drag in
            -- custom/keybinds.lua. Guessing at this value risks silently
            -- turning three-finger taps into LEFT clicks, which is a worse
            -- bug than the one being fixed.
            --
            -- The actual fix is one line in custom/keybinds.lua: a
            -- modifier-free bind on the middle button, so a middle click is
            -- consumed by the compositor and never reaches an application.
            -- That holds no matter which layer synthesised it.
            tap_button_map = "lrm",
        },
    },
})

-- Trackpad gestures
--
--   four fingers left/right (plain)  ... switch desktops (base config).
--                                        CREATES the desktop when there is
--                                        none that way: a swipe past the last
--                                        desktop makes it, which is what
--                                        workspace_swipe_create_new = true
--                                        (hyprland/general.lua) is for, and
--                                        it is how the bottom pill's trailing
--                                        "+" is reached by gesture. The only
--                                        edge left with nowhere to go is
--                                        therefore the LEFT one -- ids start
--                                        at 1, so there is nothing there for
--                                        Hyprland to create. Swiping into it
--                                        flashes the bottom pill and moves
--                                        nothing (see "nothing happens here
--                                        any more" further down).
--   SUPER + four fingers left/right  ... take the focused window to the desktop
--                                        next door (and follow it there),
--                                        CREATING that desktop when there is
--                                        none that way (moveWindowToNeighbour)
--   four fingers down               ... close the focused window
--
-- The SUPER variant replaces SUPER+SHIFT+<number> (see custom/keybinds.lua).
--
-- Two things matter for whether the SUPER drag ever fires:
--
--   1. DISCRETE directions. Hyprland's Lua `direction` takes the axis names the
--      wiki documents -- "horizontal", "left", "right", "up", "down", "pinch"
--      -- and there is no 1:1 mode name among them. An unknown value makes
--      Hyprland reject the gesture at load time, which is exactly why
--      `direction = "swipe"` never did anything. "left"/"right" are the
--      discrete forms: one action per swipe, one binding per direction.
--
--   2. `mods` disambiguates, so nothing has to be unregistered. A
--      modifier-restricted gesture and the plain one with the same finger
--      count coexist: Hyprland matches the one whose modifiers fit what you
--      are actually holding. The base config's plain desktop switch stays.
--
--   3. Each action also fires the shell's "interrupt the SUPER tap" shortcut.
--      A plain SUPER *tap* opens the search panel on release, and a gesture is
--      not a key press, so without this the shell still saw an untouched SUPER
--      hold: letting go after moving a window opened the search bar on top of
--      everything. The interrupt is the shell's own switch for exactly this
--      ("this SUPER hold was used for something else"), so trip it on every
--      swipe that used SUPER.
-- Shared desktop actions (custom/popup.lua: show desktop, the desktops
-- overview, the wallpaper carousel, fullscreen slot memory). The popup
-- guards that used to gate the gestures here are retired: the settings and
-- task-manager apps are ordinary desktop windows now, so a gesture always
-- acts on the focused window.
local popup = require("custom.popup")
-- Performance mode's live flag (custom/performance.lua, written by the
-- settings app's toggle through scripts/performance/apply.sh).
local performance = require("custom.performance")
-- The "fills the screen" action, shared with SUPER+F (custom/keybinds.lua).
-- The swipe's maximize half was already right; what it never did was ask the
-- shell to give up the bar's exclusive zone, so the maximized window stopped
-- at the bar's reserved strip instead of reaching the top edge.
local cover = require("custom.cover")
-- Extra pointer travel at the left and right edges, "as if there is a second
-- screen next to it" (custom/pointer-edges.lua: two thin invisible strips).
require("custom.pointer-edges")

-- ── Where a SUPER swipe may take a window ───────────────────────────────
-- CREATE the desktop if there is none that way (requested 2026-09-26: no
-- more "No desktop that way" -- always create in the swiped direction).
--
-- History: the first version asked for "the workspace next door"
-- (`workspace = "r+1"`), which created one on EVERY overshoot -- the
-- "Freebuff randomly jumped to desktop 9" report. So creation was clamped to
-- the trailing "+" slot only, and a swipe left from the FIRST desktop said
-- "no desktop that way". The compaction service changed the picture: the
-- shell RENUMBERS desktops to stay contiguous (HyprlandData.compactWorkspaces,
-- via hl.dsp.workspace.change_id -- rename-in-place, windows and the active
-- pointer follow the object), so "create one to the left" can be done
-- honestly: put the window on an id BELOW the minimum and compaction
-- renumbers the set into [1..n] with the new desktop in the leftmost slot.
-- One step, one desktop, in exactly the direction swiped -- and no message.
-- ── The hidden pointer-edge strips are not desktops ────────────────────
-- custom/pointer-edges.lua creates two thin HEADLESS monitors to let the
-- pointer travel past the left/right edge. A window that ends up on one of
-- their workspaces is still mapped and running, but is rendered off-screen at
-- a negative width and is effectively "closed" to the user. Two places used
-- to let that happen:
--   * `window.move({direction})` falls through to the monitor in that
--     direction when no window sits that way on the current workspace. The
--     strips sit immediately left/right of the panel, so a horizontal
--     three-finger press at the wall sent the focused window to HEADLESS-R/L.
--   * desktop creation picked 5/6 as the next workspace id, which were the
--     strips' own workspaces.
-- These helpers identify the hidden workspaces and the visible desktop to
-- move anything that lands there back to safety.
local function isHeadlessMon(name)
    return type(name) == "string" and name:match("^HEADLESS%-") ~= nil
end

local function monitorName(m)
    local ok, n = pcall(function() return m.name end)
    if ok and type(n) == "string" then return n end
    return nil
end

local function headlessWorkspaceIds()
    local ids = {}
    local okm, mons = pcall(hl.get_monitors)
    if not okm or type(mons) ~= "table" then return ids end
    for _, m in ipairs(mons) do
        if isHeadlessMon(monitorName(m)) then
            local okw, ws = pcall(function() return m.active_workspace end)
            local id = okw and ws and ws.id
            if id and id > 0 then ids[id] = true end
        end
    end
    return ids
end

local function visibleWorkspaceId()
    local okm, mons = pcall(hl.get_monitors)
    if okm and type(mons) == "table" then
        for _, m in ipairs(mons) do
            if not isHeadlessMon(monitorName(m)) then
                local okw, ws = pcall(function() return m.active_workspace end)
                local id = okw and ws and ws.id
                if id and id > 0 then return id end
            end
        end
    end
    local ok, aw = pcall(hl.get_active_workspace)
    if ok and aw and aw.id and aw.id > 0 and aw.id <= 100 then return aw.id end
    return nil
end

local function workspacesInUse()
    local ids, seen = {}, {}
    local hidden = headlessWorkspaceIds()
    for _, w in ipairs(hl.get_windows() or {}) do
        local id = w.workspace and w.workspace.id
        if id and id >= 1 and id <= 100 and not hidden[id] and not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    local active = hl.get_active_workspace()
    if active and active.id and active.id >= 1 and active.id <= 100
        and not hidden[active.id] and not seen[active.id] then
        ids[#ids + 1] = active.id
    end
    table.sort(ids)
    return ids
end

-- Next id at or after `startId` that is neither in use nor owned by a
-- headless strip. Keeps desktop creation inside 1..100 and off the strips.
local function nextFreeWorkspaceId(ids, startId)
    local hidden = headlessWorkspaceIds()
    local used = {}
    for _, id in ipairs(ids) do used[id] = true end
    local id = startId
    while id <= 100 and (used[id] or hidden[id]) do id = id + 1 end
    if id > 100 then return nil end
    return id
end

-- The neighbouring desktop in `step` direction, or nil when there is none.
local function neighbourWorkspace(fromId, step)
    local ids = workspacesInUse()
    if step > 0 then
        for _, id in ipairs(ids) do
            if id > fromId then return id end
        end
    else
        for i = #ids, 1, -1 do
            if ids[i] < fromId then return ids[i] end
        end
    end
    return nil
end

local function moveWindowToNeighbour(step)
    local win = hl.get_active_window()
    local fromId = win and win.workspace and win.workspace.id
    if not fromId then return end
    local target = neighbourWorkspace(fromId, step)
    if not target then
        -- Nothing that way: CREATE one, one step, in the swiped direction.
        --
        -- Rightward: the trailing "+" slot -- max in use + 1 (the compaction
        -- keeps ids contiguous, so that is exactly the slot the bar shows).
        -- Leftward: ids start at 1, so when desktop 1 exists there is no
        -- free number below. Every existing desktop is renamed +1 (highest
        -- FIRST, so no rename collides with a not-yet-renamed id) -- which
        -- frees id 1 -- and the window then moves onto that freed id,
        -- creating the new leftmost desktop. Rename-in-place follows the
        -- windows and the active-workspace pointer, so nothing jumps; the
        -- set stays contiguous and the bar grows one slot on the left.
        local ids = workspacesInUse()
        local hidden = headlessWorkspaceIds()
        if step > 0 then
            local maxId = ids[#ids] or fromId
            if maxId < 100 then target = nextFreeWorkspaceId(ids, maxId + 1) end
        else
            local minId = ids[1] or fromId
            if minId > 1 then
                local cand = minId - 1
                while cand >= 1 and hidden[cand] do cand = cand - 1 end
                if cand >= 1 then target = cand end
            else
                local maxId = ids[#ids] or fromId
                if maxId >= 100 then return end
                -- A headless strip workspace sitting inside 1..100 would
                -- collide with the shifted ids; wait for it to move out.
                for _, id in ipairs(ids) do
                    if hidden[id + 1] then return end
                end
                for i = #ids, 1, -1 do
                    hl.dispatch(hl.dsp.workspace.change_id({ workspace = ids[i], id = ids[i] + 1 }))
                end
                target = minId -- freed by the renames above (was desktop 1)
            end
        end
        if not target then return end
    end
    hl.dispatch(hl.dsp.window.move({ workspace = target, follow = true }))
    hl.dispatch(hl.dsp.global("quickshell:searchToggleReleaseInterrupt"))
end

-- ═══ Four fingers sideways: the NATIVE live swipe, restored (2026-11-26) ═══
--
-- The desktop follows the fingers again. A discrete binding was tried here
-- first -- one commit per swipe, no live drag -- and it removed the stutter by
-- removing the motion, which is not what "snappy and clear" meant: the report
-- was "the desktops are not moving with the 4 fingers ... instead teleporting".
--
-- The lag that started all of this was never the live drag on its own. It was
-- two things on the same path, and the other one is fixed now:
--
--   * the SHELL forked `hyprctl monitors`, `workspaces`, `activewindow` and a
--     full client-list read on every gesture PROGRESS frame (services/
--     HyprlandData.qml treated each one as a state change). A keybind emits a
--     handful of events; a drag emits them continuously. Per-switch client
--     reads went 3.3 -> ~1.6 and the parse 27.5 ms -> ~7 ms once gesture frames
--     stopped counting as workspace changes.
--   * the compositor composites two complete desktops per frame while the
--     fingers are down -- that is what a live drag IS. Blur is already off for
--     every window (hyprland/rules.lua), so there is no per-frame blur pass
--     left to cut; what remains is the honest cost of showing both.
--
-- It also GLIDES on release now instead of snapping. With the `workspaces`
-- animation disabled the drag followed the fingers and then teleported the
-- remaining distance in one frame at the end; the short `desksettle` slide
-- below finishes the trip the hand started.
--
-- The tuning lives in hyprland/general.lua: 240 px / 0.05 / 2 -- a normal-length
-- gesture commits instead of dragging a third of the screen and sliding back,
-- 0.05 keeps a deliberate tiny drag from committing, and 2 lets an ordinary
-- flick finish the switch.
--
-- DO NOT re-add a `fingers = 4, direction = "left"/"right"` binding here: the
-- generic `horizontal` bind shadows it -- Hyprland matches the generic gesture
-- first ("previous HORIZONTAL shadows new LEFT") -- so the directional pair
-- never fires and the swipe silently goes back to the live drag anyway.

-- ═══ Three fingers down: pop the now bar's island out ══════════════════
--
-- The island's hover extension is a glance; this is the deliberate version of
-- the same view -- it TRANSFORMS the island into a card under itself that
-- stays until you press outside it (modules/ii/bar/NowBarPanel.qml).
--
-- ═══ REQUESTED (2026-09-26): only when the cursor is ON the middle island ═══
--
-- The compositor owns libinput (so it sees the gesture) but cannot see hover
-- over a layer surface; the shell owns hover but never sees gestures. So the
-- shell publishes the island's hover state to a runtime file and this gesture
-- reads it at gesture time:
--
--   $XDG_RUNTIME_DIR/ii-nowbar-hover.json   {"hovering":true,"ts":<epoch>}
--
-- Written by the shell's island (NowBar.qml) on hover changes, on panel
-- open/close, and refreshed by a 2s keepalive timer; this side treats the
-- file as stale after 10s without a refresh (a crashed shell must never
-- leave a dead "hovering" pinning the gesture) and treats "no file" as
-- not-hovering. The file is also what keeps 2/3-finger horizontal swipes
-- single-stepped: the island consumes those itself over its own surface, so
-- there are deliberately NO global horizontal binds here any more.
--
-- Falls back to the OLD always-fire behavior only if the file cannot be read
-- AT ALL (e.g. an older shell that has never written it) -- a half-updated
-- pair must not break the panel open. A file that says hovering=false is
-- honored as a real "no".
local function nowBarHoverFile()
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not dir or dir == "" then dir = "/tmp" end
    return dir .. "/ii-nowbar-hover.json"
end

-- ═══ Sidebar state, for the three-finger close ═════════════════════════
--
-- The compositor owns libinput and therefore every multi-finger gesture, but
-- it cannot see a Quickshell layer surface: there is no way for it to ask
-- "is a sidebar open right now". The shell publishes the one bit it knows
-- (GlobalStates.qml -> ii-sidebar-state.json), the same handshake the island
-- uses for hover just above.
--
--   {"left":true,"right":false,"ts":1756...}
--
-- A three-finger swipe TOWARDS an open sidebar closes it -- left on a swipe
-- left, right on a swipe right -- and is consumed there. That is the whole
-- point of the branch in the gesture handlers below: the window underneath a
-- sidebar is a window the user cannot see, so letting FIELD_SWIPE move or
-- swap it would act on something invisible. Sidebar wins outright while it is
-- open; with no sidebar open the swipe falls through to the window actions
-- exactly as before.
--
-- Returns nil for "cannot know", which the callers treat as "no sidebar" --
-- the safe direction, since the fallback is the pre-existing window action.
-- Staleness matters more here than for hover: a crashed shell that left
-- "left":true behind would otherwise make the left sidebar permanently
-- un-closeable by gesture, with nothing on screen to explain why.
local function sidebarStateFile()
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not dir or dir == "" then dir = "/tmp" end
    return dir .. "/ii-sidebar-state.json"
end

-- Reads the file, returning a table {left=bool, right=bool} or nil.
local function readSidebarState()
    local file = io.open(sidebarStateFile(), "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    local has_left = text:match('"left"%s*:%s*(true)') ~= nil
        or text:match('"left"%s*:%s*(false)') ~= nil
    local has_right = text:match('"right"%s*:%s*(true)') ~= nil
        or text:match('"right"%s*:%s*(false)') ~= nil
    if not has_left and not has_right then return nil end -- unparseable
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if ts and (os.time() - ts) > 10 then return nil end -- stale keepalive
    return {
        left = has_left and text:match('"left"%s*:%s*true') ~= nil,
        right = has_right and text:match('"right"%s*:%s*true') ~= nil,
    }
end

-- (readSwipeSuppressed and cursorInsideLeftSidebar were here for a
-- two-finger compositor bind for the sidebar's tab swipe, and are gone
-- with it: the bind never fired, so nothing ever called them.)

-- The close action itself. `direction` is the swipe: "left" closes the left
-- sidebar, "right" the right one.
local function closeSidebarToward(direction)
    local state = readSidebarState()
    if not state then return false end
    if direction == "left" and state.left then
        -- Both names are the shell's own GlobalShortcuts (SidebarLeft.qml /
        -- SidebarRight.qml), the same ones the keybinds fire, so this path
        -- and the keyboard path cannot drift apart.
        hl.dispatch(hl.dsp.global("quickshell:sidebarLeftClose"))
        return true
    end
    if direction == "right" and state.right then
        hl.dispatch(hl.dsp.global("quickshell:sidebarRightClose"))
        return true
    end
    return false
end

-- true / false / nil (nil = "cannot know" -> caller falls back).
local function readNowBarHover()
    local file = io.open(nowBarHoverFile(), "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    local hovering = text:match('"hovering"%s*:%s*(true)') ~= nil
        or text:match('"hovering"%s*:%s*(false)') ~= nil
    if not hovering then return nil end -- unparseable: same as unreadable
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if ts and (os.time() - ts) > 10 then return false end -- stale keepalive
    return text:match('"hovering"%s*:%s*true') ~= nil
end

-- ── Bar on screen? (the gesture handshake) ────────────────────────────
-- $XDG_RUNTIME_DIR/ii-bar-visible.json, written by the shell (modules/ii/
-- bar/Bar.qml) whenever `!hideBySlide`, refreshed every 2s while visible.
--
-- One fact about the bar, and it is the only one a gesture can honestly ask
-- for: IS IT ON SCREEN, and for the middle island's screen-x run and the
-- bar's painted height. `cursorOnMiddleBar()` below turns those three
-- numbers plus hl.get_cursor_pos() into the one yes/no SWIPE_DOWN_POP asks,
-- which is the rule that was asked for: the popup opens from the middle top
-- bar and nowhere else.
--
-- Same contract as readNowBarHover above, and for the same reason:
-- unreadable or unparseable is nil ("cannot know", caller decides), STALE is
-- false, so a crashed shell cannot leave the gestures latched on with no bar
-- to aim at.
local function barVisibleFile()
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not dir or dir == "" then dir = "/tmp" end
    return dir .. "/ii-bar-visible.json"
end

local function readBarVisible()
    local file = io.open(barVisibleFile(), "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    local seen = text:match('"visible"%s*:%s*(true)') ~= nil
        or text:match('"visible"%s*:%s*(false)') ~= nil
    if not seen then return nil end -- unparseable: same as unreadable
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if ts and (os.time() - ts) > 10 then return false end -- stale keepalive
    return text:match('"visible"%s*:%s*true') ~= nil
end

-- The bar's GEOMETRY, from the same file: the painted strip height and the
-- middle island's screen-x run. Nil when the file cannot answer or the
-- keepalive has gone stale, and every caller treats that as "not on the bar".
--
-- WHY GEOMETRY AND NOT THE HOVER FILE. `readNowBarHover` above answers the
-- same question the obvious way -- "did the island see a hover" -- and it is
-- the wrong instrument here. Island hover rides on layer-shell pointer
-- delivery, which is precisely what is missing when a fullscreen window is up,
-- when the bar's input region has gaps cut out of it, or when the pointer is
-- warped instead of walked. Measured, not assumed: with the pointer sitting
-- at x=854, y=25 -- dead centre of the middle island, whose painted run is
-- 669..1039 -- `islandHovered` stayed false and the hover file never wrote a
-- `true`. A gate that silently reads "no" is worse than no gate, because it
-- looks like the gesture is broken.
--
-- So the shell publishes where the middle bar IS, and the compositor does the
-- comparison itself against hl.get_cursor_pos(). No event, no delivery, no
-- input region: a pointer at (854, 25) is on the middle bar because the
-- arithmetic says so. It is also the only version that can be verified from
-- here, which is how the numbers below were obtained.
local function barGeometry()
    local file = io.open(barVisibleFile(), "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if ts and (os.time() - ts) > 10 then return nil end -- stale keepalive
    local visible = text:match('"visible"%s*:%s*true') ~= nil
    if not visible then return nil end
    local stripH = tonumber(text:match('"stripH"%s*:%s*([0-9%.]+)'))
    local midL = tonumber(text:match('"midL"%s*:%s*([0-9%.]+)'))
    local midR = tonumber(text:match('"midR"%s*:%s*([0-9%.]+)'))
    if not stripH or stripH <= 0 then return nil end
    if not midL or not midR or midR <= midL then return nil end
    return stripH, midL, midR
end

-- ── THE RULE ───────────────────────────────────────────────────────────
-- Is the pointer on the MIDDLE top bar, right now?
--
-- REQUESTED (2026-10-03): the three-finger swipe-down popup opens ONLY from
-- the middle top bar -- not from anywhere on the screen, not from the left
-- or right island, not from the empty stretches between them. This is that
-- rule and nothing else.
--
-- A touchpad swipe moves no cursor, but the cursor does not MOVE during one:
-- it is stationary, so parking it on the middle bar and swiping is stable and
-- repeatable. That is what makes a cursor-position gate usable for a
-- gesture at all, and it is why this is not the same thing as the earlier
-- broken version (which asked about the now-playing island's own hover and so
-- fired only in the one spot the island happened to occupy).
--
-- Fails OPEN, as every other reader here does: if the geometry cannot be read
-- -- shell down, bar hidden, file stale -- this returns false and the caller
-- keeps whatever the swipe did before any of this existed.
--
-- AND the access itself lives here, once, guarded. The first version of the
-- tracing call site asked for the cursor with a BARE hl.get_cursor_pos(),
-- and that is a loaded gun in a gesture callback: if it throws, the callback
-- aborts on that line, so the popup does not open AND the trace never gets
-- written -- a failure that looks exactly like "the gesture does not fire".
-- Everything that wants the pointer now asks this function.
local function cursorXY()
    local ok, cur = pcall(hl.get_cursor_pos)
    if not ok or not cur then return nil, nil end
    return tonumber(cur.x), tonumber(cur.y)
end

local function cursorOnMiddleBar()
    local stripH, midL, midR = barGeometry()
    if not stripH then return false end
    local x, y = cursorXY()
    if not x or not y then return false end
    return y >= 0 and y <= stripH and x >= midL and x <= midR
end



-- ── Wallpaper theatre owns 3-finger swipes while it is open ──────────
-- The shell's carousel consumes three fingers 1:1 while the theatre is up
-- (WallpaperSwipe3 -> WallpaperCarousel.feedDrag), so the compositor's own
-- 3-finger binds must stand down: one physical swipe would otherwise both
-- scroll the ring AND field-move a window. The keepalive file follows the
-- ii-nowbar-hover.json pattern, staleness included: a crashed shell that
-- never writes "open":false must not pin the gestures down forever.
local function wallpaperStageKeepaliveFile()
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not dir or dir == "" then dir = "/tmp" end
    return dir .. "/ii-wallpaper-stage.json"
end

local function wallpaperStageOpen()
    local file = io.open(wallpaperStageKeepaliveFile(), "r")
    if not file then return false end
    local text = file:read("*a")
    file:close()
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9]+)'))
    if ts and (os.time() - ts) > 10 then return false end -- stale keepalive
    return text:match('"open"%s*:%s*true') ~= nil
end

-- ── Now-bar PANEL open state (the popped-out card) ────────────────────
-- The shell publishes the card's open state to a runtime file, the same
-- handshake as the island hover file above. The compositor cannot see a
-- Quickshell layer surface, so it reads this at gesture time instead:
--
--   $XDG_RUNTIME_DIR/ii-nowbar-panel.json  {"open":true,"ts":...}
--
-- While the card is open, 3-finger up AND down must put it away -- the user
-- asked for it to disappear with either direction, and a swipe that ALSO
-- field-moves a window behind the popup veil would act on a window the user
-- cannot see. Staleness rule identical to the hover file: a crashed shell
-- that never writes "open":false must not pin the gestures down forever,
-- so an old file simply reads as closed.
local function nowBarPanelStateFile()
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not dir or dir == "" then dir = "/tmp" end
    return dir .. "/ii-nowbar-panel.json"
end

local function nowBarPanelOpen()
    local file = io.open(nowBarPanelStateFile(), "r")
    if not file then return false end -- no file = closed
    local text = file:read("*a")
    file:close()
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if ts and (os.time() - ts) > 10 then return false end -- stale = closed
    return text:match('"open"%s*:%s*true') ~= nil
end

-- ── Desktop-overview (the frosted desktop grid) open state ───────────
-- The grid is a Quickshell layer surface, so the compositor cannot see it,
-- and it matters: the plain four-finger swipe DOWN is the close-window drag,
-- so while the grid is up that same swipe would grab the focused window
-- standing BEHIND it and close it. The shell therefore publishes the grid's
-- state, and the drag checks it before it grabs anything:
--
--   $XDG_RUNTIME_DIR/ii-desktop-overview.json  {"open":true,"ts":...}
--
-- Same staleness rule as the two files above -- a missing or old file reads
-- as closed, so a crashed shell leaves the close-drag working (a swipe can
-- then only ADD the grid, never get stuck unable to remove it).
local function desktopOverviewStateFile()
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not dir or dir == "" then dir = "/tmp" end
    return dir .. "/ii-desktop-overview.json"
end

local function desktopOverviewOpen()
    local file = io.open(desktopOverviewStateFile(), "r")
    if not file then return false end -- no file = closed
    local text = file:read("*a")
    file:close()
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if ts and (os.time() - ts) > 10 then return false end -- stale = closed
    return text:match('"open"%s*:%s*true') ~= nil
end

-- ── Are there really four fingers on the pad? ────────────────────────────
-- The compositor cannot answer this, and it matters for exactly one gesture:
-- four fingers DOWN is the close-window drag. This touchpad reports
-- four-finger swipes with NO four fingers on it -- palm and grip noise under
-- libinput's gesture detection, measured 2026-10-22 at 100-272px of travel and
-- 900-3100px/s, i.e. the same shape as a deliberate short push. Trusting
-- those closed a window roughly every 45 seconds.
--
-- The shell's evdev tracker reads the real contacts and publishes them, so the
-- close-drag can tell the two apart:
--
--   $XDG_RUNTIME_DIR/ii-touchpad-fingers.json
--   {"fingers":4,"active":true,"ts":<epoch seconds>}
--
-- Epoch seconds, not milliseconds: this Lua's only wall clock is os.time(),
-- which is whole seconds -- so the file is refreshed on every tracker event and
-- by its 2s idle heartbeat, and anything older than 3s is treated as unknown. Missing,
-- stale, or active=false all read as NOT confirmed -- the safe direction,
-- because the conservative distance rule then does the deciding.
local function padFingersStateFile()
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not dir or dir == "" then dir = "/tmp" end
    return dir .. "/ii-touchpad-fingers.json"
end

-- ── Is a SHELL POPUP up right now? (the close-drag has no window to close) ──
-- The four-finger swipe DOWN is the close-drag: it grabs a WINDOW and drags
-- it towards the bottom of the screen. A popup on this desktop -- the task
-- manager, the launcher, the desktop grid, a bar card, a sidebar -- is a
-- Quickshell LAYER SURFACE, not a window, so the gesture used to reach
-- straight past it and drag (and close) the window standing BEHIND it.
-- Reported 2026-10-27: "popup windows like taskmanager etc are still not being
-- closed when having them open in the front".
--
-- The shell publishes whether one is up -- the same handshake the desktop grid
-- and the island card already use -- and republishes it every 3s while one is
-- up, so the 10s staleness rule cannot swallow a popup that has been open for
-- a while:
--
--   $XDG_RUNTIME_DIR/ii-popup-open.json  {"open":true,"ts":...}
--
-- A missing, old or unreadable file reads as CLOSED, which is the safe
-- direction: the close-drag keeps closing real windows, and a crashed shell can
-- never leave a swipe unable to close one.
local function shellPopupStateFile()
    local dir = os.getenv("XDG_RUNTIME_DIR")
    if not dir or dir == "" then dir = "/tmp" end
    return dir .. "/ii-popup-open.json"
end

local function shellPopupOpen()
    local file = io.open(shellPopupStateFile(), "r")
    if not file then return false end -- no file = nothing open
    local text = file:read("*a") or ""
    file:close()
    if text:match('"open"%s*:%s*true') == nil then return false end
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if ts and (os.time() - math.floor(ts)) > 10 then return false end -- stale = closed
    return true
end

local function fourFingersConfirmed()
    local file = io.open(padFingersStateFile(), "r")
    if not file then return false end
    local text = file:read("*a") or ""
    file:close()
    if text:match('"active"%s*:%s*true') == nil then return false end
    local fingers = tonumber(text:match('"fingers"%s*:%s*(%d+)')) or 0
    if fingers < 4 then return false end
    -- A file without a timestamp is NOT trusted: the publisher always writes
    -- one, so its absence means something else wrote this (or a truncated
    -- write), and an unconditioned "true" would then be permanent.
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if not ts then return false end
    if (os.time() - math.floor(ts)) > 3 then return false end
    return true
end

-- How many REAL contacts the shell's tracker saw just now, or nil when the
-- answer is not fresh (file missing, no timestamp, older than 3s). The same
-- file fourFingersConfirmed reads; this one answers only "how many", because
-- a phantom swipe is decided by a CONTRADICTION, not by an absence.
local function padFingersFresh()
    local file = io.open(padFingersStateFile(), "r")
    if not file then return nil end
    local text = file:read("*a") or ""
    file:close()
    local fingers = tonumber(text:match('"fingers"%s*:%s*(%d+)'))
    local ts = tonumber(text:match('"ts"%s*:%s*([0-9%.]+)'))
    if not fingers or not ts then return nil end
    if (os.time() - math.floor(ts)) > 3 then return nil end
    return fingers
end

-- (The swipe trace helper, `trace`, is DEFINED HERE rather than beside the
-- swipe-up body that first used it. A `local` in Lua is only visible to code
-- textually AFTER it, and anchoredTransition below also reports through it --
-- from inside a pcall, where calling a nil local reads as "the transition
-- threw" and then throws again on the error path. One definition, above every
-- user.)
local tracePath = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/quickshell-swipeup.log"
local function trace(line)
    pcall(function()
        local f = io.open(tracePath, "a")
        if not f then return end
        f:write(os.date("%H:%M:%S ") .. line .. "\n")
        f:close()
    end)
end

-- A trace file of its OWN for the popup gate, separate from the gesture
-- trace above. That file is written by dozens of gestures; one that answers
-- "was the cursor on the middle bar?" has to be readable on its own, and
-- sharing a file with the close-drag means the answer is buried under
-- whatever else the user did in the same second.
--
-- It exists because this gate has been wrong three different ways in one
-- session -- island hover, bar-visible, and a cursor position that only the
-- compositor can see -- and in every case the only evidence available was
-- "the swipe did nothing". One line per swipe says which way it went and why.
local popupGateTracePath =
    (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/bar-popup-gate.log"

-- Written with its own pcall rather than through tracef() above: this runs on
-- the swipe's critical path, and the reason the formatted-trace helper exists
-- at all is that an exception in a gesture callback IS the gesture failing.
local function gateTrace(...)
    -- The arguments are captured into a table BEFORE the pcall: `...` is in
    -- scope only in this function, not in a closure nested inside it, and
    -- reading it there is a syntax error rather than a silent nil.
    local args = { ... }
    local count = select("#", ...)
    pcall(function()
        local parts = {}
        for i = 1, count do parts[#parts + 1] = tostring(args[i]) end
        local f = io.open(popupGateTracePath, "a")
        if not f then return end
        f:write(os.date("%H:%M:%S ") .. table.concat(parts, " ") .. "\n")
        f:close()
    end)
end

-- Formatted trace, and the ONLY safe way to build one.
--
-- `trace(string.format(...))` looks safe -- trace() has a pcall around the file
-- write -- but the format runs at the CALL SITE, before trace() is entered, so
-- a bad argument throws straight past the guard. From inside a gesture
-- callback that is not a log line failing, it is the gesture failing: the
-- diagnostic silently deleted the feature it was added to watch (measured: a
-- `%d` on a fractional touchpad delta raised "bad argument to 'format'" in
-- the gesture END callback, so the close never ran).
--
-- So the formatting is inside the pcall here, and a value that cannot be
-- formatted degrades to a placeholder instead of taking the caller down. Any
-- trace of anything computed must go through this.
local function tracef(fmt, ...)
    local ok, line = pcall(string.format, fmt, ...)
    trace(ok and line or (tostring(fmt) .. " <unformattable>"))
end


-- Names and values of a gesture event's own fields, as a log line.
--
-- Written because this compositor build's gesture event has already cost one
-- whole feature: a field the close-drag assumed (`time_ms`) turned out not to
-- exist, and the resulting nil-minus-nil threw inside a callback nobody was
-- watching, so the four-finger close silently stopped working with nothing in
-- any log. Guessing a field name a second time is not a fix; printing the
-- fields once is. Safe on anything, including a nil or a non-table.
local function describeGestureEvent(e)
    local parts = {}
    if type(e) ~= "table" then return "event is " .. type(e) end
    for k, v in pairs(e) do
        if type(v) == "table" then
            local inner = {}
            for k2, v2 in pairs(v) do inner[#inner + 1] = tostring(k2) .. "=" .. tostring(v2) end
            parts[#parts + 1] = tostring(k) .. "{" .. table.concat(inner, ",") .. "}"
        else
            parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
        end
    end
    return "event{ " .. table.concat(parts, " ") .. " }"
end
-- ═══ 3/4-finger navigation: SWAP first, move only as the fallback ═══════
--
-- REQUESTED (2026-09-29). A three-finger swipe used to RELOCATE the focused
-- window into the field the swipe pointed at, which is why a plain "show me
-- the window next to this one" moved the desktop around instead of just
-- looking at it. The rule now:
--
--   1. SWAP (the normal case). There is a window over there -> focus moves to
--      it and NOTHING MOVES. You end up looking at the other window, which is
--      what a three-finger swipe means everywhere else.
--
--   2. FALLBACK (nothing over there). The NEIGHBOUR is moved across into the
--      space the swipe was asking about, and focus STAYS where it is -- so the
--      half of the screen you swiped towards is never left empty. This is the
--      "one app occupies a whole side" case: two windows side by side, swipe
--      down, nothing below to swap with, so the window beside you drops into
--      the lower half and the one you were looking at keeps the upper half and
--      grows into it.
--
-- WHY THIS IS LUA AND NOT field-move.py. That script could not do the swap at
-- all: `hl.dsp.focus({ window = "address:0x..." })` is rejected --
-- "expected a window object or selector" -- because this build takes a real
-- window OBJECT, which only code inside the config can produce. Every
-- `hyprctl dispatch hl.dsp.window.move({ window = "address:..." })` the old
-- script issued was failing the same way and being swallowed, which is why
-- the old 3f swipes so often did nothing visible. The focus and move
-- dispatchers here act on the FOCUSED window, so "focus the other one" IS the
-- swap, and "focus it, then move, then focus back" IS the fallback.
--
-- Exposed as a global so the CTRL+SUPER+arrow keybinds (custom/keybinds.lua,
-- loaded after this file) share exactly one implementation.

-- Edge-adjacency tolerance for the swipe geometry, in logical px. Same value
-- field-move.py used, so a swipe treats a window as "directly above/below"
-- across the small gaps the tiler leaves between neighbours.
local GAP_TOL = 26

local function fieldsInWorkspace(wsId)
    local out = {}
    for _, w in ipairs(hl.get_windows() or {}) do
        if w.workspace and w.workspace.id == wsId and w.mapped ~= false
            and w.hidden ~= true and not w.floating and not w.pinned
            and (w.fullscreen or 0) == 0 then
            out[#out + 1] = w
        end
    end
    return out
end

local function rectsOverlap(a, b, axis)
    -- axis "x": do the two windows share a column?
    if axis == "x" then
        local lo = math.max(a.at.x, b.at.x)
        local hi = math.min(a.at.x + a.size.x, b.at.x + b.size.x)
        return math.max(0, hi - lo)
    end
    local lo = math.max(a.at.y, b.at.y)
    local hi = math.min(a.at.y + a.size.y, b.at.y + b.size.y)
    return math.max(0, hi - lo)
end

-- The window a swipe towards `direction` should swap with: the NEAREST one
-- whose centre is on that side of ours and which shares our row (left/right)
-- or our column (up/down) closely enough to read as "over there".
local function neighbourInDirection(me, wins, direction)
    local mcx = me.at.x + me.size.x / 2
    local mcy = me.at.y + me.size.y / 2
    local best, bestD = nil, nil
    local cands = {}
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local ocx = o.at.x + o.size.x / 2
            local ocy = o.at.y + o.size.y / 2
            local along, cross, need
            if direction == "left" then
                along = (ocx < mcx - GAP_TOL) and (mcx - ocx) or nil
                if along then cross = rectsOverlap(o, me, "y"); need = me.size.y * 0.4 end
            elseif direction == "right" then
                along = (ocx > mcx + GAP_TOL) and (ocx - mcx) or nil
                if along then cross = rectsOverlap(o, me, "y"); need = me.size.y * 0.4 end
            elseif direction == "up" then
                along = (ocy < mcy - GAP_TOL) and (mcy - ocy) or nil
                if along then cross = rectsOverlap(o, me, "x"); need = me.size.x * 0.4 end
            else -- down
                along = (ocy > mcy + GAP_TOL) and (ocy - mcy) or nil
                if along then cross = rectsOverlap(o, me, "x"); need = me.size.x * 0.4 end
            end
            -- It has to share the row/column we are looking along, or it is
            -- not "over there", it is just some other window.
            if along and cross >= need then
                cands[#cands + 1] = { w = o, d = along }
                if bestD == nil or along < bestD then
                    best, bestD = o, along
                end
            end
        end
    end
    -- When two windows sit equally near in the swipe direction (e.g. a
    -- full-width window below/above a split row), the cursor's cross-axis
    -- position picks which one is the target.
    if #cands > 1 and bestD then
        local cx, cy = cursorXY()
        local cursorCross = nil
        if cx and cy then
            if direction == "left" or direction == "right" then
                cursorCross = cy
            else
                cursorCross = cx
            end
        end
        if cursorCross then
            for _, c in ipairs(cands) do
                if c.d <= bestD + GAP_TOL then
                    local o = c.w
                    local lo, hi
                    if direction == "left" or direction == "right" then
                        lo, hi = o.at.y, o.at.y + o.size.y
                    else
                        lo, hi = o.at.x, o.at.x + o.size.x
                    end
                    if cursorCross >= lo and cursorCross <= hi then
                        return o
                    end
                end
            end
        end
    end
    return best
end


-- Which side of a window a swipe retracts when there is nothing to move into:
-- the side FACING AWAY from the swipe, because that is the side whose
-- neighbour can grow into the room this window gives up.
--
--   swipe up    -> retract the BOTTOM edge, the window below grows upward
--   swipe down  -> retract the TOP edge, the window above grows downward
--   swipe left  -> retract the RIGHT edge, the window right grows leftward
--   swipe right -> retract the LEFT edge, the window left grows rightward
--
-- "Retract" is a resize anchored at the top-left corner, so only the two
-- edges that hang off the BOTTOM/RIGHT can be pulled in on the window itself
-- (up, left). The other two (down, right) are the same layout expressed on
-- the OTHER window: growing the neighbour that shares the row/column pushes
-- its far edge past ours, which is precisely our near edge retreating.
local SWIPE_DIR = { left = "l", right = "r", up = "u", down = "d" }
-- The axis a swipe trades room on: a horizontal swipe moves width around, a
-- vertical one moves height.
local SWIPE_AXIS = { left = "x", right = "x", up = "y", down = "y" }
local RETRACT_ON_SELF = { up = "y", left = "x" } -- resize OUR window smaller
local RETRACT_ON_OTHER = { down = "y", right = "x" } -- resize the NEIGHBOUR bigger
-- The side a dead-end swipe reaches ACROSS to find the window that fills the
-- gap. Swiping up finds the window BELOW, swiping right finds the one to the
-- LEFT -- always the far side, because that is the side being retracted.
local RETRACT_ACROSS = { up = "down", down = "up", left = "right", right = "left" }

-- Smallest and largest slice, in logical px, a retract may take or hand over.
-- Without a floor a swipe could squeeze a window down to a sliver; without a
-- ceiling it could swallow its neighbour whole.
local RETRACT_MIN = 120
-- Hard floor on the result of any resize a swipe asks for. A window narrower
-- or shorter than this is not a window any more -- it is the "weirdly created
-- space" a swipe is supposed to be fixing, so a swipe must never make one,
-- and a swipe that lands on one grows it back out. Set below the width a
-- sensible column reaches (the 294px column in a four-window layout is fine),
-- well above the slivers (120-200px) a bad move leaves behind.
local MIN_SIDE_W = 320
local MIN_SIDE_H = 200

-- How much a dead-end swipe is allowed to hand over, in logical px, along
-- `axis`. Three limits, all of them learned the hard way:
--
--   * we keep MIN_SIDE ourselves, or the swipe is refused;
--   * we never give away more than a third of what we have, so a swipe moves
--     the layout instead of redrawing it;
--   * and the swap is only allowed to take from windows that have slack --
--     the tiler pays a horizontal give out of our WHOLE column, not just out
--     of us, so a generous give quietly turns the windows stacked below us
--     into 190px slivers (measured: a 395px give on a 791px window left its
--     two neighbours at 196 and 194).
local function retractAllowance(me, across, wins, axis)
    local floorSize = (axis == "x") and MIN_SIDE_W or MIN_SIDE_H
    local mine = (axis == "x") and me.size.x or me.size.y
    local room = math.max(0, mine - floorSize)
    local slack = 0
    for _, o in ipairs(wins) do
        if o.address ~= me.address and (not across or o.address ~= across.address) then
            -- Same row (for a width trade) or same column (for a height one).
            local shares = (axis == "x") and rectsOverlap(o, me, "y") > 0
                or rectsOverlap(o, me, "x") > 0
            if shares then
                local s = (axis == "x") and o.size.x or o.size.y
                slack = slack + math.max(0, s - floorSize)
            end
        end
    end
    return math.min(math.min(room, slack), math.max(RETRACT_MIN, math.floor(mine / 3)))
end

-- Put the cursor back exactly where it was.
--
-- `input.follow_mouse` (hyprland/general.lua) warps the pointer onto whatever
-- window a dispatcher focuses, and EVERY geometry verb here focuses its
-- target: `move`/`resize` act on the focused window on this build (the
-- `window =` selector is dropped -- verified: a resize aimed at an unfocused
-- window landed on the focused one instead). So the focus juggling these
-- swipes need would otherwise drag the pointer across the screen, which is
-- exactly the "it only moves the cursor" symptom this replaces. Snapshotting
-- the pointer before the moves and restoring it after makes the layout change
-- the ONLY visible effect.
--
-- The restore is TIMED, not immediate. Dispatch is asynchronous: the last
-- `focus` is still queued when this function runs, and it warps the pointer
-- on its way through, so an immediate restore is undone a frame later. The
-- callback therefore fires again one or two frames down, once the queue has
-- drained, and only moves the pointer if it is not already where it belongs.
local function cursorHold()
    local cur = hl.get_cursor_pos()
    if not cur then return function() end end
    local function restore()
        local now = hl.get_cursor_pos()
        -- Only if something actually moved it: a restore that always fires
        -- would fight the user if they moved the mouse during the animation.
        if now and (math.abs(now.x - cur.x) > 0.5 or math.abs(now.y - cur.y) > 0.5) then
            hl.dispatch(hl.dsp.cursor.move({ x = tostring(cur.x), y = tostring(cur.y) }))
        end
    end
    return function()
        restore()
        hl.timer(restore, { timeout = 40, type = "oneshot" })
        hl.timer(restore, { timeout = 120, type = "oneshot" })
    end
end

-- Resize a window to an ABSOLUTE size, by address.
--
-- Two things about this build make the naive version wrong, and both of them
-- showed up as "the swipe resized the wrong window, or not at all":
--
--   * `resize` acts on the FOCUSED window, and dispatch is queued. Firing
--     `focus` and `resize` back to back lets the resize land on whatever was
--     focused before the focus was processed. So: if the target is already
--     active, resize straight away; otherwise focus first and resize from a
--     timer, once the queue has drained.
--   * A resize can be swallowed entirely -- the tiler clamps a request that
--     does not fit its parent and, in the nested layouts a swipe produces,
--     sometimes drops it. So the size is read back afterwards and the resize
--     is retried once against the size the window actually has.
local function resizeTo(addr, width, height)
    local w = hl.get_window("address:" .. addr)
    if not w then return end
    local want = {
        x = math.max(MIN_SIDE_W, math.floor(width)),
        y = math.max(MIN_SIDE_H, math.floor(height))
    }

    local function fire(attempt, from)
        local cur = hl.get_window("address:" .. addr)
        if not cur then return end
        local aw = hl.get_active_window()
        if not aw or aw.address ~= addr then
            -- The focus has not been processed yet (dispatch is queued).
            hl.dispatch(hl.dsp.focus({ window = cur }))
            if attempt < 3 then
                hl.timer(function() fire(attempt + 1, from) end, { timeout = 45, type = "oneshot" })
            end
            return
        end
        local tx, ty = want.x, want.y
        if from then
            -- A previous attempt was clamped or dropped. Ask for the same
            -- CHANGE again, measured from where the window actually is now.
            tx = math.max(MIN_SIDE_W, cur.size.x + (want.x - from.x))
            ty = math.max(MIN_SIDE_H, cur.size.y + (want.y - from.y))
        end
        hl.dispatch(hl.dsp.window.resize({ x = tostring(tx), y = tostring(ty) }))
        if attempt < 2 then
            hl.timer(function()
                local after = hl.get_window("address:" .. addr)
                if not after then return end
                if math.abs(after.size.x - tx) > 8 or math.abs(after.size.y - ty) > 8 then
                    tracef("  resize retry %s %dx%d wanted %dx%d",
                        tostring(after.class), after.size.x, after.size.y, tx, ty)
                    fire(attempt + 1, from or { x = after.size.x, y = after.size.y })
                end
            end, { timeout = 120, type = "oneshot" })
        end
    end

    local aw = hl.get_active_window()
    if aw and aw.address == addr then
        fire(1, nil)
    else
        hl.dispatch(hl.dsp.focus({ window = w }))
        hl.timer(function() fire(1, nil) end, { timeout = 45, type = "oneshot" })
    end
end

-- Trade places with another window. `window.move` (movewindow) restructures
-- the tiler tree, and in a layout with a stack beside a full-height window it
-- leaves holes -- verified: moving a full-height window into a column that
-- held two stacked ones left the opposite quadrant EMPTY and put two windows
-- in the same slot. `window.swap` exchanges the two nodes in place, which
-- gives the same visible result (both apps change position AND size, the
-- layout stays gap-free) without the tree surgery. Falls back to `move` only
-- if this build ever stops accepting `target`.
local function swapWith(addr, targetAddr)
    local me = hl.get_window("address:" .. addr)
    local other = hl.get_window("address:" .. targetAddr)
    if not me or not other then return false end
    hl.dispatch(hl.dsp.focus({ window = me }))
    local ok = pcall(function()
        hl.dispatch(hl.dsp.window.swap({ target = other }))
    end)
    return ok
end

-- Force the tiler to re-seat a window: float it and immediately un-float it.
-- Un-floating re-inserts the window into the tree, and the tree hands it a
-- fair cell again.
--
-- This is the ONLY way back from a window the tiler has wedged, and that is
-- not a guess. Measured: once a stacked window has been squeezed to 9px wide
-- it refuses EVERY growth request afterwards -- 200, 391 and 600 all came
-- back with no change at all -- so no amount of swiping can change its size
-- again. Float/un-float took the same window from 9x468 to 294x232 and left
-- its column neighbour at 294x230: the two of them evened out, which is the
-- whole point.
-- Forward declaration: `refocus` is defined below this point, and a local
-- function is only visible to code textually after it.
--
-- This declaration was DEAD for a long time and the cost was a live bug. The
-- definition below was spelled `function refocus(addr)` -- a GLOBAL assignment
-- -- so it never assigned to this local. Every call therefore resolved to a
-- nil GLOBAL, and the only reason it went unnoticed is that the calls are all
-- inside `hl.timer` callbacks and pcall bodies, where a throw is swallowed.
--
-- Measured, by running the exact call: `attempt to call a nil value (global
-- 'refocus')`. It fired on every three-finger refusal, in restore(), AFTER
-- the window had been put back -- so the shiver ran and then the error banner
-- appeared, which is exactly the reported symptom.
--
-- THE SPELLING MATTERS TWICE OVER, and this file has now got it wrong in BOTH
-- directions. Only a BARE `function refocus(addr)` assigns to this local. A
-- `local function refocus(addr)` is sugar for `local refocus; refocus = ...`:
-- it declares a SECOND local, shadowing this one, so this declaration stays
-- nil forever and every call still raises
-- `attempt to call a nil value (upvalue 'refocus')`. Identical symptom, so
-- "fix" attempts that only swap one of the two spellings change nothing --
-- which is exactly what happened once. Checked mechanically now, by scanning
-- every forward declaration in this file against every `local function` of
-- the same name.
local refocus

local function reseat(addr)
    -- Dispatch is queued, so a focus followed straight away by a float lands
    -- on whatever was focused BEFORE (measured: the sliver stayed 81px and a
    -- neighbour was floated instead). Wait for each step to take effect:
    -- focus, confirm the target is active, float, then unfloat once active
    -- again. After unfloating the tiler can hand back the same sliver size,
    -- so below-floor size is then grown with an absolute resize.
    local floatIt, unfloatIt
    local function get()
        return hl.get_window("address:" .. addr)
    end
    local function focusIt(nextFn, tries)
        local w = get()
        if not w then return end
        local aw = hl.get_active_window()
        if aw and aw.address == addr then
            nextFn()
            return
        end
        hl.dispatch(hl.dsp.focus({ window = w }))
        if (tries or 0) < 12 then
            hl.timer(function() focusIt(nextFn, (tries or 0) + 1) end,
                { timeout = 45, type = "oneshot" })
        end
    end
    unfloatIt = function()
        local cur = get()
        if not cur then return end
        focusIt(function()
            cur = get()
            if not cur then return end
            if cur.floating then
                hl.dispatch(hl.dsp.window.float({ action = "unset" }))
            end
            hl.timer(function()
                local after = get()
                if after and not after.floating
                    and (after.size.x < MIN_SIDE_W or after.size.y < MIN_SIDE_H) then
                    resizeTo(addr, math.max(MIN_SIDE_W, after.size.x),
                        math.max(MIN_SIDE_H, after.size.y))
                end
                hl.timer(function() refocus(addr) end,
                    { timeout = 60, type = "oneshot" })
            end, { timeout = 100, type = "oneshot" })
        end, 0)
    end
    floatIt = function()
        local w = get()
        if not w then return end
        focusIt(function()
            w = get()
            if not w then return end
            if not w.floating then
                hl.dispatch(hl.dsp.window.float({ action = "set" }))
            end
            hl.timer(unfloatIt, { timeout = 70, type = "oneshot" })
        end, 0)
    end
    floatIt()
    -- Belt and braces: never leave the window floating if a dispatch is lost.
    hl.timer(function()
        local cur = get()
        if cur and cur.floating then
            trace("  reseat: unfloating late")
            unfloatIt()
        end
    end, { timeout = 600, type = "oneshot" })
end

-- Hard minimum for desktop-attached (tiled) windows, enforced live.
--
-- Hyprland's `min_size` window rule does not hold a TILED window on this
-- build (measured 2026-12-20: two fresh tiled windows, a relative shrink
-- left one at 81px wide even with min_size set to 320x200). So a small
-- guard watches the active workspace and reseats any tiled window that has
-- fallen below the floor. A short 0.3s grace keeps a window that is still
-- settling right after it opens from being touched. A crowded layout where
-- every window is under the floor is left alone (there is no room to give);
-- a lone window is always repaired, because it should fill its workspace.
local minGuardBusy = false
local minGuardSeen = {}

-- There is deliberately NO per-app minimum height here. Growing Discord to
-- 600 px after every switch moved every window on the desktop on each
-- swap. Discord's own minimum size (its settings.json MIN_HEIGHT) is what
-- clipped its bottom input row inside a shorter tile; changing that in the
-- app's own settings lets its layout fit the tile instead, so no window
-- has to be resized by the compositor.
hl.timer(function()
    if minGuardBusy then return end
    local ok, err = pcall(function()
        local act = hl.get_active_workspace()
        if not act or not act.id or act.id < 1 then return end
        local wins = hl.get_windows() or {}
        local tiled = {}
        for _, w in ipairs(wins) do
            local ws = w and w.workspace
            if w and w.address and ws and ws.id == act.id
                and not w.floating and (tonumber(w.fullscreen) or 0) == 0 then
                tiled[#tiled + 1] = w
            end
        end
        local now = os.clock()
        for _, w in ipairs(tiled) do
            local sz = w.size or {}
            local sw, sh = tonumber(sz.x) or 0, tonumber(sz.y) or 0
            local small = sw > 0 and sh > 0 and (sw < MIN_SIDE_W or sh < MIN_SIDE_H)
            if small then
                local healthyOther = false
                for _, o in ipairs(tiled) do
                    if o.address ~= w.address then
                        local osz = o.size or {}
                        local ow, oh = tonumber(osz.x) or 0, tonumber(osz.y) or 0
                        if ow >= MIN_SIDE_W and oh >= MIN_SIDE_H then
                            healthyOther = true
                            break
                        end
                    end
                end
                if #tiled == 1 or healthyOther then
                    local since = minGuardSeen[w.address]
                    if not since then
                        minGuardSeen[w.address] = now
                    elseif now - since >= 0.3 then
                        minGuardSeen[w.address] = nil
                        minGuardBusy = true
                        tracef("min-guard: reseating %s %dx%d (floor %dx%d)",
                            tostring(w.class), sw, sh, MIN_SIDE_W, MIN_SIDE_H)
                        local prev = hl.get_active_window()
                        local prevAddr = prev and prev.address or nil
                        reseat(w.address)
                        hl.timer(function()
                            minGuardBusy = false
                            local cur = hl.get_active_window()
                            if prevAddr and (not cur or cur.address == w.address) then
                                local p = hl.get_window("address:" .. prevAddr)
                                if p then hl.dispatch(hl.dsp.focus({ window = p })) end
                            end
                        end, { timeout = 900, type = "oneshot" })
                        return
                    end
                end
            else
                minGuardSeen[w.address] = nil
            end
        end
    end)
    if not ok then trace("min-guard FAILED: " .. tostring(err)) end
end, { timeout = 250, type = "repeat" })

-- Hand `give` px of room along `axis` from the focused window to `other`.
--
-- Used when a swipe lands on a window that is exactly the same size as the
-- one under the pointer: swapping those two moves the apps but leaves every
-- number on screen where it was, which is what "the swipe doesn't change
-- their sizes" looks like (two windows in one narrow column, say). In that
-- case the swipe means "give that window more room", and this is that --
-- the same two resizes the dead-end retract already makes, in the same
-- order, so it inherits the same safety.
local function transferTo(addr, otherAddr, axis, wins)
    local me = hl.get_window("address:" .. addr)
    local other = hl.get_window("address:" .. otherAddr)
    if not me or not other then return false end
    local give = retractAllowance(me, other, wins, axis)
    if give < RETRACT_MIN then return false end
    local mw, mh = me.size.x, me.size.y
    local ow, oh = other.size.x, other.size.y
    if axis == "x" then
        resizeTo(otherAddr, ow + give, oh)
        hl.timer(function() resizeTo(addr, mw - give, mh) end, { timeout = 70, type = "oneshot" })
    else
        resizeTo(otherAddr, ow, oh + give)
        hl.timer(function() resizeTo(addr, mw, mh - give) end, { timeout = 70, type = "oneshot" })
    end
    tracef("  transfer %s by %d to %s", axis, give, tostring(other.class))
    return true
end

-- ═══ Pressed against the wall ═══════════════════════════════════════════
--
-- REQUESTED (2026-10-01): a swipe at an edge -- where there is no window to
-- trade with -- should feel like shoving the window into the wall, and the
-- window should be squashed flat by it while whatever sits beside it takes
-- the room.
--
-- What it CANNOT be is a restack: two apps side by side, three fingers down,
-- ending up one above the other. That is measured, not assumed, and the
-- measurements are at the call site. The short version: this is Dwindle, its
-- split axis is fixed by the order the windows arrived, `window.move` is a
-- swap that does nothing at a dead end, `window.resize` only trades room along
-- the axis the layout is already splitting, and float/un-float puts a window
-- back in the node it left. So the press can only give ground along an axis
-- the layout is already splitting, which is why the AXIS is measured rather
-- than assumed: see spanAxis below.
--
-- One resize of the pressed window does the whole thing: measured, asking a
-- 791px column for 1588 came back 1507 with its sibling squeezed to 75 --
-- Dwindle pays for the request out of the sibling, so the two windows always
-- end up exactly filling the band and no hole can appear.
--
-- THE PRESS SNAPS TO THE GRID. IT NEVER RESIZES BY A RATIO. A press gives up
-- exactly ONE CELL and whatever was sharing the band grows into it:
--
--     4 apps in a 2x2, every window already one cell  -> the press does
--     NOTHING. There is no finer cell to fall into, so the swipe is a no-op.
--
--     3 apps, one spanning two cells beside two that span one each -> the
--     two-cell window becomes one cell, its neighbour becomes two.
--
-- The cell is READ OFF THE LAYOUT, not assumed -- but it is not a fixed size
-- either. Dwindle only ever splits in two, so the finest division present IS
-- the grid: "is anything smaller than me beside me" is what decides whether we
-- are still spanning more than one cell, and the 2x2 case (nothing smaller
-- anywhere) is therefore correctly a no-op. The SIZE of the cell we hand over
-- is then simply half of our own extent, so the neighbour that was half our
-- size takes the whole cell and doubles. Nothing here is measured against a
-- constant, which is why the same press reads correctly on a 3-app layout and
-- on a 4x4 one.
--
-- THE CELL IS FIXED, NOT MEASURED FROM THE SWIPE. The gesture action takes no
-- arguments on this build, so how hard the push was cannot be read off it; a
-- press is always one cell, never two. Stated rather than implied.
--
-- The window a press TRADES with: the one sharing our band -- beside us, or
-- above/below us. Overlap on the cross axis decides "shares a band"; the
-- largest overlap wins, nearest breaks a tie.
local function bandPartner(me, wins)
    local best, bestOverlap, bestDistance = nil, nil, nil
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            -- Sharing a ROW (overlap in y) means side by side; sharing a
            -- COLUMN (overlap in x) means stacked.
            local sideBySide = rectsOverlap(o, me, "y")
            local stacked = rectsOverlap(o, me, "x")
            local overlap = math.max(sideBySide, stacked)
            if overlap > 0 then
                local distance = (sideBySide >= stacked)
                    and math.abs(o.at.x - me.at.x)
                    or math.abs(o.at.y - me.at.y)
                if best == nil or overlap > bestOverlap
                    or (overlap == bestOverlap and distance < bestDistance) then
                    best, bestOverlap, bestDistance = o, overlap, distance
                end
            end
        end
    end
    return best
end

-- ONE GRID CELL, measured from the layout: the finest division the workspace
-- already contains along `axis`, i.e. the smallest extent any other tiled
-- window occupies. `wins` is already filtered to real tiled windows (no
-- floaters, no fullscreen, no pinned -- see fieldsInWorkspace), so the grid is
-- read off the whole layout rather than off one band.
--
-- Requiring the windows to SHARE A BAND first was measured to be wrong, and
-- wrong on the exact layout this is for: a window two cells tall sits in a
-- column of its own, so nothing shares its column, and the press refused the
-- one case it was built for. The grid is a property of the screen, not of a
-- pair.
--
-- Only windows strictly SMALLER than us set the cell. A window already the
-- size of everything around it is one cell already, which is exactly the 2x2
-- case where the press must do nothing.
local function gridStep(me, wins, axis)
    local mine = (axis == "x") and me.size.x or me.size.y
    local step = nil
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local theirs = (axis == "x") and o.size.x or o.size.y
            if theirs < mine - 1 and (step == nil or theirs < step) then
                step = theirs
            end
        end
    end
    return step
end

-- WHICH AXIS THE PRESS TRADES, AND HOW BIG A CELL IS. A window spans more than
-- one cell on an axis exactly when something sharing its band is smaller than
-- it on THAT axis: a tall window beside two short ones is two cells TALL, and
-- height is what it gives up.
--
-- Deriving the axis from the PAIR instead -- from the axis the two windows
-- share -- was measured to be wrong. Two windows side by side share their
-- height, so that rule always answered "width"; a tall window beside two
-- short ones has the same width as both, so it came back "already a single
-- cell" and the press did nothing on the one layout that should have snapped.
--
-- Neither axis smaller than us means we are one cell already, so there is
-- nothing to fall into. When both axes qualify (a window bigger than its
-- neighbours in both directions) the one it spans MORE cells of wins: that is
-- the coarser, more meaningful cell.

-- WHY THE PRESS DOES NOT RESIZE (this used to be tradeableOn, now removed).
-- These are the measurements that ruled the resize path out, kept because they
-- are the reason pressBand moves a window instead of resizing one:
--
--   * Two windows side by side, asking for a height -> SILENTLY IGNORED. That
--     pair is split on width, so height is not a dimension it can trade.
--   * Two windows stacked, asking for a height -> applied.
--   * A window ALONE in its column -> height silently ignored, whatever it is
--     asked for. Its column has no vertical split, so its height is simply
--     not a traded dimension.
--   * A window spanning the FULL WIDTH, asking for a width -> silently
--     ignored, in BOTH the plain and the "exact" form (verified asking 791 of
--     1588). It has no row-mate to pay the request out of.
--
-- Dwindle pays a resize out of a sibling along the axis the layout is already
-- splitting. A window that spans the whole width, or stands alone in its
-- column, has no such sibling -- so the request is discarded without any
-- error, and the swipe looks broken. That was the reported symptom.

local function spanAxis(me, wins)
    local best = nil
    for _, axis in ipairs({ "x", "y" }) do
        local step = gridStep(me, wins, axis)
        -- Oversized only. Whether the axis is TRADEABLE is deliberately not
        -- checked here: a lone two-cell window spans an axis it cannot trade,
        -- and that is precisely the case the move below exists to handle.
        if step then
            local mine = (axis == "x") and me.size.x or me.size.y
            local span = mine / step
            if best == nil or span > best.span then
                best = { axis = axis, cell = step, span = span }
            end
        end
    end
    if not best then return nil, nil end
    return best.axis, best.cell
end

-- (This used to be rowMates, the "windows beside us" lookup, and before that
-- colMates, the "windows above and below" lookup. Both are gone: each found
-- nothing in half the layouts, which is exactly how the press came to refuse
-- and then to fall through to a resize the tiler discarded. swipeBand now
-- takes the union of the two, and the reasoning survives in its notes.)

-- WHICH NEIGHBOUR GROWS, GIVEN A HORIZONTAL SWIPE. The user named this exactly:
-- THE BAND FOR A GIVEN SWIPE: every window that shares a line with us, whether
-- beside us or above/below us.
--
-- Why the union, measured: which set can actually grow depends on the layout,
-- and neither half is enough on its own.
--
--   * "lone full-height window beside a two-window stack": the stack shares our
--     ROW (it is in the other column, so it overlaps us in y but not in x).
--     A vertical swipe grows the bottom of that stack. (measured: P 791x988 ->
--     791x491, the bottom of the stack 791x491 -> 1588x491, the top untouched)
--
--   * "long window across the bottom, two windows side by side above it": the
--     pair share our COLUMN (they overlap us in x, not in y). A downward swipe
--     lowers us and the window above extends. (measured: P 1588x468 ->
--     791x468 in the bottom-right cell, the top-left window 791x469 ->
--     791x943, the other untouched)
--
-- Asking only for the row-band finds nothing in the second layout and only for
-- the column-band finds nothing in the first, so the press refused half the
-- time. The union is what "there is something to press into" actually means.
--
-- NOTE the grower below only chooses which window gets NAMED in the trace
-- line. The behaviour itself comes from the single `move` along the swipe
-- direction; the tiler decides what actually grows. So an imprecise pick
-- costs a slightly wrong log line, never a wrong layout.
local function swipeBand(me, wins, direction)
    local mates = {}
    for _, o in ipairs(wins) do
        if o.address ~= me.address
            and (rectsOverlap(o, me, "y") > 0 or rectsOverlap(o, me, "x") > 0) then
            mates[#mates + 1] = o
        end
    end
    table.sort(mates, function(a, b)
        if a.at.y ~= b.at.y then return a.at.y < b.at.y end
        return a.at.x < b.at.x
    end)
    return mates
end

-- swiping right on the long window grows the window ABOVE-LEFT of it, and
-- swiping left grows the one ABOVE-RIGHT. The pressed window keeps its own
-- corner and just gives up the width; nothing is exchanged.
--
-- The vertical pair is the same rule stood on end, and was measured the same
-- way on a lone full-height window beside a two-window stack:
--
--   swipe UP   -> the window BELOW grows across the band; the pressed window
--                 keeps the top and gives up a cell.  (measured: P 791x988 ->
--                 791x491 staying at 6,6; the window below 791x491 ->
--                 1588x491; the one above untouched)
--
--   swipe DOWN -> the window ABOVE grows across the band, and the pressed
--                 window is LOWERED to the bottom row.  (measured: P 6,6
--                 791x988 -> 6,503 791x491; the window above 791x491 ->
--                 1588x491; the one below untouched)
--
-- So the grower is the window on the FAR SIDE of the swipe, chosen by extreme
-- position along the swipe axis, not by distance. Returns nil when the band is
-- empty, which is the honest "there is nothing to grow" answer.
local function growerFor(me, mates, direction)
    if #mates == 0 then return nil end
    local vertical = (direction == "up" or direction == "down")
    local best = nil
    for _, o in ipairs(mates) do
        if best == nil then
            best = o
        elseif vertical then
            -- far side of an UP swipe is DOWN, so take the lowest window;
            -- far side of a DOWN swipe is UP, so take the highest.
            if direction == "up" then
                if o.at.y > best.at.y then best = o end
            else
                if o.at.y < best.at.y then best = o end
            end
        elseif direction == "right" then
            -- the far side of a rightward swipe is the LEFT: take left-most
            if o.at.x < best.at.x then best = o end
        else
            -- the far side of a leftward swipe is the RIGHT: take right-most
            if o.at.x > best.at.x then best = o end
        end
    end
    return best
end

-- THE PRESS. Two ways to answer a swipe into a border, and the FIRST one is
-- the one that actually produces the grid that was asked for.
--
-- 1. SIDEWAYS PRESS ON A FULL-WIDTH WINDOW (the reported case). Two windows
--    side by side on top, one long window across the bottom; swipe left or
--    right on the long one.
--
--    WHY THIS IS NOT A RESIZE, MEASURED: a window spanning the full width has
--    no sibling in its own row, and Dwindle pays a resize out of that sibling.
--    Asking it for half its width is therefore SILENTLY DISCARDED -- verified
--    for both the plain form and the "exact" form, at 791 out of 1588. Only
--    height moves on such a window. So the old resize path could not have
--    worked here no matter how it was written.
--
--    WHY THIS IS NOT A MOVE, MEASURED: `window.move` does not slide a window
--    out of the way, it EXCHANGES two windows. Dragging the long one sideways
--    swapped it with a neighbour, which is the "you keep swapping browsers"
--    complaint.
--
--    WHAT WORKS, MEASURED FROM A VERIFIED-CLEAN START (3 windows, two on top,
--    one full width below; swipe right):
--
--        before   F 6,51 791x469    D 803,51 791x469    P 6,526 1588x468
--        after    F 6,51 791x943    D 803,51 791x469    P 803,526 791x468
--
--    F grew in place to full height. D was not touched AT ALL -- same origin,
--    same size. P kept its bottom row and gave up exactly the width of one
--    cell. Nothing was exchanged: no two apps changed places, which is the
--    whole point. Swipe left is the mirror and was measured the same way:
--    the top-RIGHT window grows to 791x943, the top-left is untouched, and P
--    becomes the bottom-left cell.
--
--    So the gesture moves the PRESSED window one cell along the swipe, and the
--    window on the FAR side of the swipe is the one that grows into the space.
--    That is the opposite of what `move` did, and it is what was asked for.
--
-- 2. HALVE, for the vertical presses and for the single-column layouts. There
--    the long axis IS traded, so halving works.
-- ── Safe directional window move ───────────────────────────────────────
-- Hyprland's movewindow-direction dispatcher falls through to the monitor in
-- that direction when there is no window to exchange with on the current
-- workspace. The pointer-edge strips are monitors on both sides of the panel,
-- so that fall-through sent windows onto HEADLESS-R/L (workspace 6/5,
-- width -6) where they looked gone. Refuse a move that would cross into a
-- headless strip at the workspace edge, and verify after any accepted move
-- that the window stayed on its workspace (rescuing it if it did not).
local DIR_FULL = { l = "left", r = "right", u = "up", d = "down" }

local function windowMonitor(me)
    local wsid = me and me.workspace and me.workspace.id
    if not wsid then return nil end
    local okm, mons = pcall(hl.get_monitors)
    if not okm or type(mons) ~= "table" then return nil end
    for _, m in ipairs(mons) do
        if not isHeadlessMon(monitorName(m)) then
            local okw, ws = pcall(function() return m.active_workspace end)
            if okw and ws and ws.id == wsid then return m end
        end
    end
    return nil
end

local function headlessMonitorInDirection(me, direction)
    local base = windowMonitor(me)
    if not base then return false end
    local bsc = tonumber(base.scale) or 1
    if bsc <= 0 then bsc = 1 end
    local bx = tonumber(base.x) or 0
    local by = tonumber(base.y) or 0
    local bx2 = bx + (tonumber(base.width) or 0) / bsc
    local by2 = by + (tonumber(base.height) or 0) / bsc
    local okm, mons = pcall(hl.get_monitors)
    if not okm or type(mons) ~= "table" then return false end
    for _, m in ipairs(mons) do
        if isHeadlessMon(monitorName(m)) then
            local sc = tonumber(m.scale) or 1
            if sc <= 0 then sc = 1 end
            local mx = tonumber(m.x) or 0
            local my = tonumber(m.y) or 0
            local mx2 = mx + (tonumber(m.width) or 0) / sc
            local my2 = my + (tonumber(m.height) or 0) / sc
            -- Only a monitor actually PAST that edge counts.  The headless
            -- strips sit beside this display, and share its vertical span;
            -- comparing centres alone made every DOWN/UP move look like it
            -- would leave for a headless strip.
            if direction == "left" and mx2 <= bx + 1 then return true end
            if direction == "right" and mx >= bx2 - 1 then return true end
            if direction == "up" and my2 <= by + 1 then return true end
            if direction == "down" and my >= by2 - 1 then return true end
        end
    end
    return false
end

local function atMonitorEdge(me, direction)
    local m = windowMonitor(me)
    if not m then return false end
    local sc = tonumber(m.scale) or 1
    if sc <= 0 then sc = 1 end
    local mx = tonumber(m.x) or 0
    local my = tonumber(m.y) or 0
    local lw = (tonumber(m.width) or 0) / sc
    local lh = (tonumber(m.height) or 0) / sc
    local tol = 12 -- gaps_out (5) + border + rounding
    -- The top edge sits below the bar's reserved strip (about 50px), so the
    -- "up" edge check needs that room included.
    local topTol = 70
    if direction == "left" then return me.at.x <= mx + tol end
    if direction == "right" then return me.at.x + me.size.x >= mx + lw - tol end
    if direction == "up" then return me.at.y <= my + topTol end
    if direction == "down" then return me.at.y + me.size.y >= my + lh - tol end
    return false
end

local function safeMoveDirection(me, direction)
    local addr = me and me.address
    local wsid = me and me.workspace and me.workspace.id
    if not addr or not wsid then return false end
    direction = DIR_FULL[direction] or direction
    if headlessMonitorInDirection(me, direction) and atMonitorEdge(me, direction) then
        tracef("  move %s refused: would leave for a headless strip", direction)
        return false
    end
    hl.dispatch(hl.dsp.focus({ window = me }))
    hl.dispatch(hl.dsp.window.move({ direction = direction }))
    hl.timer(function()
        local cur = hl.get_window("address:" .. addr)
        if not cur then return end
        local wid = cur.workspace and cur.workspace.id
        if wid and wid ~= wsid then
            local hidden = headlessWorkspaceIds()
            if hidden[wid] then
                tracef("  rescued %s from hidden workspace %d -> %d",
                    tostring(cur.class), wid, wsid)
                hl.dispatch(hl.dsp.window.move({ workspace = wsid, follow = false, window = cur }))
                hl.timer(function() refocus(addr) end, { timeout = 60, type = "oneshot" })
            end
        end
    end, { timeout = 60, type = "oneshot" })
    return true
end

-- Exposed for keybinds (custom/keybinds.lua) so SUPER+SHIFT+arrows use the
-- same headless-strip guard.
function MOVE_FOCUSED_DIRECTION(direction)
    local me = hl.get_active_window()
    if not me then return end
    safeMoveDirection(me, direction)
end

-- Last-resort watchdog: anything at all that somehow lands on a HEADLESS
-- monitor's workspace is moved back to the visible desktop within 200 ms.
-- Covers keybinds, scripts and any future dispatch path, not only the swipes.
local rescueSeen = {}
local function rescueHeadlessWindows()
    local hidden = headlessWorkspaceIds()
    local real = visibleWorkspaceId()
    if not real then return end
    local okw, wins = pcall(hl.get_windows)
    if not okw or type(wins) ~= "table" then return end
    for _, w in ipairs(wins) do
        local wid = w.workspace and w.workspace.id
        if wid and hidden[wid] and w.mapped ~= false and w.address then
            local now = os.time()
            if not rescueSeen[w.address] or now - rescueSeen[w.address] > 2 then
                rescueSeen[w.address] = now
                tracef("rescue: moving %s from hidden workspace %d -> %d",
                    tostring(w.class), wid, real)
                hl.dispatch(hl.dsp.window.move({ workspace = real, follow = false, window = w }))
            end
        end
    end
end
-- A slow safety-net sweep instead of a 5 Hz one: the normal paths already
-- correct hidden-workspace moves directly, so polling every 1.5 s is plenty
-- and keeps this off the per-frame path on the iGPU.
hl.timer(function()
    local ok, err = pcall(rescueHeadlessWindows)
    if not ok then trace("rescue failed: " .. tostring(err)) end
end, { timeout = 1500, type = "repeat" })

-- THE BLOCK DROP. A window that spans the monitor width (one app across the
-- bottom or top, with two windows beside each other on the other side) cannot
-- be PRESSED: `window.move` has no window to trade with along the swipe, so it
-- hands the block to the pointer-edge strip on that side, and the guard in
-- safeMoveDirection rightly refuses that. The swipe still means something:
-- it opens ONE HALF of the block's row, and the window above that open half
-- is the one that drops into it.
--
-- REQUESTED (2026-12-19, with a screenshot): Discord across the bottom,
-- Thunderbird and WhatsApp above it; swiping Discord left or right must drop
-- the window above the space that opens down into it.
--
-- Which half opens is the half the swipe points AWAY from: a left swipe moves
-- the block toward the left, so the right half is the open one. The swap then
-- puts that half's upper neighbour in the block's row (it DROPS DOWN) and the
-- swiped window in the slot it left behind. A plain swap, so the layout stays
-- a layout: no window leaves its workspace and nothing is left floating.
local function blockDropPartner(me, wins, direction)
    if direction ~= "left" and direction ~= "right" then return nil end
    local m = windowMonitor(me)
    if not m then return nil end
    local sc = tonumber(m.scale) or 1
    if sc <= 0 then sc = 1 end
    local monW = (tonumber(m.width) or 0) / sc
    if monW <= 0 or me.size.x < monW * 0.85 then return nil end
    local mcx = me.at.x + me.size.x / 2
    local sideTol = me.size.x * 0.10
    local best, bestGap = nil, nil
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local ocx = o.at.x + o.size.x / 2
            -- The open half is the one opposite the swipe.
            local onOpenSide
            if direction == "left" then
                onOpenSide = ocx > mcx + sideTol
            else
                onOpenSide = ocx < mcx - sideTol
            end
            if onOpenSide then
                -- Directly against the block's row, above or below it.
                local gapAbove = me.at.y - (o.at.y + o.size.y)
                local gapBelow = o.at.y - (me.at.y + me.size.y)
                local gap = math.max(gapAbove, gapBelow)
                if gap >= -GAP_TOL and gap <= GAP_TOL then
                    if best == nil or gap < bestGap then
                        best, bestGap = o, gap
                    end
                end
            end
        end
    end
    return best
end

-- A full-width window on TOP of two side-by-side windows, OR a full-width
-- window along the BOTTOM of two side-by-side windows: swiping it left or
-- right opens the opposite half of the other row, and the window on that
-- side rises (top block) or drops (bottom block) to fill the freed column.
--
-- REQUESTED (2026-12-20, with a screenshot): swiping the top block LEFT must
-- let the bottom-right window go UP -- top shrinks to top-left, bottom-left
-- stays, bottom-right becomes full-height right. Swiping RIGHT is the mirror.
-- The bottom full-width block is the mirror image: swiping it LEFT shrinks it
-- to bottom-left while top-right drops down full-height on the right; swiping
-- RIGHT shrinks it to bottom-right while top-left drops down full-height left.
--
-- Measured on this build (3-window layouts):
--   top V(top, H(left, right)):
--     swipe LEFT  -> H(V(top, left), right)
--     swipe RIGHT -> H(left, V(top, right))
--   bottom V(H(left, right), bottom):
--     swipe LEFT  -> H(V(left, bottom), right)
--     swipe RIGHT -> H(left, V(right, bottom))
-- A BLOCK WITH A ROW OF THREE on the other side (2026-12-29: four kitty
-- windows -- three across the top, one full width along the bottom -- where
-- a sideways swipe on the block used to swap it with a window instead of
-- making space). Same rule as the 3-window block above: the block gives up
-- the half it swiped toward, the window of the row on the OPEN side becomes
-- the full-height column there, and the other two stay in the row above (or
-- below) the shrunk block. Nothing is exchanged.
--
--   block across the BOTTOM, row of three above it (l1, l2, l3):
--     swipe LEFT  -> H(V(H(l1, l2), block), l3)   l3 takes the right column
--     swipe RIGHT -> H(l1, V(H(l2, l3), block))   l1 takes the left column
--   block across the TOP, row of three below it: the mirror image.
--
-- The row of three is two possible Dwindle trees and each has its own
-- sequence of split messages (found with the layout simulator, then tried on
-- the compositor):
--   A: H(l1, H(l2, l3))  the leftmost window is the wide one
--   C: H(H(l1, l2), l3)  the rightmost window is the wide one
-- Which end is wider says which tree the row currently is. Returns false
-- for any other shape, so the caller falls back the way it did before.
local function blockRowThreeRotate(me, wins, direction)
    if direction ~= "left" and direction ~= "right" then return false end
    if #wins ~= 4 then return false end
    local m = windowMonitor(me)
    if not m then return false end
    local sc = tonumber(m.scale) or 1
    if sc <= 0 then sc = 1 end
    local monW = (tonumber(m.width) or 0) / sc
    if monW <= 0 or me.size.x < monW * 0.85 then return false end

    -- The other three must all sit in the one row against the block, sharing
    -- its height, and together span the block's whole width.
    local row = {}
    local seenAbove, seenBelow = false, false
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            if not o.at or not o.size then return false end
            local gapBelow = o.at.y - (me.at.y + me.size.y)
            local gapAbove = me.at.y - (o.at.y + o.size.y)
            if gapBelow >= -GAP_TOL and gapBelow <= GAP_TOL then
                seenBelow = true
            elseif gapAbove >= -GAP_TOL and gapAbove <= GAP_TOL then
                seenAbove = true
            else
                return false
            end
            row[#row + 1] = o
        end
    end
    if seenAbove and seenBelow then return false end
    local below = seenBelow
    table.sort(row, function(a, b) return a.at.x < b.at.x end)
    local l1, l2, l3 = row[1], row[2], row[3]
    for _, o in ipairs(row) do
        if math.abs(o.at.y - l1.at.y) > GAP_TOL
            or math.abs(o.size.y - l1.size.y) > GAP_TOL then
            return false
        end
    end
    if math.abs(l1.at.x - me.at.x) > GAP_TOL then return false end
    if math.abs((l3.at.x + l3.size.x) - (me.at.x + me.size.x)) > GAP_TOL then return false end
    if l2.at.x - (l1.at.x + l1.size.x) > GAP_TOL * 2 then return false end
    if l3.at.x - (l2.at.x + l2.size.x) > GAP_TOL * 2 then return false end

    local isA = math.abs(l1.size.x - (l2.size.x + l3.size.x))
        <= math.abs(l3.size.x - (l1.size.x + l2.size.x))
    local S = {
        ["botA-left"]  = { { "tog", l1 }, { "swap", l1 }, { "mtr", l1 }, { "tog", l1 }, { "swap", l2 }, { "mtr", l3 } },
        ["botA-right"] = { { "tog", l1 }, { "swap", l1 }, { "mtr", l1 }, { "tog", l1 } },
        ["botC-left"]  = { { "tog", l3 }, { "mtru", l3 }, { "tog", l3 } },
        ["botC-right"] = { { "swap", l1 }, { "mtr", l1 }, { "tog", l1 }, { "tog", l3 }, { "wt", l3, me } },
        ["topA-left"]  = { { "tog", l1 }, { "mtr", l1 }, { "tog", l1 }, { "swap", l2 }, { "mtru", l3 } },
        ["topA-right"] = { { "tog", l1 }, { "mtru", l1 }, { "tog", l1 } },
        ["topC-left"]  = { { "tog", l3 }, { "swap", l3 }, { "mtr", l3 }, { "tog", l3 } },
        ["topC-right"] = { { "swap", l1 }, { "mtru", l1 }, { "tog", l1 }, { "tog", l3 }, { "swap", l3 }, { "wt", l3, me } },
    }
    -- `below` is true when the row hangs BELOW the block, so the block is the
    -- TOP one; the table's "top" sequences are the ones for that.
    local seq = S[(below and "top" or "bot") .. (isA and "A" or "C") .. "-" .. direction]
    if not seq then return false end
    local function focus(w) hl.dispatch(hl.dsp.focus({ window = w })) end
    local function lay(cmd) pcall(function() hl.dispatch(hl.dsp.layout(cmd)) end) end
    for _, op in ipairs(seq) do
        local kind, a, b = op[1], op[2], op[3]
        if kind == "tog" then focus(a); lay("togglesplit")
        elseif kind == "swap" then focus(a); lay("swapsplit")
        elseif kind == "mtr" then focus(a); lay("movetoroot")
        elseif kind == "mtru" then lay("movetoroot address:" .. tostring(a.address) .. " unstable")
        elseif kind == "wt" then focus(a); hl.dispatch(hl.dsp.window.swap({ target = b }))
        end
    end
    tracef("  press %s: 3-window row block, %s takes the %s column, block shrinks %s",
        direction, tostring(direction == "left" and l3.class or l1.class),
        direction == "left" and "right" or "left", direction)
    hl.timer(function() refocus(me.address) end, { timeout = 120, type = "oneshot" })
    return true
end

-- The tree is rotated with Dwindle's own split messages, all in one frame.
-- Returns false when the layout is not exactly that 3-window shape, so the
-- caller falls through to the old blockDropPartner behaviour.
local function blockRotateSwipe(me, wins, direction)
    if direction ~= "left" and direction ~= "right" then return false end
    if #wins == 4 then return blockRowThreeRotate(me, wins, direction) end
    if #wins ~= 3 then return false end
    local m = windowMonitor(me)
    if not m then return false end
    local sc = tonumber(m.scale) or 1
    if sc <= 0 then sc = 1 end
    local monW = (tonumber(m.width) or 0) / sc
    if monW <= 0 or me.size.x < monW * 0.85 then return false end

    local above, below = {}, {}
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local gapBelow = o.at.y - (me.at.y + me.size.y)
            local gapAbove = me.at.y - (o.at.y + o.size.y)
            if gapBelow >= -GAP_TOL and gapBelow <= GAP_TOL then
                below[#below + 1] = o
            elseif gapAbove >= -GAP_TOL and gapAbove <= GAP_TOL then
                above[#above + 1] = o
            else
                return false
            end
        end
    end
    local isTop, left, right
    if #below == 2 and #above == 0 then
        isTop = true
        left, right = below[1], below[2]
    elseif #above == 2 and #below == 0 then
        isTop = false
        left, right = above[1], above[2]
    else
        return false
    end
    if left.at.x > right.at.x then left, right = right, left end
    if math.abs(left.at.y - right.at.y) > GAP_TOL then return false end
    if left.size.x > monW * 0.7 or right.size.x > monW * 0.7 then return false end
    local mcx = me.at.x + me.size.x / 2
    if left.at.x + left.size.x > mcx + GAP_TOL then return false end
    if right.at.x < mcx - GAP_TOL then return false end

    local function lay(cmd) hl.dispatch(hl.dsp.layout(cmd)) end
    local function focus(w) hl.dispatch(hl.dsp.focus({ window = w })) end
    if isTop then
        focus(me)
        if direction == "left" then
            lay("togglesplit")
            lay("swapsplit")
            focus(left)
            lay("togglesplit")
            lay("swapsplit")
            focus(right)
            hl.dispatch(hl.dsp.window.swap({ target = me }))
        else
            lay("togglesplit")
            focus(left)
            lay("togglesplit")
            focus(me)
            hl.dispatch(hl.dsp.window.swap({ target = left }))
        end
    else
        if direction == "left" then
            focus(left)
            lay("togglesplit")
            focus(me)
            lay("togglesplit")
            focus(right)
            hl.dispatch(hl.dsp.window.swap({ target = me }))
        else
            focus(left)
            lay("togglesplit")
            lay("swapsplit")
            focus(me)
            lay("togglesplit")
            lay("swapsplit")
            focus(me)
            hl.dispatch(hl.dsp.window.swap({ target = left }))
        end
    end
    local riser = direction == "left" and right or left
    tracef("  press %s: rotated %s block, %s %s to full height",
        direction, isTop and "top" or "bottom", tostring(riser.class),
        isTop and "rises" or "drops")
    hl.timer(function() refocus(me.address) end, { timeout = 120, type = "oneshot" })
    return true
end

local function pressBand(me, partner, wins, direction)
    local addr = me.address
    -- spanAxis answers one question: is this window still spanning more than
    -- one cell on either axis? If not, there is nothing to snap to.
    local axis = spanAxis(me, wins)
    if not axis then
        trace("  press refused: already one cell, the grid has nothing finer")
        return false
    end

    -- 1. A swipe in any of the four directions. ONE rule, measured in both
    --    orientations: move OURSELVES along the swipe and the window on the
    --    FAR side of it is the one that grows. Nothing is exchanged.
    --
    --    The band is every window that shares a line with us, above/below or
    --    beside -- see swipeBand. The old lookup only ever looked at ONE of
    --    those two, which is why the press did nothing on the screenshot
    --    layout and why the vertical case needed a second, different path.
    --
    --    The vertical case used to move a window SIDEWAYS across the column
    --    boundary, which is what made an upward swipe change the two stacked
    --    windows' places, and made a downward swipe move the far bottom
    --    window instead of lowering us. Both are gone; up and down are now
    --    simply the vertical form of the
    --    same rule.
    local mates = swipeBand(me, wins, direction)
    local grower = growerFor(me, mates, direction)
    if grower then
        trace(string.format(
            "  press %s: %s gives up one cell %s, %s grows to two",
            direction, tostring(me.class), direction, tostring(grower.class)))
        -- Move OURSELVES one cell along the swipe. The tiler re-cuts the band
        -- so the far neighbour doubles; no two windows change places.
        -- safeMoveDirection keeps a press at the wall from handing the window
        -- to the hidden pointer-edge strip next to the panel.
        if not safeMoveDirection(me, direction) then
            -- A top block with two windows under it rotates: the bottom window
            -- on the open side rises to full height and the block shrinks to
            -- the other top corner (see blockRotateSwipe above).
            if blockRotateSwipe(me, wins, direction) then
                return true
            end
            -- A BLOCK across the bottom has no window to trade with
            -- along the swipe, so the move is refused before it can send the
            -- window to the pointer-edge strip. Drop the window above the
            -- half that opens into the block's row instead (see
            -- blockDropPartner above).
            local drop = blockDropPartner(me, wins, direction)
            if drop and swapWith(addr, drop.address) then
                tracef("  press %s: block, %s drops into the open half",
                    direction, tostring(drop.class))
                hl.timer(function() refocus(addr) end, { timeout = 120, type = "oneshot" })
                return true
            end
            trace("  press refused: the move would cross onto a headless strip")
            return false
        end
        hl.timer(function() refocus(addr) end, { timeout = 120, type = "oneshot" })
        return true
    end
    trace("  press refused: no window in the band on the far side to grow")
    return false
end

-- The press, and the retract it falls back to ═══════════════════════
--
-- `retractDeadEnd` is the dead-end branch: a bounded give along one axis,
-- paid for by our own window or by the neighbour on the far side. Two
-- resizes inside an existing tree, no re-cutting -- which is exactly why it
-- is all this tiler allows (see the measurement at the call site).
local function retractDeadEnd(me, across, direction, wins)
    local addr = me.address
    local selfAxis = RETRACT_ON_SELF[direction]
    local otherAxis = RETRACT_ON_OTHER[direction]
    if selfAxis then
        local give = retractAllowance(me, across, wins, selfAxis)
        if give < RETRACT_MIN then
            trace("  retract refused: no room to give")
            return false
        end
        tracef("  retract self %s by %d", selfAxis, give)
        if selfAxis == "x" then
            resizeTo(addr, me.size.x - give, me.size.y)
        else
            resizeTo(addr, me.size.x, me.size.y - give)
        end
    else
        local give = retractAllowance(me, across, wins, otherAxis)
        if give < RETRACT_MIN then
            trace("  retract refused: no room to give")
            return false
        end
        tracef("  retract other %s by %d", otherAxis, give)
        if otherAxis == "x" then
            resizeTo(across.address, across.size.x + give, across.size.y)
        else
            resizeTo(across.address, across.size.x, across.size.y + give)
        end
    end
    hl.timer(function() refocus(addr) end, { timeout = 90, type = "oneshot" })
    return true
end

-- Shove the focused window against the wall it was swiped at.
--
-- Everything about the geometry is read AFTER the move, from fresh window
-- objects, because the ones captured before it describe a layout that no
-- longer exists -- and the partner is found in the NEW layout too, where it
-- is the window the press displaced rather than the one that happened to be
-- on the far side beforehand.
-- Re-focus a window by ADDRESS. The object captured before a move goes stale
-- once the tiler re-tiles (a `focus` carrying it is then silently dropped,
-- which is how a swipe used to end up leaving focus on some other window).
--
-- BARE `function`, NOT `local function`, and the comment that used to say the
-- opposite here was itself the bug: only a bare `function` assigns to the
-- forward declaration above. `local function` shadows it and leaves every call
-- site resolving to nil. See the note on that declaration.
function refocus(addr)
    local w = hl.get_window("address:" .. addr)
    if w then hl.dispatch(hl.dsp.focus({ window = w })) end
end

-- ── The three-finger field swipe: TRADE the layout, never just the focus ──
--
-- REQUESTED (2026-09-29). This used to SWAP focus with the window in the
-- swiped direction and move nothing, and because focusing warps the pointer
-- (follow_mouse), the only thing a three-finger swipe visibly did was drag
-- the cursor onto the other window. The rule now:
--
--   1. THERE IS A WINDOW OVER THERE -> the focused window TRADES PLACES with
--      it. The two slots are exchanged, so the apps change position AND size,
--      which is what rearranging a desktop is supposed to mean. The trade is
--      done with `swap`, not `move`: `move` rewrites the tiler tree and in an
--      uneven layout (a narrow stack beside a full-height window) it punches
--      holes in it -- the very "weirdly created space" the user is trying to
--      swipe away, and impossible to swipe back out of.
--
--   2. NOTHING OVER THERE (upward from the top window, say) -> the focused
--      window is PRESSED against the wall it was swiped at: the tiler tree is
--      re-cut so it ends up flush against that edge and the windows beside it
--      are shoved out of the way, and the arrangement changes with it. Two
--      side-by-side windows and a swipe down become one above the other. When
--      the move does not land, this falls back to the older behaviour -- give
--      up a bounded slice of one axis to the neighbour on the far side --
--      which never changes the arrangement. Focus comes back to the window
--      the user was looking at either way.
--
--   3. Two windows of the SAME size (the two halves of one narrow column) ->
--      trading them would move the apps without changing a single number, so
--      the swipe hands room to the one that was swiped at instead. This is the
--      case that used to read as "the swipe does nothing".
--
--   4. The focused window is a SLIVER (< MIN_SIDE) -> the swipe repairs it
--      instead of rearranging anything, because a window the tiler has wedged
--      ignores every size request (see reseat) and is unrecoverable by
--      resizing, retracting or swapping.
--
-- No branch can leave a sliver behind: every size asked for is floored at
-- MIN_SIDE_W/MIN_SIDE_H, and room is only ever taken from windows that have
-- more than the floor to spare (see retractAllowance).
--
-- The pointer is held still across all of them (see cursorHold).
-- Forward declaration, and it has to sit HERE rather than beside the real
-- definition. The real one needs DIALOG_CLASSES and lives ~1700 lines below,
-- but promotePopup, FIELD_SWIPE and anchoredTransition are all ABOVE it and
-- all call it. A `local function` is only visible from its definition
-- onwards, so without this declaration their calls resolve to a GLOBAL
-- `isDialogClass` -- nil -- and raise "attempt to call a nil value" inside a
-- gesture handler, where nothing surfaces it: the swipe simply stops
-- working. `luac -p` does not catch this, because it is correct Lua; only
-- the ordering is wrong.
local isDialogClass

-- Forward declaration for the same reason, and it sits here for the same
-- reason. The gesture handlers that call it are just below; its body needs
-- setFloat (further down) and isDialogClass (much further down still).
local attachFocusedFloat

-- Forward declaration for the THIRD time this file needs one, and for the
-- same underlying reason: FIELD_SWIPE (just below) has to be able to say "this
-- swipe did nothing", and the only thing that can make a window visibly
-- refuse is defined next to the dead-edge pulse, ~400 lines further down.
local bumpRefusal

-- TWO MORE, found the same way, both on the three-finger path, both live.
--
-- promotePopup sits just below and calls findWindow and setFloat, whose
-- definitions are ~900 and ~950 lines further down (they live with the
-- float/fullscreen helpers). Nothing declared them early, so both calls
-- resolved to GLOBALS -- nil -- and threw the moment a three-finger swipe
-- landed on a floating window:
--
--   custom/general.lua:1459: attempt to call a nil value (global 'findWindow')
--
-- That is the three-finger error that came back after it was believed fixed.
-- The throw happens inside FIELD_SWIPE's pcall, so the swipe is reported as
-- failed and the attach gesture never runs -- the symptom is "three-finger
-- swipes do nothing and an error banner appears", which is what was reported.
local findWindow
local setFloat

-- ═══ Promoting a popup: "I want to KEEP this one" ═══════════════════════
--
-- A popup is a temporary thing by definition -- it floats because it
-- arrived, does one job and goes away. But two actions say the opposite:
-- you swiped it somewhere with the window, or you gave it the whole screen
-- and took it back. Both are ways of treating a window as a real one, and
-- both should leave it as one.
--
-- So this is the promotion rule, in one line: a floating window that the
-- user deliberately MOVES or FULLSCREENS becomes attached. Until then it
-- stays a popup. Nothing about the popup decision itself changes -- a
-- captcha that nobody touches still floats and still closes.
--
-- Dialogs are exempt, and must be. A file chooser, a polkit agent, an
-- "are you sure" -- these float BECAUSE they are dialogs, and a dialog that
-- the user fullscreened or swiped is still a dialog; tiling it would drop a
-- system prompt into the layout with no way back. The exemption is checked
-- BEFORE any float dispatch, so the worst case is that a promoted window
-- keeps floating, which is today's behaviour.
local function promotePopup(addr)
    local w = findWindow(addr)
    if not w or not w.floating then return false end
    if isDialogClass(w.class or w.initialClass) then return false end
    -- setFloat focuses the window first and only reports success once it
    -- has read the window back, so a lost dispatch is not believed.
    return setFloat(addr, false)
end


-- Edge shrink: swiping outward when there is no window in that direction
-- shrinks the focused window along that axis to half its current span,
-- keeping the monitor edge it swiped toward. The tiler redistributes the
-- freed space (or grows the left/top partner so the focused window's near
-- edge moves in).

local function sameLinePartner(me, wins, direction)
    local horizontal = direction == "left" or direction == "right"
    local forwardWanted = direction == "right" or direction == "down"
    local best, bestScore = nil, nil
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local overlap
            if horizontal then
                overlap = math.min(me.at.y + me.size.y, o.at.y + o.size.y)
                    - math.max(me.at.y, o.at.y)
            else
                overlap = math.min(me.at.x + me.size.x, o.at.x + o.size.x)
                    - math.max(me.at.x, o.at.x)
            end
            if overlap > 20 then
                local forward, dist
                if horizontal then
                    forward = o.at.x > me.at.x
                    dist = math.abs((o.at.x + o.size.x / 2)
                        - (me.at.x + me.size.x / 2))
                else
                    forward = o.at.y > me.at.y
                    dist = math.abs((o.at.y + o.size.y / 2)
                        - (me.at.y + me.size.y / 2))
                end
                local inDirection = (forward == forwardWanted)
                local score = dist + (inDirection and -100000 or 0)
                if best == nil or score < bestScore then
                    best, bestScore = o, score
                end
            end
        end
    end
    return best
end

-- Snap an edge shrink to a split line in a neighbouring row.  The resized
-- lab layout has the top row at 33/67 and the bottom row at 50/50: swiping
-- the right window outwards (#78) stops at the 50% line below it, and
-- swiping the left window outwards (#81) stops at the 33% line above it.
-- Only lines strictly between the old edge and the half-size proposal are
-- candidates, so an ordinary 50/50 grid still halves normally.
-- Snap an edge shrink to a split line in a neighbouring row/column, or to
-- the middle of the layout.  The resized lab layout has the top row at
-- 33/67 and the bottom row at 50/50: swiping the right window outwards
-- (#78) stops at the 50% line below it, and swiping the left window
-- outwards (#81) stops at the 33% line above it.  The middle is always a
-- candidate so a split that was pushed past half can always be resized
-- back to 50/50.  Only lines strictly between the old edge and the
-- half-size proposal are candidates, so an ordinary 50/50 grid still
-- halves normally.
local function alignedEdgeDim(me, wins, direction, newDim, m, floorDim)
    local horizontal = direction == "left" or direction == "right"
    if not m then return newDim end
    local sc = tonumber(m.scale) or 1
    if sc <= 0 then sc = 1 end
    local tol = GAP_TOL
    local curEdge, proposed
    if direction == "left" then
        curEdge = me.at.x + me.size.x
        proposed = me.at.x + newDim
    elseif direction == "right" then
        curEdge = me.at.x
        proposed = me.at.x + me.size.x - newDim
    elseif direction == "up" then
        curEdge = me.at.y + me.size.y
        proposed = me.at.y + newDim
    else -- down
        curEdge = me.at.y
        proposed = me.at.y + me.size.y - newDim
    end
    local lo, hi = math.min(curEdge, proposed), math.max(curEdge, proposed)
    local startBound, endBound
    if horizontal then
        startBound = tonumber(m.x) or 0
        endBound = startBound + (tonumber(m.width) or 0) / sc
    else
        startBound = tonumber(m.y) or 0
        endBound = startBound + (tonumber(m.height) or 0) / sc
    end
    local lines = {}
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local crossOverlap
            if horizontal then
                crossOverlap = math.min(me.at.y + me.size.y, o.at.y + o.size.y)
                    - math.max(me.at.y, o.at.y)
            else
                crossOverlap = math.min(me.at.x + me.size.x, o.at.x + o.size.x)
                    - math.max(me.at.x, o.at.x)
            end
            if crossOverlap <= tol then
                local edges
                if horizontal then
                    edges = { o.at.x, o.at.x + o.size.x }
                else
                    edges = { o.at.y, o.at.y + o.size.y }
                end
                for _, x in ipairs(edges) do
                    if x > startBound + tol and x < endBound - tol then
                        lines[#lines + 1] = x
                    end
                end
            end
        end
    end
    -- Exact middle of the screen (the monitor bounds, not the bounding box of
    -- the windows): lets a window grown past half shrink back to the 50/50
    -- split and keeps that snap point at the true screen centre even when the
    -- top bar or gaps shift the layout's own midpoint.
    if endBound > startBound then
        lines[#lines + 1] = (startBound + endBound) / 2
    end
    if #lines == 0 then return newDim end
    table.sort(lines)
    local clusters = {}
    for _, x in ipairs(lines) do
        local c = clusters[#clusters]
        if c and x - c.last <= tol then
            c.sum = c.sum + x
            c.n = c.n + 1
            c.last = x
        else
            clusters[#clusters + 1] = { sum = x, n = 1, last = x }
        end
    end
    local best = nil
    for _, c in ipairs(clusters) do
        local line = c.sum / c.n
        if line > lo + 2 and line < hi - 2 then
            if not best or math.abs(line - proposed) < math.abs(best - proposed) then
                best = line
            end
        end
    end
    if not best then return newDim end
    local result
    if direction == "left" then
        result = best - me.at.x
    elseif direction == "right" then
        result = me.at.x + me.size.x - best
    elseif direction == "up" then
        result = best - me.at.y
    else
        result = me.at.y + me.size.y - best
    end
    local mineDim = horizontal and me.size.x or me.size.y
    if result < floorDim or result >= mineDim then
        return newDim
    end
    return math.floor(result)
end

-- Two windows stacked in one column: swiping left or right reshapes the
-- pair into vertical side-by-side columns instead of resizing. `me` is the
-- swiped window; its partner is directly above or below it, shares its
-- width, and no third window shares that column. That keeps the reshape
-- limited to a clean pair and leaves multi-window columns to the old rules.
local function stackedColumnPartner(me, wins, direction)
    if direction ~= "left" and direction ~= "right" then return nil end
    if me.size.x <= me.size.y * 1.2 then return nil end
    if me.size.x < MIN_SIDE_W * 2 then return nil end
    local partner = nil
    local inColumn = 0
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local xov = math.min(me.at.x + me.size.x, o.at.x + o.size.x)
                - math.max(me.at.x, o.at.x)
            if xov >= me.size.x * 0.8 then
                inColumn = inColumn + 1
                local gapAbove = me.at.y - (o.at.y + o.size.y)
                local gapBelow = o.at.y - (me.at.y + me.size.y)
                local above = gapAbove >= -GAP_TOL and gapAbove <= GAP_TOL
                local below = gapBelow >= -GAP_TOL and gapBelow <= GAP_TOL
                if (above or below) and math.abs(o.size.x - me.size.x) <= 24 then
                    if not partner or above then partner = o end
                end
            end
        end
    end
    if inColumn ~= 1 or not partner then return nil end
    return partner
end

-- Two windows side by side in a row: an up/down swipe reshapes the pair
-- into stacked rows (one above the other). `me` is the swiped window; its
-- partner is the adjacent window of the same size. The right-hand neighbour
-- is preferred, so the rightmost column pairs with the one on its left.
-- A third, differently sized window in the row (a full-height app beside the
-- pair) is ignored, so it stays untouched on its side.
local function stackedRowPartner(me, wins, direction)
    if direction ~= "up" and direction ~= "down" then return nil end
    if me.size.y <= me.size.x * 1.1 then return nil end
    if me.size.y < MIN_SIDE_H * 2 then return nil end
    local leftPartner, rightPartner = nil, nil
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local yov = math.min(me.at.y + me.size.y, o.at.y + o.size.y)
                - math.max(me.at.y, o.at.y)
            local sameWidth = math.abs(o.size.x - me.size.x)
                <= math.max(40, me.size.x * 0.3)
            if yov >= me.size.y * 0.8 and sameWidth
                and math.abs(o.size.y - me.size.y) <= 24 then
                local gapLeft = me.at.x - (o.at.x + o.size.x)
                local gapRight = o.at.x - (me.at.x + me.size.x)
                if gapLeft >= -GAP_TOL and gapLeft <= GAP_TOL then
                    leftPartner = o
                end
                if gapRight >= -GAP_TOL and gapRight <= GAP_TOL then
                    rightPartner = o
                end
            end
        end
    end
    return rightPartner or leftPartner
end

-- A column made of exactly two stacked rows: returns the other row when a
-- vertical swipe has no neighbour in its own direction, so swiping the edge
-- row still swaps the pair instead of hitting edgeResize/retract.
local function stackedVerticalPairPartner(me, wins)
    local partner = nil
    local inColumn = 0
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local xov = math.min(me.at.x + me.size.x, o.at.x + o.size.x)
                - math.max(me.at.x, o.at.x)
            if xov >= me.size.x * 0.8 then
                local gapAbove = me.at.y - (o.at.y + o.size.y)
                local gapBelow = o.at.y - (me.at.y + me.size.y)
                local above = gapAbove >= -GAP_TOL and gapAbove <= GAP_TOL
                local below = gapBelow >= -GAP_TOL and gapBelow <= GAP_TOL
                if above or below then
                    inColumn = inColumn + 1
                    if math.abs(o.size.x - me.size.x) <= 24 then partner = o end
                end
            end
        end
    end
    if inColumn ~= 1 or not partner then return nil end
    return partner
end

-- Addresses reshaped by stackedColumnPartner so the NEXT left swipe on the
-- new vertical column may shrink it past the usual quarter-width floor.
local reshapedVertical = {}

-- The shared 3-finger resize step: given the window that gives up room
-- (`me`) and the swipe `direction`, compute its new size. Both the plain
-- 3-finger edge swipe and CTRL+3-finger swipe call this, so they always take
-- the same steps and snap to the same points: neighbouring split lines and
-- the exact middle of the screen. Returns newDim, or nil plus a refusal flag.
local function edgeResizeDim(me, wins, direction)
    local horizontal = direction == "left" or direction == "right"
    local dim = horizontal and me.size.x or me.size.y
    local minSide = horizontal and MIN_SIDE_W or MIN_SIDE_H
    -- Row of three full-height columns: swiping the rightmost column
    -- outward does nothing (#50).  The leftmost column still shrinks (#41).
    if direction == "right" then
        local m0 = windowMonitor(me)
        if m0 then
            local sc0 = tonumber(m0.scale) or 1
            if sc0 <= 0 then sc0 = 1 end
            local lw0 = (tonumber(m0.width) or 0) / sc0
            local lh0 = (tonumber(m0.height) or 0) / sc0
            if me.size.y >= lh0 * 0.90
                and me.size.x >= lw0 * 0.28 and me.size.x <= lw0 * 0.40 then
                local peers = 0
                for _, o in ipairs(wins) do
                    if o.address ~= me.address then
                        local ov = math.min(me.at.y + me.size.y, o.at.y + o.size.y)
                            - math.max(me.at.y, o.at.y)
                        if ov >= me.size.y * 0.80 then peers = peers + 1 end
                    end
                end
                if peers >= 2 then
                    trace("  edge resize refused: right edge of a three-column row")
                    return nil, true
                end
            end
        end
    end
    local newDim = math.max(minSide, math.floor(dim * 0.5))
    -- Never shrink a desktop-attached window below a quarter of the monitor
    -- on either axis.  Vertical: #55/#64/#75/#79 all bottom out at 25% of
    -- the height.  Horizontal: #73/#86 bottom out at 25% of the width.
    local m = windowMonitor(me)
    local quarter = 0
    if m then
        local sc = tonumber(m.scale) or 1
        if sc <= 0 then sc = 1 end
        local axisPx = horizontal and tonumber(m.width) or tonumber(m.height)
        quarter = math.floor((axisPx or 0) / sc * 0.25)
    end
    local floorDim = math.max(minSide, quarter)
    if direction == "left" and reshapedVertical[me.address]
        and me.size.y > me.size.x and me.size.x <= quarter + 12 then
        -- Second swipe after the bottom-left reshape: the vertical column is
        -- already at the quarter-width floor, so let this swipe shrink it to
        -- the normal side minimum (the neighbour takes the freed width).
        floorDim = minSide
        reshapedVertical[me.address] = nil
    end
    if floorDim > newDim then newDim = floorDim end
    -- Align a horizontal shrink to a split line in the row above/below.
    newDim = alignedEdgeDim(me, wins, direction, newDim, m, floorDim)
    -- At a monitor edge with the window already at the minimum size there is
    -- nothing to shrink.  That is a refusal (vibrate), not a reason to fall
    -- through to press/retract, which could swap or restack the windows.
    if newDim >= dim then return nil, true end
    return newDim, false
end

-- Apply a computed edge-style shrink: left/up shrink `me` in place; right/down
-- grow the near-side partner so `me` keeps its far edge.
local function edgeResizeApply(me, partner, direction, newDim)
    local horizontal = direction == "left" or direction == "right"
    if direction == "left" or direction == "up" then
        -- The window owns the edge it swiped toward; shrink it in place.
        if horizontal then
            resizeTo(me.address, newDim, me.size.y)
        else
            resizeTo(me.address, me.size.x, newDim)
        end
        return true
    end
    -- For right/down the window sits on the far edge; grow the partner on
    -- its near side so the window shrinks from that side.
    if partner and partner.address ~= me.address then
        local anchor, other
        if horizontal then
            anchor, other = (me.at.x <= partner.at.x) and me or partner,
                (me.at.x <= partner.at.x) and partner or me
        else
            anchor, other = (me.at.y <= partner.at.y) and me or partner,
                (me.at.y <= partner.at.y) and partner or me
        end
        if anchor.address ~= me.address then
            local gap, span
            if horizontal then
                gap = math.max(0, other.at.x - (anchor.at.x + anchor.size.x))
                span = anchor.size.x + gap + other.size.x
                local anchorSize = span - gap - newDim
                if anchorSize > 0 then
                    resizeTo(anchor.address, anchorSize, anchor.size.y)
                    return true
                end
            else
                gap = math.max(0, other.at.y - (anchor.at.y + anchor.size.y))
                span = anchor.size.y + gap + other.size.y
                local anchorSize = span - gap - newDim
                if anchorSize > 0 then
                    resizeTo(anchor.address, anchor.size.x, anchorSize)
                    return true
                end
            end
        end
    end
    -- No same-line partner: resize the window directly and let the tiler
    -- re-cut the layout around it.
    if horizontal then
        resizeTo(me.address, newDim, me.size.y)
    else
        resizeTo(me.address, me.size.x, newDim)
    end
    return true
end

local function edgeResize(me, wins, direction)
    if not atMonitorEdge(me, direction) then return false end
    local horizontal = direction == "left" or direction == "right"
    -- Dwindle only resizes a window along the axis its parent split is
    -- already trading.  A window with no sibling on this axis (a lone
    -- full-height column, or a full-width row) ignores the resize, which
    -- used to read as the swipe doing nothing.  Leave those to pressBand,
    -- which moves the window one cell and lets the neighbour on the far
    -- side grow into the freed space.
    local hasAxisSibling = false
    for _, o in ipairs(wins) do
        if o.address ~= me.address then
            local crossOverlap
            if horizontal then
                crossOverlap = math.min(me.at.y + me.size.y, o.at.y + o.size.y)
                    - math.max(me.at.y, o.at.y)
            else
                crossOverlap = math.min(me.at.x + me.size.x, o.at.x + o.size.x)
                    - math.max(me.at.x, o.at.x)
            end
            if crossOverlap > 20 then
                hasAxisSibling = true
                break
            end
        end
    end
    if not hasAxisSibling then
        trace("  edge resize skipped: no window on this axis to trade with")
        return false
    end
    local newDim, refused = edgeResizeDim(me, wins, direction)
    if not newDim then
        if refused then return false, true end
        return false
    end
    local partner = sameLinePartner(me, wins, direction)
    local did = edgeResizeApply(me, partner, direction, newDim)
    if did then
        hl.timer(function() refocus(me.address) end, { timeout = 120, type = "oneshot" })
        return true, false
    end
    return false
end

-- ── 2x2 grid: row-local horizontal and column-local vertical resize ─────
-- In dwindle a resize of a window touches its first horizontal-split
-- ancestor along x and its first vertical-split ancestor along y. A 2x2
-- grid of four windows is stored in one of two shapes:
--
--   rows    R = V( H(a,b), H(c,d) )   horizontal resize is row-local;
--                                     vertical resize hits the root and
--                                     changes BOTH columns
--   columns C = H( V(a,c), V(b,d) )   vertical resize is column-local;
--                                     horizontal resize hits the root and
--                                     changes BOTH rows
--
-- with a = top-left, b = top-right, c = bottom-left, d = bottom-right.
-- Geometry alone cannot tell R from C while the rows (or columns) line up,
-- so for the swipe axis that needs the other shape the grid is first
-- evened out to a 50/50 split (ratio 1.0 in every node), then a few moves
-- restructure it into R (or C) at the same geometry, and finally two size
-- requests put the divider where the swipe asked. Moves use ideal boxes
-- with ratio 1.0, where their outcome does not depend on the old ratios.
-- Only the row (or column) the swipe was aimed at changes its divider; the
-- other one keeps its line and the other axis keeps its sizes.
--
-- `resize` takes an ABSOLUTE target size compared with the window's own
-- real box (gaps removed), so the targets below are plain visible sizes.
local GRID_TOL = 14

-- Recognise a 2x2 grid of four tiled windows on one workspace. Returns the
-- four windows by corner, their original sizes, alignment flags and gaps.
-- Windows whose row or column lines differ (a skewed 2x2) are accepted too:
-- then the tree shape is already known from the geometry.
local function gridFind(me, wins)
    if #wins ~= 4 then return nil end
    local list = {}
    for i, w in ipairs(wins) do list[i] = w end
    table.sort(list, function(p, q)
        local py = p.at.y + p.size.y / 2
        local qy = q.at.y + q.size.y / 2
        if math.abs(py - qy) > 1 then return py < qy end
        return p.at.x < q.at.x
    end)
    local top, bot = { list[1], list[2] }, { list[3], list[4] }
    if top[1].at.x > top[2].at.x then top[1], top[2] = top[2], top[1] end
    if bot[1].at.x > bot[2].at.x then bot[1], bot[2] = bot[2], bot[1] end
    local a, b, c, d = top[1], top[2], bot[1], bot[2]
    if not (a and b and c and d) then return nil end
    local tol = GRID_TOL
    local mine = false
    for _, w in ipairs({ a, b, c, d }) do
        if w.address == me.address then mine = true end
    end
    if not mine then return nil end
    if a.size.x < 40 or b.size.x < 40 or c.size.x < 40 or d.size.x < 40 then return nil end
    if a.size.y < 40 or b.size.y < 40 or c.size.y < 40 or d.size.y < 40 then return nil end
    local gapXTop = b.at.x - (a.at.x + a.size.x)
    local gapXBot = d.at.x - (c.at.x + c.size.x)
    local gapYLeft = c.at.y - (a.at.y + a.size.y)
    local gapYRight = d.at.y - (b.at.y + b.size.y)
    local function okGap(g) return g >= -tol and g <= GAP_TOL end
    if not (okGap(gapXTop) and okGap(gapXBot) and okGap(gapYLeft) and okGap(gapYRight)) then
        return nil
    end
    -- A guillotine tree gives one of two shapes, and a row or column can be
    -- resized on its own only when it IS that shape:
    --   rows: the two rows each line up (same top and height in a row, the
    --         left edges flush and the right edges flush), dividers may differ
    --   cols: the two columns each line up (same left and width in a column,
    --         the top edges flush and the bottom edges flush)
    -- Both hold only when every line is aligned, and geometry then cannot
    -- say which shape the tree is; the caller evens the grid out and forces
    -- the shape it needs.
    local rowStruct = math.abs(a.at.y - b.at.y) <= tol
        and math.abs(a.size.y - b.size.y) <= tol
        and math.abs(c.at.y - d.at.y) <= tol
        and math.abs(c.size.y - d.size.y) <= tol
        and math.abs(a.at.x - c.at.x) <= tol
        and math.abs((b.at.x + b.size.x) - (d.at.x + d.size.x)) <= tol
    local colStruct = math.abs(a.at.x - c.at.x) <= tol
        and math.abs(a.size.x - c.size.x) <= tol
        and math.abs(b.at.x - d.at.x) <= tol
        and math.abs(b.size.x - d.size.x) <= tol
        and math.abs(a.at.y - b.at.y) <= tol
        and math.abs((c.at.y + c.size.y) - (d.at.y + d.size.y)) <= tol
    if not rowStruct and not colStruct then return nil end
    return {
        a = a, b = b, c = c, d = d,
        rowStruct = rowStruct, colStruct = colStruct,
        aligned = rowStruct and colStruct,
        gapX = math.max(0, (gapXTop + gapXBot) / 2),
        gapY = math.max(0, (gapYLeft + gapYRight) / 2),
        W = (b.at.x + b.size.x) - a.at.x,
        H = (d.at.y + d.size.y) - a.at.y,
        a0 = { w = a.size.x, h = a.size.y },
        b0 = { w = b.size.x, h = b.size.y },
        c0 = { w = c.size.x, h = c.size.y },
        d0 = { w = d.size.x, h = d.size.y },
    }
end

local function gridSetSize(w, x, y)
    hl.dispatch(hl.dsp.window.resize({ x = x, y = y, window = w }))
end

local function gridMove(w, dir)
    hl.dispatch(hl.dsp.window.move({ direction = dir, window = w }))
end

-- Even out all four cells to the centre lines: a, c and b are the first
-- child of both of their splits in either tree shape (a and c in R, a and
-- b in C), so requesting half the work area for each lands every ratio at
-- 1.0 whichever shape the tree currently has.
local function gridEqualize(g)
    local xa = g.W / 2 - g.gapX / 2
    local ya = g.H / 2 - g.gapY / 2
    gridSetSize(g.a, xa, ya)
    gridSetSize(g.c, xa, ya)
    gridSetSize(g.b, xa, ya)
end

-- Shrink the squeezed window to half its size (never below the usual
-- window floor or a quarter of the monitor), snapped to a neighbour's
-- split line like the edge resize does. Returns nil when nothing is left
-- to give.
local function gridShrinkDim(w, wins, direction)
    local horizontal = direction == "left" or direction == "right"
    local dim = horizontal and w.size.x or w.size.y
    local minSide = horizontal and MIN_SIDE_W or MIN_SIDE_H
    local m = windowMonitor(w)
    local quarter = 0
    if m then
        local sc = tonumber(m.scale) or 1
        if sc <= 0 then sc = 1 end
        local axisPx = horizontal and tonumber(m.width) or tonumber(m.height)
        quarter = math.floor((axisPx or 0) / sc * 0.25)
    end
    local floorDim = math.max(minSide, quarter)
    local newDim = math.max(floorDim, math.floor(dim * 0.5))
    newDim = alignedEdgeDim(w, wins, direction, newDim, m, floorDim)
    if newDim >= dim then return nil end
    return newDim
end

-- Resize inside the 2x2 grid. `direction` says which way the divider is
-- dragged: left squeezes the row's left window, right its right window, up
-- the column's top window, down its bottom window. Returns did, refused.
--
-- Dwindle keeps a 2x2 grid in one of two tree shapes:
--   rows  R = V(H(a,b), H(c,d))  -- only a row can be resized on its own
--   cols  C = H(V(a,c), V(b,d))  -- only a column can be resized on its own
-- Every swipe puts the tree in the rows shape R = V(H(a,b), H(c,d)):
--   * horizontal: the first H ancestor of the pressed window is its row,
--     so the divider moves inside that row only;
--   * vertical: the first V ancestor is the root, so the divider moves
--     across BOTH columns together (heights stay aligned).
-- The conversion `a right, c down, a left` reaches R from both starting
-- shapes, and every directional move's focal point stays inside the screen
-- (no monitor fallback to a headless strip).
local function gridToRows(g)
    gridMove(g.a, "right")
    gridMove(g.c, "down")
    gridMove(g.a, "left")
end

local function gridResize(me, wins, direction, g)
    local horizontal = direction == "left" or direction == "right"
    local inTop = me.address == g.a.address or me.address == g.b.address
    local inLeft = me.address == g.a.address or me.address == g.c.address
    if horizontal then
        local leftW = inTop and g.a or g.c
        local rightW = inTop and g.b or g.d
        local squeezed = (direction == "left") and leftW or rightW
        local newDim = gridShrinkDim(squeezed, wins, direction)
        if not newDim then return false, true end
        local span = leftW.size.x + rightW.size.x
        local leftTarget = (squeezed.address == leftW.address) and newDim or (span - newDim)
        local topLeft = inTop and leftTarget or g.a0.w
        local botLeft = inTop and g.c0.w or leftTarget
        tracef("  grid horizontal %s: squeezed=%s newDim=%d leftTargets=%.0f/%.0f",
            direction, tostring(squeezed.class), newDim, topLeft, botLeft)
        -- Even the grid out, then force the rows shape R = V(H(a,b),H(c,d)).
        gridEqualize(g)
        gridToRows(g)
        -- Restore both rows: the swiped row takes the new divider, the other
        -- row keeps its own divider; the row heights stay as they were.
        local topH = g.a0.h
        local botH = g.c0.h
        gridSetSize(g.a, topLeft, topH)
        gridSetSize(g.c, botLeft, botH)
        return true, false
    end
    local topW = inLeft and g.a or g.b
    local botW = inLeft and g.c or g.d
    local squeezed = (direction == "up") and topW or botW
    local newDim = gridShrinkDim(squeezed, wins, direction)
    if not newDim then return false, true end
    local span = topW.size.y + botW.size.y
    local topTarget = (squeezed.address == topW.address) and newDim or (span - newDim)
    tracef("  grid vertical %s: squeezed=%s newDim=%d top=%.0f bot=%.0f",
        direction, tostring(squeezed.class), newDim, topTarget, span - topTarget)
    -- Even the grid out, then force the rows shape R = V(H(a,b),H(c,d)).
    -- In that shape the root vertical divider moves BOTH columns together,
    -- so the whole row line resizes, not one column.
    gridEqualize(g)
    gridToRows(g)
    -- Restore the widths of each row (columns keep their own widths), with
    -- the new height for the top row and the matching height for the bottom
    -- row. The bottom row is set last so its widths come back as well.
    local leftW = g.a0.w
    local rightW = g.b0.w
    local botH = span - topTarget
    gridSetSize(g.a, leftW, topTarget)
    gridSetSize(g.b, rightW, topTarget)
    gridSetSize(g.c, g.c0.w, botH)
    return true, false
end

local swipeBusy = false
local swipeQueue = {}
-- Defined further down (with the close-drag gesture), but needed by a
-- touchpad swipe: the swipe acts on the window the POINTER is on. After a
-- swap the focus is still on the window that moved away, so reading the
-- focused window made the next swipe act on the earlier window.
local windowUnderCursor
-- The swap made by the swipe currently running, so an immediately queued
-- repeat in the same direction can swap the same pair back instead of
-- treating the window that is now at the edge as an edge-resize.
local lastSwap = nil

local function field_swipe_now(direction, preferredAddr, queued)
    -- `didSomething` is the whole point of the bump: every branch below that
    -- acts on the layout sets it, and the one exit that does not is the
    -- refusal. It is a local of the pcall rather than a return value because
    -- the branches `return` from inside it, and a `return` would skip any code
    -- after the pcall.
    local didSomething = false
    local refused = false
    local ok, err = pcall(function()
        local me = hl.get_active_window()
        if preferredAddr then
            local pw = hl.get_window("address:" .. preferredAddr)
            if pw then me = pw end
        end
        if not me then return end
        local ws = me.workspace
        if not ws or not ws.id or ws.id < 1 then return end
        -- A floating window used to be skipped outright here, which is what
        -- made a three-finger swipe over a popup do nothing at all. It is now
        -- read as the one thing a swipe over a popup can mean -- "keep this
        -- one" -- and the window is attached. The swipe itself does not then
        -- also rearrange the layout in the same breath: the tiler has not
        -- seen the window yet, so every rect it would compute is stale, and
        -- the second swipe (once the window has settled) does the arranging.
        if me.floating then
            if promotePopup(me.address) then
                didSomething = true
                trace(string.format("FIELD_SWIPE %s: promoted popup %s to the layout",
                    direction, tostring(me.class)))
            else
                -- A DIALOG: promotePopup refuses it by design, so the swipe
                -- genuinely achieved nothing. It is also the one refusal that
                -- must stay silent -- bumpRefusal checks the same predicate
                -- and returns before touching any geometry.
                refused = true
            end
            return
        end

        local wins = fieldsInWorkspace(ws.id)
        tracef("FIELD_SWIPE %s me=%s ws=%d wins=%d", direction,
            tostring(me.class), ws.id, #wins)
        -- One window on the desktop: there is nothing to swap with, nothing
        -- to press against and nothing to retract into. This is the dead end
        -- the request describes, and it is the most common one -- a single
        -- full-screen app is what most desktops actually look like.
        if #wins <= 1 then
            refused = true
            return
        end

        local addr = me.address
        if direction ~= "left" then reshapedVertical[addr] = nil end
        local releaseCursor = cursorHold()
        local prevSwap = nil
        if queued and lastSwap and lastSwap.addr == addr
            and lastSwap.direction == direction then
            prevSwap = lastSwap
        end
        lastSwap = nil

        -- 0. A swipe that lands on a window the tiler has already mangled is
        --    the user's way out of it. A window under the size floor is not
        --    resized -- the tiler ignores growth requests that size (see
        --    reseat) -- it is floated and un-floated, which is the one thing
        --    that does work. Fixing it is the whole swipe: the layout the user
        --    was complaining about is a layout with a sliver in it.
        if me.size.x < MIN_SIDE_W or me.size.y < MIN_SIDE_H then
            tracef("  repairing sliver %dx%d", me.size.x, me.size.y)
            reseat(addr)
            releaseCursor()
            didSomething = true
            return
        end

        -- 0b. A plain swipe towards the screen border (no window in that
        --     direction) resizes instead of swapping. In a clean 2x2 grid
        --     that resize is row-local for left/right and moves the whole
        --     row line for up/down. A swipe towards another window falls
        --     through to the swap branch below. CTRL+3-finger resize is
        --     handled by FIELD_RESIZE.
        local target = neighbourInDirection(me, wins, direction)
        trace("  moveTarget=" .. tostring(target and target.class))
        local grid = gridFind(me, wins)
        if grid and not target then
            local didGrid, gridRefused = gridResize(me, wins, direction, grid)
            if didGrid then
                refocus(addr)
                releaseCursor()
                didSomething = true
                return
            end
            if gridRefused then
                refused = true
                releaseCursor()
                return
            end
        end

        -- 1. Something over there: trade places with it. Positions and sizes
        --    change, and the tiler keeps every cell covered.
        --    A DOWN swipe on the bottom window of a column has nothing below
        --    to trade with, so it falls through to edgeResize and shrinks
        --    that window (growing the window above it), instead of swapping
        --    the two rows. UP on the top window already works the same way.
        if target then
            -- A swipe up or down on a vertical stack always switches with
            -- the adjacent window, like a two-window stack does. The old
            -- same-size transfer could fire on a 3+ window stack (the third
            -- window supplied the slack), so it resized the stack instead of
            -- switching terminals. Keep the swap for every vertical swipe.
            if swapWith(addr, target.address) then
                trace("  swapped with " .. tostring(target.class))
                lastSwap = { addr = addr, partner = target.address, direction = direction }
                refocus(addr)
            else
                -- Only if this build ever stops taking `target`.
                hl.dispatch(hl.dsp.focus({ window = me }))
                hl.dispatch(hl.dsp.window.move({ direction = SWIPE_DIR[direction] }))
            end
            releaseCursor()
            didSomething = true
            return
        end
        -- A fast repeat in the same direction right after a swap: the
        -- window is now at the edge, but the swipe still means "swap with
        -- the other terminal", so undo the previous swap.
        if prevSwap then
            local pw = hl.get_window("address:" .. prevSwap.partner)
            if pw and swapWith(addr, prevSwap.partner) then
                trace("  rapid repeat: swapped back with " .. tostring(pw.class))
                lastSwap = { addr = addr, partner = prevSwap.partner, direction = direction }
                refocus(addr)
                releaseCursor()
                didSomething = true
                return
            end
        end
        -- 2a-pre. Stacked pair in one column, left or right swipe: reshape it
        --        into vertical side-by-side columns instead of resizing. The
        --        tiler re-cuts the pair with togglesplit; keep the swiped window
        --        on the side it swiped towards so a next swipe resizes it.
        --        This runs only when no window swap target was found, so a
        --        swipe towards an attached window still swaps with it.
        if direction == "left" or direction == "right" then
            local partner = stackedColumnPartner(me, wins, direction)
            if partner then
                trace("  reshape stacked column into vertical columns")
                hl.dispatch(hl.dsp.focus({ window = me }))
                -- togglesplit turns the first (top) child into the left
                -- column. If the swiped window is the second child, swap
                -- the two nodes first, in the same frame, so the layout
                -- goes straight from the old rects to the final ones and
                -- the animation never plays a wrong-direction step.
                local curIsTop = me.at.y <= partner.at.y
                local wantTop = direction == "left"
                if curIsTop ~= wantTop then
                    hl.dispatch(hl.dsp.window.swap({ target = partner }))
                    hl.dispatch(hl.dsp.focus({ window = me }))
                end
                hl.dispatch(hl.dsp.layout("togglesplit"))
                if direction == "left" then reshapedVertical[addr] = true end
                hl.timer(function() refocus(addr) end, { timeout = 80, type = "oneshot" })
                releaseCursor()
                didSomething = true
                return
            end
        end
        -- 2a-pre2. Side-by-side pair in one row, up or down swipe: reshape it
        --        into stacked rows. Keep the swiped window on the row it
        --        swiped towards (top for up, bottom for down).
        if direction == "up" or direction == "down" then
            local partner = stackedRowPartner(me, wins, direction)
            if partner then
                trace("  reshape side-by-side row into stacked rows")
                hl.dispatch(hl.dsp.focus({ window = me }))
                -- togglesplit turns the first (left) child into the top row.
                -- Reorder first, in the same frame, so the compositor goes
                -- straight from side-by-side to the final rows in one motion.
                local curIsLeft = me.at.x <= partner.at.x
                local wantLeft = direction == "up"
                if curIsLeft ~= wantLeft then
                    hl.dispatch(hl.dsp.window.swap({ target = partner }))
                    hl.dispatch(hl.dsp.focus({ window = me }))
                end
                hl.dispatch(hl.dsp.layout("togglesplit"))
                hl.timer(function() refocus(addr) end, { timeout = 80, type = "oneshot" })
                releaseCursor()
                didSomething = true
                return
            end
        end
        -- 2a. Screen edge: resize the pair along this axis.
        local didEdge, edgeRefused = edgeResize(me, wins, direction)
        if didEdge then
            didSomething = true
            releaseCursor()
            return
        end
        if edgeRefused then
            refused = true
            releaseCursor()
            return
        end
        -- 2. Dead end: PRESS the window against the wall it was swiped at. It
        --    gives up exactly ONE GRID CELL along the axis this layout is
        --    splitting, and the neighbour that was sharing its band grows into
        --    it. A window that is already a single cell is left alone -- in a
        --    2x2 of four apps there is nothing finer to fall into, so the
        --    swipe is a deliberate no-op. See the measurement block above for
        --    why this trades the layout's axis instead of restacking the pair:
        --    the honest version of "the wall wins" on a tiler that cannot
        --    re-cut itself.
        local partner = bandPartner(me, wins)
        if partner then
            -- A refusal is the ANSWER here, not a reason to look for another
            -- way to act: falling through to the retract would give the 2x2
            -- case something to do, which is the opposite of what was asked.
            --
            -- pressBand returns whether it actually re-cut anything, and a
            -- false here is the 2x2 dead end: four apps, all one cell, no
            -- finer grid to fall into. That is a refusal, and it is the case
            -- the request is really about -- a swipe that visibly does nothing
            -- at all rather than one that does something small.
            if pressBand(me, partner, wins, direction) then
                didSomething = true
            else
                refused = true
            end
            releaseCursor()
            return
        end

        -- Nothing shares our band, so there is no room to trade. The old
        -- retract still answers the swipe when a window does sit on the far
        -- side (measured: reachable, and still the better answer than
        -- nothing).
 local across = neighbourInDirection(me, wins, RETRACT_ACROSS[direction])
  trace("  retractAcross=" .. tostring(across and across.class))
        if not across then
     releaseCursor()
            -- Dead end with nothing at all on the far side. Nothing was
            -- traded, nothing was resized: the silent no-op.
            refused = true
            return
        end
        -- retractDeadEnd reports whether it found room to give. "No room" is
        -- the same silence as the branches above, so it gets the same answer.
        if retractDeadEnd(me, across, direction, wins) then
            didSomething = true
        else
            refused = true
        end

        -- Back to the window the swipe was aimed at, and the pointer where the
        -- user left it.
        releaseCursor()
    end)
    if not ok then trace("FIELD_SWIPE FAILED: " .. tostring(err)) end
    -- The refusal shake, and ONLY for a refusal. Deliberately after the pcall
    -- so a throw on any branch is reported and then still answers the swipe:
    -- a gesture that dies mid-way and says nothing is exactly the
    -- indistinguishable-from-broken case the bump exists to remove.
    --
    -- `refused` and not `not didSomething`: a branch can neither act nor
    -- refuse (no active window, a special workspace), and those must stay
    -- silent rather than shaking a desktop nobody swiped.
    -- The direction is passed through so the window is pushed into the wall
    -- the swipe was aimed at. Without it the vibration would be symmetric and
    -- directionless, which reads as a twitch rather than a refusal.
    if refused and not didSomething then bumpRefusal(direction) end
end

-- Serialize swipes: a fast second swipe waits until the tiler has finished
-- the first resize or swap, so it reads the new geometry and focus instead
-- of acting on stale positions.
function FIELD_SWIPE(direction, fromPointer)
    local aw = hl.get_active_window()
    -- A touchpad swipe acts on the window under the pointer (fromPointer).
    -- A keyboard twin has no pointer aim and keeps using the focused window.
    local target = aw
    if fromPointer and windowUnderCursor then
        local under = windowUnderCursor()
        if under and under.address then target = under end
    end
    local addr = target and target.address or nil
    if swipeBusy then
        if #swipeQueue < 4 then swipeQueue[#swipeQueue + 1] = { dir = direction, addr = addr } end
        return
    end
    swipeBusy = true
    local function release()
        hl.timer(function()
            if #swipeQueue > 0 then
                local item = table.remove(swipeQueue, 1)
                local w = item.addr and hl.get_window("address:" .. item.addr)
                if w then hl.dispatch(hl.dsp.focus({ window = w })) end
                hl.timer(function()
                    field_swipe_now(item.dir, item.addr, true)
                    release()
                end, { timeout = 50, type = "oneshot" })
            else
                swipeBusy = false
            end
        end, { timeout = 350, type = "oneshot" })
    end
    -- Every geometry verb acts on the FOCUSED window, so focus the pointer's
    -- window first when it is not already focused, and hold the pointer in
    -- place (focus would otherwise warp it). Wait for the queued focus to land
    -- before the swipe runs.
    if target and (not aw or aw.address ~= target.address) then
        local restoreCursor = cursorHold()
        hl.dispatch(hl.dsp.focus({ window = target }))
        restoreCursor()
        hl.timer(function()
            field_swipe_now(direction, addr)
            release()
        end, { timeout = 45, type = "oneshot" })
        else
        field_swipe_now(direction, addr)
        release()
    end
end

-- The pair of windows that trade room when a CTRL+3-finger swipe pushes the
-- shared boundary toward `direction` from `me`. Returns the window that gives
-- up the room (shrinkWin) and the one that takes it (growWin). Works from the
-- focused window wherever it sits, so CTRL+swipes resize in the middle of the
-- layout as well as at its edges.
local function resizePairFor(me, wins, direction)
    local horizontal = direction == "left" or direction == "right"
    local fwdSign = (direction == "right" or direction == "down") and 1 or -1
    local function sidePartner(forward)
        local best, bestDist = nil, nil
        for _, o in ipairs(wins) do
            if o.address ~= me.address then
                local cross
                if horizontal then
                    cross = math.min(me.at.y + me.size.y, o.at.y + o.size.y)
                        - math.max(me.at.y, o.at.y)
                else
                    cross = math.min(me.at.x + me.size.x, o.at.x + o.size.x)
                        - math.max(me.at.x, o.at.x)
                end
                if cross > 20 then
                    local delta
                    if horizontal then
                        delta = (o.at.x + o.size.x / 2)
                            - (me.at.x + me.size.x / 2)
                    else
                        delta = (o.at.y + o.size.y / 2)
                            - (me.at.y + me.size.y / 2)
                    end
                    if ((delta * fwdSign) > 0) == forward and delta ~= 0 then
                        local dist = math.abs(delta)
                        if not best or dist < bestDist then
                            best, bestDist = o, dist
                        end
                    end
                end
            end
        end
        return best
    end
    local forwardPartner = sidePartner(true)
    if forwardPartner then return forwardPartner, me end
    local backwardPartner = sidePartner(false)
    if backwardPartner then return me, backwardPartner end
    return nil, nil
end

-- CTRL + three-finger swipe: resize the window instead of swapping it.
-- It takes the SAME resize steps as the plain 3-finger edge resize
-- (edgeResizeDim/edgeResizeApply), so both halve, bottom out at the same
-- floors, and snap to the same points: neighbouring split lines and the exact
-- middle of the screen. The step pushes the shared boundary in the swipe
-- direction: right/down moves the boundary right/down, left/up moves it
-- left/up. Like a plain swipe, it acts on the window under the pointer, and
-- holds the pointer in place if it has to focus it first.
function FIELD_RESIZE(direction, fromPointer)
    local aw = hl.get_active_window()
    local target = aw
    if fromPointer and windowUnderCursor then
        local under = windowUnderCursor()
        if under and under.address then target = under end
    end
    if not target or not target.address then return end
    local addr = target.address
    local restoreCursor = cursorHold()
    local function apply()
        target = hl.get_window("address:" .. addr) or target
        if not target or not target.workspace then
            restoreCursor()
            return
        end
        local ws = target.workspace
        if ws.id and ws.id >= 1 and not target.floating then
            local wins = fieldsInWorkspace(ws.id)
            if #wins > 1 then
                local grid = gridFind(target, wins)
                if grid then
                    local didGrid = gridResize(target, wins, direction, grid)
                    tracef("FIELD_RESIZE %s grid me=%s did=%s",
                        direction, tostring(target.class), tostring(didGrid))
                    if didGrid then
                        hl.timer(function()
                            refocus(addr)
                            restoreCursor()
                        end, { timeout = 160, type = "oneshot" })
                    end
                    restoreCursor()
                    return
                end
                local shrinkWin, growWin = resizePairFor(target, wins, direction)
                if shrinkWin and growWin then
                    local newDim = edgeResizeDim(shrinkWin, wins, direction)
                    if newDim then
                        tracef("FIELD_RESIZE %s me=%s shrink=%s newDim=%d",
                            direction, tostring(target.class),
                            tostring(shrinkWin.class), newDim)
                        edgeResizeApply(shrinkWin, growWin, direction, newDim)
                        hl.timer(function()
                            refocus(addr)
                            restoreCursor()
                        end, { timeout = 160, type = "oneshot" })
                        -- A retried resize can re-focus the other window once
                        -- more; put focus and the pointer back afterwards.
                        hl.timer(function()
                            refocus(addr)
                            restoreCursor()
                        end, { timeout = 420, type = "oneshot" })
                    else
                        tracef("FIELD_RESIZE %s me=%s refused",
                            direction, tostring(target.class))
                    end
                end
            end
        end
        restoreCursor()
    end
    if aw and aw.address == target.address then
        apply()
    else
        hl.dispatch(hl.dsp.focus({ window = target }))
        hl.timer(apply, { timeout = 45, type = "oneshot" })
    end
end


-- ── 3 fingers: wallpaper carousel first, the bar's own claims second, float attach third, field-swipe last

--
-- The guards are factored out rather than folded into the action so that the
-- four ways this swipe can be spent -- the carousel, the card's close, the
-- bar's popup, the float attach -- have ONE order in ONE place. They were
-- separate branches once, and they drifted: the float attach ended up running
-- ahead of the bar's popup, and that is the gesture exiting a fullscreen app
-- instead of opening the card.
--
-- Returns true when the swipe has been consumed and means nothing else.
local function SWIPE_DOWN_GUARDS()
    -- The carousel is up: its own handlers own this swipe entirely
    -- (a decisive down-flick closes the theatre from inside).
    if wallpaperStageOpen() then return true end
    -- The popped-out card is open: fingers DOWN close it. Closing
    -- wins over everything else; in particular the field-move below must
    -- not act on a window hidden behind the card's dimmer.
    if nowBarPanelOpen() then
        hl.dispatch(hl.dsp.global("quickshell:nowbarPanelClose"))
        return true
    end
    -- The pointer position does NOT decide this gesture. Three fingers down
    -- always means the window layout (or the float attach below), never the
    -- bar popup just because the cursor happened to rest on the middle bar.
    -- The carousel and the open card are still checked above because they are
    -- visible states on screen, not pointer positions.
    gateTrace("3fg-down -> float-or-field")
    -- A float that should not be one gets attached, and the swipe is
    -- spent. The pointer's float counts too: a popup under the pointer is
    -- attached even when another window still holds focus.
    if attachFocusedFloat(true) then return true end
    return false
end

-- Three fingers down: the whole gesture, bar or no bar. Everything the bar
-- owns -- the card's close and the popup -- is already answered in the guard
-- above, so what reaches here is the field.
local function SWIPE_DOWN_POP()
    if SWIPE_DOWN_GUARDS() then return end
    FIELD_SWIPE("down", true)
end

-- ── THE BINDING ────────────────────────────────────────────────────────
-- Restored 2026-10-03. `SWIPE_DOWN_POP` was DEFINED and never REGISTERED:
-- removing the two-finger bind below took this `hl.gesture` block with it,
-- and because `hl.gesture` runs rather than declares, nothing complains.
-- The file parses clean, `luac -p` is clean, `hyprctl reload` says ok, and
-- Hyprland still logs a complete three-finger swipe
-- ([3fg] FINGER_DETECTED -> SWIPE_START -> SWIPE -> END) -- while the
-- function that swipe should call is never invoked and never even traced.
--
-- It is worth writing down how that presents, because it is the worst kind of
-- bug to chase: the symptom is "the gesture does nothing", and every check
-- that a person would reach for passes. What exposed it was a load marker --
-- a line after the registration that writes to the trace file -- plus the
-- absence of ANY trace line, which proved the callback was never entered and
-- moved the search upstream of the gate to the binding itself.
--
-- The registration must therefore stay immediately below this function. If
-- the two-finger note below is ever edited, check this block survived.
hl.gesture({
    fingers = 3,
    direction = "down",
    disable_inhibit = true,
    action = SWIPE_DOWN_POP
})

gateTrace("CONFIG LOAD: 3fg-down registered")

-- Two fingers down: the BAR ONLY, and deliberately not the field move.
--
-- REQUESTED (2026-10-03). Nothing else in this config uses a two-finger
-- DIRECTIONAL swipe -- the only two-finger gestures registered are the
-- wallpaper carousel's pinch in and out (further down this file) -- so the
-- slot was free. Hyprland matches swipe gestures on the EXACT finger count,
-- so a three-finger swipe still fires only the gesture above and the two
-- never both run.
--
-- WHY NOT THE WHOLE ACTION, since that was the first thing written here:
--
-- Two fingers on this bar are the BRIGHTNESS and VOLUME swipe. The shell
-- owns that gesture (services/TouchpadSwipe.qml + BarContent.qml) and works
-- in BOTH directions, so every two-finger flick up or down over the bar is
-- already a control the user aims at something on purpose. Giving the
-- two-finger DOWN to the field layout as well would mean one flick in the
-- gap beside the islands turned the volume down AND threw the focused
-- window into the field below it. That is a regression in a gesture that
-- gets used all day, in exchange for something nobody asked for -- the
-- request was about the BAR.
--
-- The shell already declines its own two-finger swipe over an island ("on
-- ANY island the cursor points at content ... whose own meaning wins"), so
-- over the middle island this gesture is the ONLY thing acting on the
-- fingers: nothing to arbitrate, nothing to disable.
--
-- ── Two fingers down: NOT AVAILABLE on this machine, and not a config bug ──
-- A two-finger swipe-down was written here and bound exactly like the
-- three-finger one above. It could never fire, and no amount of editing this
-- file would have changed that:
--
--   hyprland.log, counted over the whole file:
--     [2fg] GESTURE_EVENT_SWIPE_START .... 0
--     [3fg] GESTURE_EVENT_SWIPE_START ... 80
--     [4fg] GESTURE_EVENT_SWIPE_START .. 262
--
-- Two-finger movement on this touchpad is consumed by SCROLLING, so libinput
-- never classifies it as a swipe and Hyprland never invokes a two-finger
-- gesture -- not this one, not any other. (`hyprctl devices` also lists
-- `1a58300a:00-06cb:cf0f-touchpad` under mice rather than touchpads, and
-- `input:scroll_method` is unset, i.e. the 2-finger default.)
--
-- The only way to get two-finger swipes is `input.scroll_method = "finger"`,
-- which would make SCROLLING three-finger -- i.e. two-finger scrolling would
-- stop working everywhere, for a gesture. Requested 2026-10-03: skip it, the
-- three-finger popup is enough. That is why this is a note and not a bind.
--
-- Note that the bar's OWN two-finger brightness/volume swipe is unaffected by
-- any of this -- it is not a compositor gesture at all. It runs in QML off
-- the same evdev node (services/TouchpadSwipe.qml), which is also why it
-- works while no two-finger Hyprland gesture ever does.

-- Three fingers UP: an open card is put away; otherwise it moves the focused
-- window into the field above. The pointer position does not decide this.
hl.gesture({
    fingers = 3,
    direction = "up",
    disable_inhibit = true,
    action = function()
        -- Three fingers always do the window action, never the bar or panel.
        if attachFocusedFloat(true) then return end
        FIELD_SWIPE("up", true)
    end
})

-- ═══ 3 fingers left · right: close a sidebar, else SWAP with the neighbour
--
-- REQUESTED: a three-finger swipe TOWARDS an open sidebar closes it -- left
-- swipe closes the left sidebar, right swipe closes the right one -- and the
-- window underneath does NOT get the gesture. That window is one the user
-- cannot see (a sidebar is 480px of opaque panel over it), so letting
-- FIELD_SWIPE move or swap it would act on something invisible: the sidebar
-- would appear to swallow a swipe aimed at the desktop.
--
-- "Sidebar wins while open" is deliberate and total. With no sidebar open,
-- closeSidebarToward returns false and the swipe falls through to the
-- original behaviour, unchanged: show you the window over there. See
-- FIELD_SWIPE above for that rule (swap, and only move the neighbour when
-- there is nothing to swap with).
--
-- The wallpaper theatre still stands down first: while it is up its own
-- handlers own three fingers 1:1.
-- Keyboard twins: CTRL+SUPER+arrows in custom/keybinds.lua.

-- (A two-finger horizontal bind for the sidebar's tab swipe WAS here, and
-- has been removed after being measured rather than guessed at. It wrote a
-- trace line before every gate on every invocation, and across every swipe
-- that line count was ZERO: Hyprland never delivered the two-finger
-- horizontal gesture to it at all, while the three- and four-finger binds
-- in this same file work. The sidebar does the swipe itself now, in QML, on
-- a surface that is TOPMOST over its whole content -- see the note in
-- modules/ii/sidebarLeft/SidebarLeftContent.qml.)

hl.gesture({
    fingers = 3,
    direction = "left",
    disable_inhibit = true,
    action = function()
        -- Three fingers always do the window action, never a sidebar or panel.
        if attachFocusedFloat(true) then return end
        cover.restoreDrifted()
        FIELD_SWIPE("left", true)
    end
})

hl.gesture({
    fingers = 3,
    direction = "right",
    disable_inhibit = true,
    action = function()
        -- Three fingers always do the window action, never a sidebar or panel.
        if attachFocusedFloat(true) then return end
        cover.restoreDrifted()
        FIELD_SWIPE("right", true)
    end
})

-- CTRL + three fingers: RESIZE instead of swap, in all four directions.
-- Registered with the CTRL modifier so Hyprland picks these over the plain
-- three-finger binds when CTRL is held. They act on the window under the
-- pointer, the same as the plain swipes.
hl.gesture({
    fingers = 3,
    direction = "left",
    mods = "CTRL",
    disable_inhibit = true,
    action = function() FIELD_RESIZE("left", true) end
})

hl.gesture({
    fingers = 3,
    direction = "right",
    mods = "CTRL",
    disable_inhibit = true,
    action = function() FIELD_RESIZE("right", true) end
})

hl.gesture({
    fingers = 3,
    direction = "up",
    mods = "CTRL",
    disable_inhibit = true,
    action = function()
        if attachFocusedFloat(true) then return end
        FIELD_RESIZE("up", true)
    end
})

hl.gesture({
    fingers = 3,
    direction = "down",
    mods = "CTRL",
    disable_inhibit = true,
    action = function()
        if attachFocusedFloat(true) then return end
        FIELD_RESIZE("down", true)
    end
})

-- ═══ 4 fingers left / right: nothing happens here any more ═══════════
--
-- A four-finger horizontal swipe that lands on no desktop used to jolt the
-- whole desktop: DESKTOP_EDGE_PULSE (now gone) moved every window by pulsing
-- general.gaps_workspaces, in step with the wallpaper's own spring
-- (DesktopBump.qml in the Quickshell config) and a whole-screen shader
-- shake. Three answers to one gesture, and none of them agreed about how
-- big the "no" was.
--
-- There is no jolt now, and there is nothing left for this config to do:
-- the shell answers a dead edge the way it answers a real switch, by
-- flashing the desktop pill at the bottom of the screen, and nothing on
-- screen moves. That decision is the shell's because it is the only thing
-- that sees both the gesture and the workspace list -- and it was never a
-- gesture here. (It still is not: the base config's generic four-finger
-- workspace swipe is gone as of 2026-11-26 and the plain left/right pair far
-- above is the only thing bound to four fingers sideways.)

-- ═══ The three-finger refusal: the window itself says "no" ═══════════════
--
-- REQUESTED: a three-finger swipe at a desktop edge that neither resizes nor
-- moves anything should make the APP VIBRATE ONCE, so the swipe reads as
-- "that doesn't work here" rather than as an ignored gesture.
--
-- THE WINDOW REALLY DOES MOVE. MEASURED, NOT ASSUMED.
-- -----------------------------------------------
-- The previous version of this block claimed, in a comment inherited from
-- DESKTOP_EDGE_PULSE, that moving a window was impossible here and so shook
-- the WALLPAPER INSTEAD. The trace log proved that block fired on every swipe
-- while the user saw nothing move. The claims were then measured directly on
-- this machine with `hyprctl eval`, and one of them turned out to be WRONG:
--
--   1. `move({relative=true})` on a TILED window: accepted, then UNDONE.
--      firefox stayed at 6,6 after a +40px nudge. The tiler owns the
--      position. This part of the old comment was right.
--
--   2. BUT `float` does NOT make the window fill the screen. Dispatched on
--      its own, a tiled firefox went 791x988 @ 6,6 -> 1600x1000 @ -1,-1.
--      Dispatched as float + resize(original) + move(original) IN THE SAME
--      TICK, it stayed exactly 791x988 @ 6,6 and simply became floating. The
--      fill is the DEFAULT, not a rule, and restoring the geometry in the
--      same tick beats it. (Two separate eval calls do NOT work -- by the
--      second one something has already re-tiled it. Same tick is the trick.)
--
--   3. A floating window moves for real: +60 then -60, measured 6 -> 66 -> 6.
--      `general.snap` does not exist on this build, so nothing pulls it back.
--
--   4. `float({action='unset'})` restores the EXACT original slot: measured
--      791x988 @ 6,6 both before and after. The tiler re-inserts it where it
--      belongs, so this is not a window left half a pixel off its layout
--      position -- which was the stated reason the old block refused to try.
--
-- So the app can be made to vibrate, at the cost of one float/un-float pair
-- per refusal.
--
-- FOCUS FIRST, EVERY TIME. The window dispatchers on this build act on the
-- FOCUSED window and ignore any address (see the note above focusAddr), so a
-- move without a preceding focus is silently dropped. That was measured too:
-- the same nudge that moved the window 6 -> 66 with a focus did nothing at
-- all without one, which is why an earlier probe of this code looked broken.
--
-- HORIZONTAL, AND THE DIRECTION IS IGNORED ON PURPOSE
-- ---------------------------------------------------
-- The first version pushed the window in the SWIPED direction, which was a
-- reasonable reading of "that doesn't work" and the wrong one: a single push
-- reads as the window being shoved, and a shove looks like the compositor
-- disagreeing with you about where the window goes. What was asked for is the
-- other thing entirely -- a SHIVER, left and right, like something cold, the
-- way an error message shakes. That is a different signal: a push says "you
-- asked for the wrong thing", a shiver says "that did not work", with no
-- direction implied at all. So the vector table is gone and every step is on
-- the X axis regardless of which way the fingers went.
--
-- WHY THE NUMBERS ARE WHAT THEY ARE
-- ---------------------------------
-- REQUESTED (third pass, and the previous two were both rejected in the same
-- way -- "too weird, small, not professional"): vibrate QUICK, one left one
-- right ONCE, big movement but not too big, and it has to read as a
-- VIBRATION and not a SHIFT. Every one of those is a constraint the last two
-- profiles broke, so each is answered explicitly below rather than by
-- turning one knob and hoping.
--
--   1. QUICK. The last profile was 17 beats over 414ms with intervals
--      lengthening from 18ms to 34ms. That is 24 frames of fine motion and it
--      reads as a wobble settling, not as a snap. A refusal has to be
--      legible in the same time it takes to look away and back -- roughly
--      150ms, under 10 frames. So: 6 moving beats at a flat 24ms, ~144ms.
--   2. ONE LEFT ONE RIGHT, ONCE. Two pairs, not four and certainly not
--      eight-and-a-half. A repeated oscillation stops being a refusal signal
--      and starts being an animation the desktop is performing, which is the
--      "weird" that was reported. Four excursions, then home.
--   3. BIG, BUT NOT A SHIFT. 12px. Enough to cross a visible chunk of the
--      titlebar and be unmistakable; well short of the ~50px that would read
--      as the window being shoved somewhere. Critically, the amplitude
--      DECAYS across the two pairs -- 12, 12, 8, 8 -- so the motion has a
--      peak and then a smaller echo, which is what separates a shake from a
--      slide. A single pair at constant amplitude is literally a shift, and
--      that is what the first profile effectively was.
--   4. NOT A SHIFT. Three things enforce it. The first beat is the full
--      excursion, not a ramp: the window is displaced IMMEDIATELY, so it
--      never sits at an in-between position long enough to look like it is
--      travelling. The pairs cancel, so it is back on its slot after 72ms.
--      And the intervals are FLAT rather than decelerating -- a lengthening
--      interval is a body coming to rest, which is what made the old
--      profile look like a wobble. Flat and hard reads as a knock.
--
-- EVERY CONSECUTIVE PAIR SUMS TO ZERO, so the net displacement is exactly 0
-- by construction and the window cannot drift off its slot even if a late beat
-- is dropped. The absolute reposition in restore() is belt-and-braces, not the
-- mechanism.
--
-- THE PROFILE LIVES HERE AGAIN, because the shake is compositor-side once more.
-- It moved to services/RefusalShake.qml while the overlay experiment was in
-- place and came back with the rest of that revert. If this ever moves again,
-- move the LOAD-TIME ASSERTION with it -- the two drifting apart is how a
-- shiver becomes a drift.
--
-- ONE PAIR, NOT TWO: -12, 12, then the 0 terminator. The previous profile was
-- four beats (12, 12, 8, 8) over 96ms and it read as "something is still
-- happening to this window" rather than "that did not work". A second, smaller
-- pair needs time to be perceived as a decay, and at this amplitude it just
-- wobbles. 18ms a beat is about one frame per leg.
--
-- THE TWO LISTS ARE CHECKED AT LOAD, not assumed. Two mistakes are possible
-- here and both were made once: a steps list whose pairs do not cancel (the
-- window drifts a pixel off its slot every refusal, permanently), and a timing
-- list that does not line up with the beats (the tail fires with no delay and
-- the decay does not happen). Neither shows up in luac, neither shows up in a
-- screenshot, and both are one edit away forever.
local VIBRATE_STEPS = {
    -12, 12,  -- the knock: one left, one right, at full size, immediately
    0,        -- home. Absolute, so the window lands exactly on its slot
}
-- Flat 18ms per moving beat: just over one frame at 60Hz, so each excursion is
-- crisp and the whole thing lands in about three. One entry per beat that
-- actually moves -- the trailing 0 is the terminator and is not timed, so this
-- list is deliberately ONE SHORTER than VIBRATE_STEPS. An earlier version had
-- it four short, which meant the last beats fired back to back with no delay
-- (the timer read nil and defaulted) and the decay never happened.
--
-- ~54ms total, about three frames: gone before it can be studied.
local VIBRATE_MS = {
    18, 18,
}

do
    local net = 0
    for _, v in ipairs(VIBRATE_STEPS) do net = net + v end
    -- One timed entry per MOVING beat: the trailing 0 terminates.
    local timed = #VIBRATE_STEPS - 1
    if net ~= 0 or #VIBRATE_MS ~= timed then
        -- Refusing to load would take the whole desktop's gestures with it,
        -- which is a far worse outcome than a slightly wrong shiver, so this
        -- is reported and the obvious fix is applied in place instead: zero the
        -- list so the sequence is a clean no-op rather than a drifting one.
        tracef("refusal: VIBRATE profile BROKEN net=%d steps=%d ms=%d -- disabling",
            net, #VIBRATE_STEPS, #VIBRATE_MS)
        for i = #VIBRATE_STEPS, 1, -1 do VIBRATE_STEPS[i] = 0 end
        for i = #VIBRATE_MS, 1, -1 do VIBRATE_MS[i] = 0 end
    end
end
local vibrateRunning = false

-- ═══ The sibling expansion, and why it is a TIMING problem ══════════════
--
-- MEASURED: the moment a tiled window is floated, Dwindle re-cuts around the
-- hole and the sibling GROWS INTO IT. On a two-window side-by-side layout
-- jetbrains-studio went 844x1010 @ 857,51 -> 1695x1010 @ 6,51 the instant
-- kitty floated. Measured on a three-window layout too (a sibling went
-- 502 -> 1010 tall), so it is the tiler filling the gap, not something
-- specific to a pair.
--
-- BUT THE GROWTH IS NOT VISIBLE, AND THAT IS THE WHOLE POINT.
--
-- The sibling's new rect is 6..1701 and our floating window sits at 6..851,
-- ON TOP of it (verified: kitty is above jetbrains-studio in the client list,
-- which is bottom-to-top stacking). The sibling's expansion is therefore
-- entirely BEHIND our own window -- it covers precisely the region we already
-- occupy and nothing else. There is nothing to see.
--
-- SO WHY WAS IT SEEN AT ALL? Not because of WHEN. That was the belief for a
-- long time and it is WRONG: disabling the animation leaf BEFORE the float
-- does make the reflow land in a single frame, but the growth still holds for
-- the whole 144ms of the shake, because the window stays detached for all of
-- it. Sampled at 25ms through a real shake:
--
--   jetbrains@857,51 844x1010 | kitty@6,51 845x1010      before
--   jetbrains@6,51 1695x1010 | kitty@-6,51 845x1010FLOAT  during
--   jetbrains@857,51 844x1010 | kitty@6,51 845x1010      after
--
-- 844 -> 1695, the whole work area, held for the entire shake. The claim that
-- follows -- that the growth is "entirely BEHIND our own window" -- is also
-- wrong: that is only true of the part overlapping our old slot. The rest of
-- a work-area-wide growth is plainly on screen, and it is the bug the user
-- reported with a screenshot.
--
-- THE CONSEQUENCE, as of 2026-10-02: this is FIXED, and not here. Every
-- compositor-side workaround failed (the full list is below and at
-- bumpRefusal), so the shake no longer detaches ANY window. A refusal now
-- hands the window's rect to the shell, which captures it, hides its PIXELS
-- with `set_prop opacity=0`, and vibrates the picture in a layer-shell
-- overlay. The window never leaves the tiler, so there is no hole, no
-- reflow, and nothing for the neighbour to grow into. The ordering note
-- below is kept because it explains why the float version was arranged the
-- way it was, but it no longer describes anything that happens.
--
-- The older reasoning, kept because it explains why the ordering was changed
-- in the first place: because of WHEN, not what. The tiler animates a reflow
-- over its own duration (windowsMove at the configured speed 4, a few hundred
-- ms). For those frames our window has not been raised and placed yet, so the
-- sibling is seen sliding leftward and growing -- and then our window lands on
-- top of it, hiding the growth, and on the restore it snaps back. A grow, then
-- a hide, then a shrink: read as "another app tried to take its place".
--
-- THE FIX IS THEREFORE ONE LINE OF ORDERING: the animation leaf goes off
-- BEFORE the float, not after it. With it already off, the sibling's reflow
-- lands in a single frame -- the same frame our window is raised in -- so
-- there is no window of time in which the growth is on screen. Nothing about
-- the geometry changes; only the frames in which it is observable do.
--
-- WHAT WAS TRIED AND REVERTED, so it is not tried again:
--   * pinning the sibling -- REFUSED on this build, "Window does not qualify
--     to be pinned" (verified twice);
--   * asking the sibling to shrink back -- impossible, once our window has
--     left the tiler there is no pair left to trade with (measured: it stayed
--     at 1695);
--   * pre-growing the sibling to the full work area so there is no hole --
--     this made things WORSE, not better. The resize is focus-scoped, so
--     asking the sibling for the full width actually resized the wrong window:
--     kitty took 1608 and jetbrains was squeezed to an 81px sliver. Reverted.
--   * holding the band (floating the neighbour too) -- stops the growth and
--     destroys the layout on restore. Reverted.
--
-- NOTE ON AN OLD CLAIM HERE. This comment used to say all sixteen `set_prop`
-- names were rejected, "Invalid prop name". That was WRONG -- a typo,
-- `hl.dsp.window.setProp` for `hl.dsp.window.set_prop`. The compositor
-- accepts opacity, alpha, noanim, noblur and others. `opacity` is what made
-- the graphical shake possible, and it is verified working: a grim capture of
-- a window's rect changes md5 under opacity=0 and returns byte-identical on
-- restore, WITH THE GEOMETRY AND FLOATING STATE UNCHANGED.

-- ═══ The refusal: float, vibrate, put back ═════════════════════════════
--
-- THE REAL WINDOW MOVES. That is deliberate, and it is a reversal of the
-- shell-overlay attempt below.
--
-- WHY. The overlay took a screenshot of the window, hid the real pixels with
-- `set_prop opacity=0`, and vibrated the picture in a layer-shell surface. It
-- worked -- verified, no neighbour ever grew -- but it could never be made to
-- FEEL right, and it glitched three separate ways across three attempts:
--
--   * the window was hidden before the ~500KB PNG had decoded, so bare desktop
--     showed through the window's own rect for a frame or two;
--   * gating that on Image.Ready did not help, because with synchronous
--     decoding "Ready" means DECODED, not PAINTED, so the hide still landed
--     before the overlay surface had mapped -- the same flash, inverted;
--   * even once correctly sequenced, a frozen still of a live window swapped in
--     and out of place reads as a broken display rather than a window
--     refusing something.
--
-- The last of those is the one that cannot be engineered away. A screenshot
-- swap is inherently a discontinuity, and a refusal that reads as a display
-- fault has failed at being a refusal.
--
-- So this is the compositor-side shake again: float, nudge left and right,
-- put back. Real pixels, real motion, no capture and no overlay -- and the
-- animation is exactly the one that was asked for.
--
-- THE PRICE, MEASURED AND NOT HIDDEN. Floating a tiled window hands its cell
-- to the band partner, which grows into the hole for as long as the window is
-- detached:
--
--   before    kitty@857,51 844x1010 | org.mozi@6,51 845x1010
--   detached  org.mozi@6,51 1695x1010 | kitty@-6,6 845x1055 FLOAT
--   restored  kitty@857,51 844x1010 | org.mozi@6,51 845x1010
--
-- 845 -> 1695, the whole work area, for the length of the shake. Re-measured
-- today rather than quoted from a note, because several other measurements in
-- this file turned out to be wrong.
--
-- WHY IT CANNOT BE SUPPRESSED. Every approach, re-tested today on a clean
-- two-window row:
--   * pin the neighbour -- "Window does not qualify to be pinned". Genuinely
--     refused for a TILED window; it only succeeds on an already-floating one.
--   * ask the neighbour to shrink -- impossible once we have left the tiler.
--   * hold the band (float the neighbour too) -- stops the growth and destroys
--     the layout on restore.
--   * `pin`, `noblur`, `noanim` and friends via set_prop -- none of them
--     constrain a reflow.
--
-- The overlay was the only thing that ever avoided the growth, and it could not
-- be made to look right. Given the choice between a correct-looking knock that
-- grows its neighbour for ~54ms and a glitch, the knock was asked for and the
-- growth is accepted.
--
-- NOT `local function bumpRefusal()`. `local function f` is sugar for
-- `local f; f = function...`, so it declares a SECOND local that SHADOWS the
-- forward declaration above instead of assigning to it, leaving the gesture's
-- upvalue nil forever ("attempt to call a nil value (upvalue 'bumpRefusal')").
-- A bare `function f()` assigns to the visible local, which is what
-- isDialogClass and attachFocusedFloat use and what this uses.
function bumpRefusal(direction)
    local ok, err = pcall(function()
        -- Re-entrancy: a second refusal mid-shake is dropped rather than
        -- queued, so a repeated swipe cannot leave a window stranded half way
        -- through its cycle.
        if vibrateRunning then return end
        local me = hl.get_active_window()
        -- No window, or a window we must not move: silent. The dialog check is
        -- FIRST, before anything is detached, so a polkit prompt or a file
        -- chooser is never made to move -- it is the last place to introduce
        -- motion, and a system prompt has no business twitching.
        if not me or not me.address then return end
        if isDialogClass(me.class or me.initialClass) then
            trace("refusal: dialog, staying quiet")
            return
        end

        local wasFloating = me.floating and true or false
        local ox, oy = me.at.x, me.at.y
        local ow, oh = me.size.x, me.size.y

        -- A tiled window is shivered by a relative RESIZE along the split it
        -- belongs to, never by floating it. Floating hands its cell to the
        -- neighbour for the duration of the shake, and un-floating then
        -- re-cuts the layout -- a refusal must not change the layout at all.
        -- Pick the axis that actually trades with a neighbour: side-by-side
        -- windows share a vertical band (x resize), stacked windows share a
        -- horizontal band (y resize).
        local axis = nil
        if not wasFloating and me.workspace and me.workspace.id then
            local horiz, vert = false, false
            for _, o in ipairs(fieldsInWorkspace(me.workspace.id)) do
                if o.address ~= me.address then
                    local yov = math.min(me.at.y + me.size.y, o.at.y + o.size.y)
                        - math.max(me.at.y, o.at.y)
                    local xov = math.min(me.at.x + me.size.x, o.at.x + o.size.x)
                        - math.max(me.at.x, o.at.x)
                    if yov > 20 then horiz = true end
                    if xov > 20 then vert = true end
                end
            end
            if horiz then axis = "x" elseif vert then axis = "y" end
        end
        local useResize = (not wasFloating) and axis ~= nil

        -- Focus before EVERY window dispatch. On this build the window
        -- dispatchers act on the FOCUSED window and ignore the address, so a
        -- move without a preceding focus is silently dropped -- measured: the
        -- same nudge that moved a window 6 -> 66 with a focus did nothing at all
        -- without one.
        local function focusBack()
            local w = hl.get_window("address:" .. me.address)
            if w then hl.dispatch(hl.dsp.focus({ window = w })) end
        end

        local function restoreAnim()
            hl.timer(function()
                -- `speed` is REQUIRED by hl.animation even when re-enabling,
                -- and these are the values hyprland/general.lua declares.
                pcall(function()
                    hl.animation({
                        leaf = "windowsMove", enabled = true, speed = 4,
                        bezier = "emphasizedDecel", style = "slide"
                    })
                end)
            end, { timeout = 60, type = "oneshot" })
        end

        -- Put the window back exactly where the layout wants it. Used on the
        -- normal exit AND on the error path. The beats sum to zero, so this is
        -- normally a no-op; the correction here covers a dropped beat.
        local function restore()
            pcall(function()
                focusBack()
                if useResize then
                    local cur = hl.get_window("address:" .. me.address)
                    if cur then
                        if axis == "x" then
                            local dx = cur.size.x - ow
                            if dx ~= 0 then
                                hl.dispatch(hl.dsp.window.resize({
                                    x = dx, y = 0, relative = true
                                }))
                            end
                        else
                            local dy = cur.size.y - oh
                            if dy ~= 0 then
                                hl.dispatch(hl.dsp.window.resize({
                                    x = 0, y = dy, relative = true
                                }))
                            end
                        end
                    end
                else
                    hl.dispatch(hl.dsp.window.move({ x = ox, y = oy }))
                    if not wasFloating then
                        hl.dispatch(hl.dsp.window.float({ action = "unset" }))
                    end
                end
                restoreAnim()
            end)
            vibrateRunning = false
        end

        hl.animation({ leaf = "windowsMove", enabled = false, speed = 1 })
        if not wasFloating and not useResize then
            -- Lone tiled window with no neighbour to trade with: the float
            -- path is layout-safe here because there is no other cell to
            -- reflow, and a relative move on a tiled window is ignored.
            hl.dispatch(hl.dsp.focus({ window = hl.get_window("address:" .. me.address) or me }))
            hl.dispatch(hl.dsp.window.float({ action = "set" }))
            hl.dispatch(hl.dsp.window.resize({ x = ow, y = oh }))
            hl.dispatch(hl.dsp.window.move({ x = ox, y = oy }))
        end

        vibrateRunning = true
        tracef("refusal: shiver on %s swipe, %d beats", tostring(direction), #VIBRATE_STEPS - 1)

        local i = 0
        local function step()
            i = i + 1
            -- VIBRATE_STEPS ends with a 0 terminator that is not a beat.
            if i >= #VIBRATE_STEPS then
                restore()
                return
            end
            focusBack()
            local delta = VIBRATE_STEPS[i]
            local okStep = pcall(function()
                if useResize then
                    hl.dispatch(hl.dsp.window.resize({
                        x = (axis == "x") and delta or 0,
                        y = (axis == "y") and delta or 0,
                        relative = true,
                    }))
                else
                    hl.dispatch(hl.dsp.window.move({
                        x = delta,
                        y = 0,
                        relative = true,
                    }))
                end
            end)
            if not okStep then
                trace("refusal: step FAILED: " .. tostring(okStep))
                restore()
                return
            end
            hl.timer(step, { timeout = VIBRATE_MS[i], type = "oneshot" })
        end
        step()
    end)
    if not ok then
        vibrateRunning = false
        trace("bumpRefusal FAILED: " .. tostring(err))
    end
end

-- ═══ 2/3 fingers left · right: REMOVED from here, on purpose ═══════════
--
-- These were global binds that fired the shell's modeNext/modePrev from
-- ANYWHERE on the desktop -- including while the cursor was over the island
-- or the popped-out card, BOTH of which consume the very same swipes
-- themselves (touchpad swipes of any finger count arrive on layer surfaces
-- as wheel events, and NowBar/NowBarPanel both classify and step on them).
-- The overlap meant one physical swipe over the island stepped TWO views:
-- once here, once in the shell.
--
-- The requested behavior is now exactly what the shell already implements:
--   * over the ISLAND  : 2- and 3-finger horizontal swipes flip the views
--                        (NowBar.qml's wheel handler, axis-locked, one
--                        step per gesture) -- works while hovering only,
--                        because that is where the surface is;
--   * inside the PANEL : the same, over the whole card (NowBarPanel.qml's
--                        wheel handler) -- 2 and 3 fingers alike;
--   * anywhere else    : horizontal 2/3-finger swipes do nothing. They
--                        stay free for future binds.
-- The modeNext/modePrev GlobalShortcuts and the panel's IPC stay registered
-- in the shell (they are harmless) -- only the compositor's duplicate
-- gesture bindings are gone.

hl.gesture({
    fingers = 4,
    direction = "left",
    mods = "SUPER",
    disable_inhibit = true,
    action = function() moveWindowToNeighbour(-1) end
})

hl.gesture({
    fingers = 4,
    direction = "right",
    mods = "SUPER",
    disable_inhibit = true,
    action = function() moveWindowToNeighbour(1) end
})

-- ═══ SUPER + four fingers DOWN: REMOVED (2026-10-16, requested) ═════════
--
-- This gesture opened the desktop overview with the desktop under the pointer
-- already IN HAND -- a lift, so moving the pointer carried a card and the next
-- click dropped it somewhere else. It is removed at the root rather than muted:
-- there is no `hl.gesture` for it any more, so a SUPER + four-finger swipe down
-- reaches nothing at all. The plain four-fingers-down below is untouched and
-- still the close-drag -- only the SUPER variant was ever bound here.
--
-- THE OTHER HALF OF THE SAME ASK. SUPER+Space raised the same lift (see the
-- note in custom/keybinds.lua and GlobalStates.superPressEdge), and that
-- request is removed too -- so NEITHER entry point grabs a desktop now. The grid
-- is still on SUPER+Tab, SUPER+Z and the bar's empty stretches, and a card can
-- still be rearranged by click-holding it; what no longer happens is a card
-- arriving in your hand just because the grid was opened.
--
-- The shell-side capability is deliberately left standing: the
-- `desktopOverviewGrab` global and the IPC `desktopOverview lift` both still
-- work, and a force-dispatch (`hyprctl dispatch
-- "hl.dsp.global('quickshell:desktopOverviewGrab')"`) still opens the grid
-- holding a card. What is gone is the INPUT that reached it -- putting it back
-- is one gesture block, and the ordering the lift depends on is documented
-- where it is implemented.

-- Four fingers down closes the focused window. The window follows your
-- fingers downward and only actually closes if you carry it past the commit
-- threshold; let go early and it springs back to where it was.
--
-- Implementation notes that matter (this build is unforgiving):
--   * HL.Window exposes NO writable position fields -- `win.x = ...` throws
--     "attempt to modify read-only hl object" on every gesture frame, which is
--     exactly the runtime-error flood an older version of this block produced.
--     Every interaction here therefore goes through DISPATCHERS:
--     hl.dsp.window.move({x=, y=, relative=true, address=}) and .close().
--   * Relative pixel moves only apply to FLOATING windows; the tiler owns a
--     tiled window's position and silently ignores them. So a TILED window is
--     floated at gesture start (remembering that we did) and follows the
--     fingers like any floating window; releasing early springs it back and
--     re-tiles it. A FULLSCREEN window (including the morphed settings /
--     task-manager window) is NOT moved at all (2026-10-24, requested: "when
--     dragging things on desktop apps they go from fullscreen to attached
--     windows. I dont want that"). It used to be detached -- un-fullscreened,
--     floated and pinned to the monitor rect so it could follow the fingers --
--     and that is what the user was seeing: any swipe, committing or not,
--     turned the app into a floating window for as long as the fingers were
--     down, and when the restore did not land it left it that way. Now the
--     window keeps its fullscreen state through the gesture and the swipe is
--     distance-only: far enough and it closes, short and nothing happens.
--   * The `windowsMove` animation is disabled while a follow-drag is active so
--     each per-frame move lands instantly (true 1:1), and re-enabled for the
--     spring-back so the return trip is a smooth animated settle for free.
--   * The little "this closes the app" hint you see while dragging is the
--     shell's own chip (GlobalStates); it keys off the window actually moving
--     past the screen edge, which the follow path produces.
-- (isTrayAppCls's FIRST reader was the fullscreen branch of the close-drag's
-- start: it kept a close-to-tray app fullscreen instead of flashing it out of
-- fullscreen for a swipe. That reader is gone for good -- since 2026-10-24 no
-- fullscreen window is un-fullscreened by the gesture at all -- but the
-- function is BACK as of 2026-10-27: smartClose() at the close-drag's finish
-- reads it again, for the report "whatsapp doesnt open / close from the
-- system tray icon when closing with 4 finger swipe like thunderbird discord
-- etc do. Fix it". Both functions live under the vault section below.)

local closeDrag = nil
-- windowsMove's live values cannot be read back (hl.get_config returns nil for
-- animation leaves), but the values that matter are defined in THIS config:
-- enabled, speed 4, emphasizedDecel, style slide (hyprland/general.lua, where
-- the leaf is declared). Re-applying the leaf therefore restores exactly what
-- the config says, whoever last touched it.
--
-- The speed was 3.0 here, which is NOT what the config declares: a four-finger
-- close-drag turned the user's snappier settle (4) into 3.0 permanently, and
-- nothing read it back to notice. Anything that restores this leaf -- this
-- function and the dead-edge pulse below -- must use the declared value.
local function restoreMoveAnim()
    hl.animation({ leaf = "windowsMove", enabled = true, speed = 4, bezier = "emphasizedDecel", style = "slide" })
end

-- ═══ Fullscreen -> anchored, played as a motion ═══════════════════════════
--
--
-- Leaving fullscreen is a geometry change, and this build has no `fullscreen`
-- animation leaf ("no such animation leaf") -- that is also what used to put
-- the red error badge on this config -- so the compositor simply puts the
-- window down wherever the layout says: a teleport. On the popup windows there
-- was a second jump on top of it (a 350ms float-toggle that re-tiled the
-- window), which is the "strict teleport glitch".
--
-- So the transition is played here instead, and played without the desktop
-- breathing underneath it: the window's destination is read from the layout,
-- the other tiled windows are pinned at the rects they are about to end up
-- with anyway, and the window itself is tweened from the fullscreen rect into
-- its slot on an ease-out. At the end every window rejoins the tiler at the
-- rect it already occupies.
-- BARE `function`: fills in the forward declaration above (see there).
function findWindow(addr)
    for _, w in ipairs(hl.get_windows() or {}) do
        if w.address == addr then return w end
    end
    return nil
end

-- ═══ Tray-managed apps: closed into the vault, not into the void ════════
--
-- RESTORED 2026-10-27, minimal and on the user's word: "whatsapp doesnt open
-- / close from the system tray icon when closing with 4 finger swipe like
-- thunderbird discord etc do. Fix it". The SHELL half of this mechanism was
-- never removed -- TrayApps.qml still parks and restores windows (verified
-- live the day this came back: its watcher parked a stray WhatsApp launch,
-- and `qs -c ii ipc call trayapps toggle "WhatsApp Desktop"` walked the window
-- back out), and config.json still carries the opt-in that its "Minimize to
-- tray" switch writes: tray.closeToTray = { "WhatsApp Desktop": true,
-- "org.mozilla.Thunderbird": false }. Only the compositor's half -- the swipe
-- actually parking instead of killing -- was missing, so every 4-finger close
-- threw WhatsApp away: window gone, and the shell's icon for it is window-
-- backed, so the icon went with it and there was nothing left to click.
--
-- What came back is exactly two functions and one call, all lifted from the
-- pre-2026-10-22 file where they had run for weeks:
--
--   * isTrayAppCls(cls) -- reads tray.closeToTray out of the real config.json.
--     Opt-in per class: only a class set true can take this branch, and any
--     read failure answers false, towards closing.
--   * isTrayAppMainWindow(w) -- is this the app's OWN window, not one it
--     opened (a compose, a message)? Only the main window may be parked; see
--     its comment, and TrayApps.qml's isPrimaryWindow for the shell's half of
--     the same rule.
--   * smartClose(addr)  -- focus the window, ONE move dispatch to
--     `special:tray`, return true. Focus-scoped like every window dispatcher
--     in this build (below), and with no verification loop of any kind: if
--     the move ever failed the window stays ON SCREEN, which is the safe
--     direction -- it can never hide a window nobody can get back.
--
-- What stays removed is everything the essay below records: the compositor
-- sweep, the permit file with its TTL, the shell re-assert on a timer, and
-- the park-verify-retry-close fallback (the piece that turned a park into a
-- QUIT). Those were a second watcher fighting the shell; TrayApps' own
-- watcher is the only one now, and this gesture neither verifies nor retries
-- nor falls back -- it parks, or it closes. Nothing in between.
--
-- SUPER+Q (custom/keybinds.lua) deliberately still closes for real: the
-- keybind is the hard close, the gesture is the minimize, and File > Quit in
-- the app still quits the app.

-- Is this window class opted into close-to-tray? Reads the REAL config.json
-- -- the file TrayApps persists its "Minimize to tray" switches into, and the
-- same file the shell's closeToTrayEnabled() reads: one source of truth for
-- both halves of the handshake. A class absent from the map is false, and so
-- is an unreadable file or a missing key: every failure path must fail
-- towards CLOSING the window.
function isTrayAppCls(cls)
    if not cls or cls == "" then return false end
    local ok, payload = pcall(function()
        local f = io.open(os.getenv("HOME") .. "/.config/illogical-impulse/config.json", "r")
        if f then local s = f:read("*a"); f:close(); return s end
        return nil
    end)
    if not (ok and payload) then return false end
    -- The bulk switch (settings: "All apps minimize to the tray") -- asked for
    -- 2026-11-29. It is the same opt-in for every class, and it has to be read
    -- here too or the page would show every app ticked while this gesture kept
    -- closing them. Read as a literal `true`, like the per-app map: anything
    -- else (absent, false, unreadable) falls through to the map, and then to
    -- CLOSING.
    if payload:match('"closeToTrayAll"%s*:%s*true') then return true end
    local object = payload:match('"closeToTray"%s*:%s*({[^}]*})')
    if not object then return false end
    local escaped = cls:gsub("([^%w])", "%%%1")
    return object:match('"' .. escaped .. '"%s*:%s*true') ~= nil
end

-- Is this the app's MAIN window -- the one whose close means "put the app
-- away" -- rather than a window the app opened FOR something?
--
-- A class is not a window. Thunderbird reports the same class
-- (org.mozilla.Thunderbird) for its 3-pane main window, for a compose window
-- and for a message opened in its own window -- measured live on this machine,
-- three windows of that one class, one of them a "Write: ..." compose sitting
-- in the tray vault because a close-drag parked it. Parking is an APP-level
-- permission, so without this test closing an email put the DRAFT in the tray:
-- off screen, indistinguishable from the app itself, and the user's report
-- ("it also does the same with its emails, those should act as actual
-- closing").
--
-- So: only the main window may take the park branch. Every child window of an
-- opted-in class closes for real, exactly like a window of any other app. The
-- shell draws the same line (TrayApps.qml's isPrimaryWindow, the other half of
-- this handshake) so the two can never disagree about which window the app is.
--
-- Thunderbird's own title is the discriminator: the main window ends in
-- "- Mozilla Thunderbird"; a compose ends in "- Thunderbird" ("Write:
-- <subject> - Thunderbird") and a message window likewise. A title matching
-- nothing is not the main window, so an unrecognised window CLOSES -- the same
-- fail-towards-closing direction as isTrayAppCls above.
function isTrayAppMainWindow(w)
    if not w then return false end
    local cls = w.class or w.initialClass or ""
    if not isTrayAppCls(cls) then return false end
    if cls == "org.mozilla.Thunderbird" then
        local title = w.title or ""
        return title:match("%-%s*Mozilla Thunderbird%s*$") ~= nil
    end
    return true
end

-- Park this window on the tray vault instead of closing it. Returns true when
-- the window was parked (the caller must NOT also close it), false when the
-- class is not opted in or this is one of the app's child windows (the caller
-- closes normally).
-- Do NOT call focusAddr() here: it is a `local function` declared further
-- down, so at this position in the file it resolves to a nil global and the
-- throw would abort the whole finish path -- no park, no close. Focus inline
-- via the window we already looked up.
function smartClose(addr)
    local w = findWindow(addr)
    if not w then return false end
    -- The class opt-in says the app MAY be put away; this says whether this
    -- window is the app. A compose or message window closes for real.
    if not isTrayAppMainWindow(w) then return false end
    -- The shell re-asserts the tray icon from the parked window (its
    -- liveRegistry is window-backed), and the icon's click runs
    -- TrayApps.toggle -> show(), which moves the window back and attaches it.
    hl.dispatch(hl.dsp.focus({ window = w }))
    -- ── Never park a FULLSCREEN or FLOATING window ────────────────────────
    -- The vault can be revealed (activating a window parked there opens the
    -- whole workspace), and a fullscreen window in it is a borderless app
    -- covering everything -- the "it opens up completely as fullscreen and
    -- stays that way" report. So the invariant is: a window goes into the
    -- vault looking like the window it is.
    --
    -- Unset FULLSCREEN first, with the mode it actually has (1 = maximized,
    -- 2 = fullscreen on this build; unsetting the wrong one stacks the two
    -- states), then un-float. Both dispatchers are focus-scoped, and the
    -- focus above is the window being parked. The unset and the move below
    -- are applied in the same dispatch burst, so no intermediate tiled frame
    -- is ever shown on screen.
    local fs = tonumber(w.fullscreen) or 0
    if fs ~= 0 then
        hl.dispatch(hl.dsp.window.fullscreen({
            mode = (fs == 1) and "maximized" or "fullscreen", action = "unset" }))
    end
    if w.floating then
        hl.dispatch(hl.dsp.window.float({ action = "unset" }))
    end
    hl.dispatch(hl.dsp.window.move({ workspace = "special:tray", follow = false }))
    return true
end

-- ═══ No per-app sweep mechanism, by request (2026-10-22) ════════════════
--
-- The sweep-and-veto half below was REMOVED, deliberately, and stays out (the
-- park/restore above is the shell's own still-running vault plus this
-- gesture's one-line move -- none of the machinery this essay is about).
-- What was removed: everything between here and the old `rectOf` helper that
-- implemented "closing some apps minimises them to a tray instead of
-- closing": a compositor sweep that watched the desktop and pulled windows
-- off it, a permit file with a TTL, a shell-side re-assert on a timer, and a
-- park-verify-retry-close routine for the close gesture.
--
-- It is gone because it never worked, and because the way it failed was the
-- real problem. It did not fail as one bug: it failed as a SHAPE. Making one
-- app's close mean something different from every other app's required a
-- second process to hold a veto over what the first process put on screen,
-- synchronised through files with timestamps and timers measured in
-- milliseconds. Every mechanism that required was another chance for the two
-- processes to disagree, and the disagreements were silent -- every one of
-- them reached the user as the same sentence: "the four-finger swipe down
-- does not work".
--
-- Two of the failures were self-inflicted, which is the part worth recording.
-- A park-verification helper read the wrong field on a window object and
-- concluded every park had failed, so a fallback that CLOSED the window ran
-- instead -- which on Linux is a quit: the gesture the user made to PRESERVE a
-- mail client destroyed it. Then a diagnostic log line formatted a float with
-- an integer specifier, which is a hard error in Lua 5.3+, and it threw inside
-- the gesture's end callback and took the close down with it. Both fixes were
-- worse than the bug they replaced, and both were introduced while fixing the
-- original problem. A mechanism this entangled cannot be debugged by editing
-- it; it has to be taken out.
--
-- The replacement is the thing that was wanted in the first place: Thunderbird
-- is a normal desktop app. It opens, tiles, fullscreens, swipes and closes
-- exactly like everything else, with no tray icon and nothing special about
-- it. If a future Thunderbird ships a real Linux tray icon, it will appear in
-- the tray the ordinary way, as a StatusNotifier item, with no compositor-side
-- help -- which is how every other tray icon on this desktop works.


local function rectOf(w)
    if not w or not w.at or not w.size then return nil end
    return { x = w.at.x, y = w.at.y, w = w.size.x, h = w.size.y }
end

local function sameRect(a, b)
    if not a or not b then return false end
    return math.abs(a.x - b.x) < 3 and math.abs(a.y - b.y) < 3
        and math.abs(a.w - b.w) < 3 and math.abs(a.h - b.h) < 3
end

-- ═══ Window operations here are FOCUS-SCOPED, not address-scoped ══════════
--
-- Verified live in this build: the window dispatchers IGNORE an `address`
-- argument and act on the FOCUSED window. `float({ action = "set", address = A })`
-- floated a different window, and the placeWindow() below moved whatever held
-- focus instead of the window it named. That is why the fullscreen -> anchored
-- glide was heavy AND came to rest somewhere else: its per-frame absolute
-- resize was landing on a TILED window (the focused one), and an absolute
-- resize on a tiled window is a SPLIT-RATIO change -- so each of the ~28 frames
-- re-laid-out the whole workspace and rewrote the tree the window was about to
-- rejoin, which is why the desktop's windows also shifted.
--
-- `hl.dsp.focus({ window = <object> })` DOES work (verified: after focusing a
-- window by object, a plain float/resize/move acted on it). So every operation
-- below is "focus the window, then dispatch", and the focus goes back
-- afterwards.
local function focusAddr(addr)
    local w = findWindow(addr)
    if not w then return nil end
    hl.dispatch(hl.dsp.focus({ window = w }))
    return w
end

-- Plain move+resize: acts on the focused window (see the note above).
local function placeFocused(r)
    hl.dispatch(hl.dsp.window.resize({ x = r.w, y = r.h }))
    hl.dispatch(hl.dsp.window.move({ x = r.x, y = r.y }))
end

-- BARE `function`, and `findWindow` likewise below: both have forward
-- declarations above, and only a bare `function` fills them in. `local
-- function` would shadow the declaration and leave the promotePopup call
-- sites nil. There is now a mechanical check for this shape in the file's
-- notes below.
local function isFloating(addr)
    local w = findWindow(addr)
    return (w and w.floating and true) or false
end

-- Explicit float state, never a toggle, and only reported successful when the
-- window is VERIFIED to be in that state afterwards.
function setFloat(addr, on)
    if isFloating(addr) == on then return true end
    if not focusAddr(addr) then return false end
    hl.dispatch(hl.dsp.window.float({ action = on and "set" or "unset" }))
    return isFloating(addr) == on
end

-- ═══ The per-desktop float mode is GONE (2026-11-19) ═══════════════════
--
-- SUPER+D used to detach every window on the current desktop and tell the
-- shell to light a 7px dot while that desktop was in the mode. Removed by
-- request: the dot was wrong more often than it was right, and pressing the
-- key a second time re-tiled the windows wherever they had last been dragged
-- instead of putting them back where they were. The keybind is now unbound
-- (custom/keybinds.lua) and the badge is gone from the shell.
--
-- Nothing else used this: setFloat above is the one explicit
-- float/unfloat helper the rest of the config shares.

-- ═══ "This float was not meant to be one" ═════════════════════════════
--
-- REQUESTED: a three-finger swipe in ANY direction, or four fingers up,
-- ATTACHES the focused window when it is floating and is not one of the
-- windows that is SUPPOSED to float. The gesture is the user's verdict on
-- the window ("this is an app, put it in the layout"), and a verdict is
-- worth more than a rule: no amount of class matching can know that the
-- Brave window which opened itself at 1334x789 is a second browser window
-- and not a picture-in-picture.
--
-- WHY A GESTURE AND NOT A RULE
-- -----------------------------
-- Because the compositor cannot tell the two apart, and neither can a class
-- list. The catch-all in rules.lua already forces float=false for every
-- class, and the windows that still arrive floating are exactly the ones
-- that asked to be (Electron, AppImage, a browser's own popup). That is why
-- the ONLY way to separate "app that should tile" from "popup that should
-- float" is to be told. This is that signal.
--
-- WHAT COUNTS AS A REAL POPUP (and is therefore left alone)
-- ----------------------------------------------------------
-- The exemption list is not invented here. It is read back out of the float
-- rules in rules.lua, so the gesture can never attach a window that a rule
-- deliberately floated:
--
--   * dialogs, portals, polkit agents   -- isDialogClass
--   * the file chooser / "wants to open or save" prompts (by title)
--   * picture-in-picture and the screen-sharing indicator (by title)
--   * the wallpaper theatre              (by title)
--   * Bitwarden's small utility panel   (by class)
--   * the KEYBOARD charge-limit prompt      (by title)
--
-- A dialog that attached would be the worst possible outcome: a system
-- password prompt dropped into the tiling layout with no way back. So the
-- dialog check runs FIRST and returns before anything else is considered.
--
-- WHY IT REPORTS rather than acting, and why the callers consume it
-- -----------------------------------------------------------------
-- Returns true only when it actually attached something. Every gesture that
-- calls it does `if attachFocusedFloat() then return end`, so a swipe over
-- an ordinary tiled window -- the overwhelmingly common case -- falls
-- straight through to the gesture's real behaviour, unchanged. Only a
-- genuine float costs a round trip, and that is one focus and one float
-- dispatch.
function attachFocusedFloat(fromPointer)
    local w = hl.get_active_window()
    -- A swipe acts on the window under the POINTER (FIELD_SWIPE does the
    -- same), so a floating popup there is the popup the gesture means even
    -- when the focused window is a tiled one. Only fall back when the focused
    -- window is not itself floating: a focused float keeps priority.
    if fromPointer and windowUnderCursor and (not w or not w.floating) then
        local under = windowUnderCursor()
        if under and under.floating and under.address then w = under end
    end
    if not w or not w.floating then return false end
    local cls = w.class or w.initialClass
    local title = tostring(w.title or "")
    -- ── A LIVE COVER IS NOT AN ACCIDENTAL FLOAT ──────────────────────────
    --
    -- Checked FIRST, before the dialog exemptions, and it is not a nicety:
    -- the float this gesture was about to undo is the one cover.enter() makes
    -- on purpose ("fill the screen", custom/cover.lua), and setFloat(...,
    -- false) on a covered window is the worst of both worlds -- the cover is
    -- gone (the tiler re-tiles the window), but the module still THINKS it is
    -- covering: its memory is not cleared and the bar's strip is never handed
    -- back through the module's own pairing. That is one of the enter/exit
    -- imbalances the bar has to defend against by itself (see Bar.qml's long
    -- note on the flag: "a compositor module whose enter/exit pairs
    -- demonstrably do not balance"), and it costs the user a wasted SUPER+F
    -- press -- owns() reads the stale memory, so the next press "exits" a
    -- cover that is no longer there.
    --
    -- MEASURED, and this is how the gesture behaved before this branch:
    --
    --   09:45:53 attach-gesture: attaching discord "#casual-chats …"
    --   09:45:53 4f-up finish: swipe belonged to the attach
    --
    -- A four-finger-up swipe over a window that had just been covered
    -- un-floated it (no exit line in /tmp/hypr-cover.log) -- i.e. the
    -- touchpad's own face of the "fills the screen" action destroyed the
    -- cover made a moment earlier.
    --
    -- Exiting through the module is the same thing the keyboard does: the
    -- remembered slot is restored, the strip goes back only when nothing else
    -- is covering, and the memory is cleared so the NEXT press enters again.
    -- The gesture becomes a clean toggle, which is what a swipe over a
    -- covered window should be.
    --
    -- Before the dialog test deliberately: a COVERED dialog (the user can
    -- cover one with SUPER+F like anything else) must go back to being the
    -- float the rules gave it, never into the tiling layout -- which is what
    -- setFloat(false) would have done to it at the bottom of this function.
    if cover and cover.owns and cover.owns(w) then
        tracef("attach-gesture: exiting the cover on %s \"%s\"", tostring(cls), title)
        cover.exit(w)
        return true
    end
    -- Dialogs first, and alone. See above: this is the one case where
    -- attaching is actively harmful.
    if isDialogClass(cls) then return false end
    -- The rest of the deliberate floats, by title.
    --
    -- The ANCHORING is copied from the float rules in rules.lua rather than
    -- invented, and it is stricter than a substring test on purpose. A loose
    -- test was measured wrong in both directions on a table of real window
    -- titles: a substring "wallpapers" refused to attach an editor with the
    -- tab "wallpapers/main.qml" open, and a substring "save as" refused to
    -- attach a browser sitting on the web.dev page "How to save as a service
    -- worker". Here a false positive is worse than in rules.lua: a rule that
    -- floats a browser page by mistake is invisible, but a gesture that
    -- refuses to attach one leaves a window the user cannot get into the
    -- layout at all, which is the exact complaint this gesture exists for.
    --
    -- So: the trigger must be at the START of the title (as
    -- `^(Open File|Select a File|...)(.*)$` is), AND what follows it must not
    -- look like a file path or a lower-case continuation. The second half is
    -- what separates the real dialog "Authenticate" from the editor tab
    -- "authenticate/Auth.kt" -- the same word, the same start, opposite
    -- meaning, and only the character after it tells them apart.
    local lt = title:lower()
    local function leadsWithDialogWord(word)
        if lt:sub(1, #word) ~= word then return false end
        local rest = lt:sub(#word + 1)
        -- End of title, or a space/punctuation that a dialog title uses.
        -- A "/" continues a PATH and a lower-case letter continues a
        -- SENTENCE, and both mean this is an ordinary window.
        if rest == "" then return true end
        local c = rest:sub(1, 1)
        if c == "/" then return false end
        if c:match("%l") then return false end
        return true
    end
    if leadsWithDialogWord("open file") then return false end
    if leadsWithDialogWord("select a file") then return false end
    if leadsWithDialogWord("open folder") then return false end
    if leadsWithDialogWord("save as") then return false end
    if leadsWithDialogWord("file upload") then return false end
    if leadsWithDialogWord("choose wallpaper") then return false end
    if leadsWithDialogWord("library") then return false end
    if leadsWithDialogWord("authentication required") then return false end
    if leadsWithDialogWord("authenticate") then return false end
    -- Anchored at the END, like `^(.*)(wants to save|wants to open)$`.
    if lt:find("wants to save$") then return false end
    if lt:find("wants to open$") then return false end
    -- Anchored at both ends, like `^Change charge limit$`.
    if lt == "change charge limit" then return false end
    -- Unanchored in the rule too: `.*is sharing (a window|your screen).*`
    if lt:find("is sharing a window", 1, true) then return false end
    if lt:find("is sharing your screen", 1, true) then return false end
    -- Picture-in-picture, anchored at the start, in the spellings apps
    -- actually use. The rule is `^([Pp]icture[-\s]?[Ii]n[-\s]?[Pp]icture)`:
    -- a hyphen OR a space (or nothing) between the words, which covers
    -- "Picture-in-Picture", "Picture in Picture" and "PictureinPicture".
    if lt:match("^picture[%s-]?in[%s-]?picture") then return false end
    -- Exact, like `^(Wallpapers)$` -- the wallpaper theatre is the only
    -- window with this title, and a loose match here would refuse to attach
    -- any editor or browser that merely has the word in a tab or a path.
    if lt == "wallpapers" then return false end
    -- Bitwarden floats on purpose (rules.lua) -- it is a utility panel, not
    -- a document, and stretching it across the layout is the bug that rule
    -- exists to prevent.
    if cls and tostring(cls):lower():find("bitwarden", 1, true) then return false end
    -- Our own shell surfaces are not app windows.
    if cls == "org.quickshell" then return false end
    if not w.address then return false end
    -- tracef, not trace, per the rule at its definition: this line is built
    -- from window fields, and a value that cannot be formatted must degrade
    -- to a placeholder rather than abort the attach.
    tracef("attach-gesture: attaching %s \"%s\"", tostring(cls), title)
    return setFloat(w.address, false)
end

-- ── Fullscreen demote, for the sweep ─────────────────────────────────
-- Thunderbird keeps arriving FULLSCREEN when the launcher opens it (either
-- kind: compositor fullscreen 1/2, or the client-requested kind, which the
-- stub calls fullscreenClient). attachSweep used to handle only the FLOAT
-- half; a fullscreen window is tiled, so the floating branch never matched
-- and nothing demoted it. The demote follows the same focus-then-verb-and-
-- verify contract as setFloat, and it demotes each window ONCE: a user who
-- fullscreens the app deliberately afterwards is respected -- the marker is
-- set only after a VERIFIED demote, so a dropped dispatch retries instead
-- of leaving the window stuck.
local demotedFullscreen = {}
-- A USER-REQUESTED fullscreen outlives the launcher demote. The demote below
-- exists for windows that ARRIVE fullscreen from a launch (Thunderbird), so
-- it runs once per window and only during the launch window. But the user
-- can fullscreen a launched app THEMSELVES (SUPER+ALT+Space on Discord, F11
-- in Thunderbird) while that window is still inside the 45s launch window --
-- and the sweep then tore it straight back down (measured: fs=2 -> fs=0 one
-- second after the dispatch), which is the "can't fullscreen Thunderbird or
-- Discord" report. There is no fullscreen event the sweep could subscribe
-- to on this build, so instead the sweep itself reconciles against the live
-- client list: sweepFullscreenMarks() ADopts every address the list reports
-- CURRENTLY fullscreen and drops the marks that no longer are. Adopting is
-- the whole trick: by the time the sweep wants to demote "an arrival
-- fullscreen", the same read already told it the fullscreen is THERE NOW,
-- and a fullscreen the user took hand-removed nothing -- it is simply on the
-- list, so it is adopted and respected. A fullscreen the APP closed itself
-- stops being on the list, so its protection lapses and the sweep resumes
-- its usual once-per-window demote for any future ARRIVAL fullscreen; the
-- demote's own table (demotedFullscreen) is untouched by any of this.
-- Protected only while the window holds the state, so nothing accumulates.
local userFullscreen = {}
local function sweepFullscreenMarks(all)
    local current = {}
    for _, win in ipairs(all or {}) do
        if (win.fullscreen or 0) ~= 0 or (win.fullscreenClient or 0) ~= 0 then
            current[win.address or ""] = true
        end
    end
    -- Drop marks for fullscreen states that are gone...
    for addr in pairs(userFullscreen) do
        if not current[addr] then userFullscreen[addr] = nil end
    end
    -- ...and ADOPT every fullscreen that is live right now (covers user
    -- fullscreens taken outside anything this file could hook, including
    -- client-side F11 and the generic SUPER+ALT+Space bind).
    for addr in pairs(current) do userFullscreen[addr] = true end
end
-- Optional eager marking hook for callers that know a fullscreen dispatch is
-- about to land; the sweep's adopt makes this redundant, kept for clarity.
local function markUserFullscreen(addr)
    if addr then userFullscreen[addr] = true end
end
local function isFullscreened(w)
    return (w.fullscreen or 0) ~= 0 or (w.fullscreenClient or 0) ~= 0
end
local function demoteFullscreen(addr)
    local w = findWindow(addr)
    if not w or not isFullscreened(w) then return end
    if not focusAddr(addr) then return end
    -- 1 = maximized, 2 = fullscreen on this build; unsetting the wrong mode
    -- on a maximized window would stack the two states (see the phase-5
    -- note in services/TrayApps.qml for the measured behaviour).
    local mode = ((w.fullscreen or 0) == 1) and "maximized" or "fullscreen"
    hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "unset" }))
    local after = findWindow(addr)
    if after and not isFullscreened(after) then
        demotedFullscreen[addr] = true
    end
end

local function monitorRectOf(w)
    local mon = w and w.monitor
    local scale = (mon and mon.scale) or 1
    if scale <= 0 then scale = 1 end
    return {
        x = (mon and mon.x) or 0,
        y = (mon and mon.y) or 0,
        w = math.floor(((mon and mon.width) or 1410) / scale + 0.5),
        h = math.floor(((mon and mon.height) or 940) / scale + 0.5),
    }
end

-- (A `anchorPins` / unpinWindows() mechanism used to live here: during the
-- fullscreen -> anchored glide it floated every other window on the workspace
-- and pinned it at the rect it was going to end up with anyway, so the freed
-- slot could not make the desktop breathe mid-glide. It worked and it was
-- expensive -- floating a window takes it out of the tiler, so each pin was a
-- full workspace re-layout plus a resize and a move, and each release another
-- re-layout: with two neighbours that is ~6 relayouts (and ~6 full-screen
-- re-renders, blur included) around a 200ms animation. Removed. The tiler now
-- reflows once at the start of the glide -- animated by windowsMove, which is
-- still enabled at that point -- which is both cheaper and smoother than
-- holding windows still and putting them back.

-- Landing: the neighbours rejoin the tiler first, then this window. Dwindle
-- inserts a window NEXT TO the one that is focused, so the neighbour nearest
-- the slot we want is focused first -- that is what makes the window come to
-- rest where it started instead of wherever the tree happened to be. If the
-- tree still puts it on the wrong side, one swap in that direction fixes it.
local function land(addr, dest, wasActive)
    local w = findWindow(addr)
    local wsId = w and w.workspace and w.workspace.id
    local best, bestD = nil, math.huge
    for _, other in ipairs(hl.get_windows() or {}) do
        if other.address ~= addr and other.workspace and other.workspace.id == wsId then
            local r = rectOf(other)
            if r then
                local d = math.abs((r.x + r.w / 2) - (dest.x + dest.w / 2))
                    + math.abs((r.y + r.h / 2) - (dest.y + dest.h / 2))
                if d < bestD then best, bestD = other.address, d end
            end
        end
    end
    if best then focusAddr(best) end
    focusAddr(addr)
    hl.dispatch(hl.dsp.window.float({ action = "unset" }))

    -- Did it come to rest where it belongs? Checked a beat later, because the
    -- tiler's geometry for a window that has just rejoined is not readable in
    -- the same frame -- acting on that stale rect would swap a window that was
    -- already in the right place. And the tolerance is generous (80px) for the
    -- same reason: the fallback is here for "the tree put it on the other
    -- side", not for a few pixels of gap.
    local check = function()
        local now = rectOf(findWindow(addr))
        if now and not sameRect(now, dest) then
            local dx = (dest.x + dest.w / 2) - (now.x + now.w / 2)
            local dy = (dest.y + dest.h / 2) - (now.y + now.h / 2)
            local dir
            if math.abs(dx) > math.abs(dy) then
                if dx < -80 then dir = "l" elseif dx > 80 then dir = "r" end
            else
                if dy < -80 then dir = "u" elseif dy > 80 then dir = "d" end
            end
            if dir then
                focusAddr(addr)
                hl.dispatch(hl.dsp.window.swap({ direction = dir }))
            end
        end
        if wasActive and wasActive.address ~= addr then
            hl.dispatch(hl.dsp.focus({ window = wasActive }))
        end
    end
    hl.timer(check, { timeout = 90, type = "oneshot" })
    restoreMoveAnim()
end

-- `forceTile`: the popup windows, which must come to rest in the layout (that
-- is what "anchored with the other desktop apps" means for them). A normal app
-- is left in whatever state it returns to -- tiled if it was tiled, floating at
-- its own rect if it was floating.
local function anchoredTransition(addr, forceTile)
    local w = findWindow(addr)
    if not w then return end
    local from = monitorRectOf(w)
    local wasActive = hl.get_active_window()
    -- The slot the window had BEFORE it went fullscreen (recorded by
    -- popup.rememberSlot at the moment it left the desktop). That -- not
    -- whatever the tiler decides afterwards -- is where "anchored" means.
    local dest = popup.slotOf(addr)

    if not focusAddr(addr) then return end
    -- Leave whatever expanded state the window is ACTUALLY in. The numeric
    -- fullscreen is 1 = maximized, 2 = fullscreen (probed on this build);
    -- toggling "fullscreen" on a maximized window would stack a real
    -- fullscreen ON TOP of the maximize -- the app's tabs would vanish on
    -- the way OUT of the anchored transition, exactly backwards.
    hl.dispatch(hl.dsp.window.fullscreen({
        mode = ((w.fullscreen or 0) == 2) and "fullscreen" or "maximized",
        action = "toggle" }))

    -- ═══ The window must NEVER be left floating ═══════════════════════════
    --
    -- "Sometimes, coming out of fullscreen does not show the other desktop
    -- apps" is this: the glide floats the window and resizes it, frame by
    -- frame, on its way back to its slot. If it is cut short -- a second
    -- gesture, a workspace switch, a reload, a throw anywhere in the frame
    -- chain -- the window keeps the FLOAT and the fullscreen-sized rect it
    -- had mid-glide, and a floating window that covers the whole monitor
    -- hides every other app behind it. The old safety net only restored the
    -- move ANIMATION; nothing ever put the window back in the layout.
    --
    -- `release()` is the one way out, and every exit from here goes through
    -- it: it re-tiles the window, restores the animation, and hands focus
    -- back. land() calls it on the happy path; the watchdog below calls it if
    -- land() never arrives.
    local released = false
    local function release(why)
        if released then return end
        released = true
        restoreMoveAnim()
        -- Only ever re-tile OUR window, and only if it is still floating: a
        -- window the user has since deliberately floated again must be left
        -- alone.
        local cur = findWindow(addr)
        if cur and cur.floating then
            focusAddr(addr)
            hl.dispatch(hl.dsp.window.float({ action = "unset" }))
        end
        if wasActive and wasActive.address ~= addr then
            hl.dispatch(hl.dsp.focus({ window = wasActive }))
        end
    end

    -- ═══ Everything below waits ONE frame, and that is a bug fix ═══════════
    --
    -- Dispatchers are QUEUED: reading a window in the same Lua tick as the
    -- dispatch that changed it returns the state from BEFORE it. That is what
    -- made this transition unreliable. setFloat() dispatched the float and then
    -- re-read the window in the same tick, saw the pre-dispatch state, decided
    -- the float had failed and fell back to a plain cut -- so roughly whenever
    -- the timing went the wrong way, swiping up looked like it did nothing at
    -- all ("sometimes the windows are not reacting to my 4 finger swipe up").
    --
    -- One frame (16ms) is invisible, and it makes every read below true: the
    -- un-fullscreen has been applied, the window is back in the layout looking
    -- for a slot, and the float state setFloat() reports is the real one.
    local function begin()
    -- pcall because a throw in here used to skip every remaining step --
    -- including the re-tile. A throw must still leave the desktop sane.
    local ok, err = pcall(function()
    local after = findWindow(addr)
    if not after then return end

    -- No remembered slot (a window that has never been anchored): ask the
    -- layout instead, by letting it rejoin the tiler once and reading the rect
    -- it is given.
    if not dest then
        -- Re-attach for EITHER reason. `forceTile` is the caller's explicit
        -- request; the other reason is a window that is floating and is not a
        -- dialog, which is a popup the user just gave the whole screen and
        -- has now taken back. Coming out of fullscreen is a decision to keep
        -- the window, so it lands in the layout rather than floating over
        -- everything at its fullscreen rect -- the "floating window covering
        -- the monitor hides every other app" failure this function exists to
        -- prevent. Dialogs are excluded inside promotePopup.
        local wantTile = forceTile
        if not wantTile and after.floating
            and not isDialogClass(after.class or after.initialClass) then
            wantTile = true
        end
        if wantTile and setFloat(addr, false) then
            dest = rectOf(findWindow(addr))
        else
            dest = rectOf(after)
        end
        if not dest then return end
    end

    -- Performance mode: no motion at all -- the window is simply back on the
    -- desktop. That is the point of the mode: this transition costs a handful
    -- of dispatches per frame normally, and one toggle here.
    if performance.performance then
        if forceTile then setFloat(addr, false) end
        if wasActive and wasActive.address ~= addr then
            hl.dispatch(hl.dsp.focus({ window = wasActive }))
        end
        return
    end

    -- Already there (a window that was never really moved): nothing to play,
    -- but a popup window still has to end up IN the layout.
    if sameRect(from, dest) then
        if forceTile then setFloat(addr, false) end
        return
    end

    -- Never tween a window that is not VERIFIED floating (see the note above):
    -- a tween frame is an absolute resize, and on a tiled window that is a
    -- split-ratio change -- the workspace would be rearranged instead of
    -- animated. If it will not float, it stays exactly as the layout put it:
    -- a plain cut, never damage.
    if not setFloat(addr, true) then
        if forceTile then setFloat(addr, false) end
        return
    end
    placeFocused(from)

    -- One glide, on THIS window.
    --
    -- 10 frames on 16ms ticks (~160ms) rather than 12: this is dispatch-bound
    -- work (two dispatches and a re-draw per frame), so the shorter the glide
    -- the less of the frame budget it eats, and easeOutCubic reads the same at
    -- either length.
    hl.animation({ leaf = "windowsMove", enabled = false, speed = 1 })
    local frames, i = 10, 0
    local function tick()
        i = i + 1
        -- Every frame dispatches on the FOCUSED window (see the note above),
        -- so if focus was stolen -- a notification, a click, another gesture
        -- -- the resize and move would land on a TILED window instead, which
        -- is a split-ratio change: the workspace rearranges itself mid-glide
        -- and the window we are animating keeps its fullscreen float. Take
        -- the window back first, and if it cannot be had, stop the glide and
        -- let the watchdog put things right.
        if not focusAddr(addr) then
            release("lost-focus")
            return
        end
        local t = i / frames
        local e = 1 - (1 - t) * (1 - t) * (1 - t) -- easeOutCubic
        placeFocused({
            x = math.floor(from.x + (dest.x - from.x) * e + 0.5),
            y = math.floor(from.y + (dest.y - from.y) * e + 0.5),
            w = math.floor(from.w + (dest.w - from.w) * e + 0.5),
            h = math.floor(from.h + (dest.h - from.h) * e + 0.5),
        })
        if i < frames then
            hl.timer(tick, { timeout = 16, type = "oneshot" })
        else
            land(addr, dest, wasActive)
            release("landed")
        end
    end
    hl.timer(tick, { timeout = 16, type = "oneshot" })
    -- The watchdog. The normal path is ~160ms, so 900ms is generous; this
    -- exists purely for the paths that never reach land() -- a reload, a
    -- workspace switch, an app closing, a throw above. It restores the move
    -- animation AND puts the window back in the layout, which is the part the
    -- old net was missing and the part that was hiding the desktop.
    hl.timer(function() release("watchdog") end, { timeout = 900, type = "oneshot" })
    end)
    if not ok then
        -- Named rather than swallowed: see the trace note above. Written to a
        -- file, because print() from this VM never reaches hyprland.log.
        trace("anchoredTransition FAILED: " .. tostring(err))
        release("throw")
        return
    end
    end
    hl.timer(begin, { timeout = 16, type = "oneshot" })
end

-- ── Which window a swipe belongs to: the one under the POINTER ───────────
-- REQUESTED (2026-10-27): "popup windows can be closed with 4 finger swipe
-- down and not the window behind it -- the action is triggered for the desktop
-- app which the mouse is on (which is selected)".
--
-- It used to be hl.get_active_window(): the swipe dismissed whatever held
-- FOCUS. A popup is exactly the case where that is the wrong window -- a
-- dialog, or an app's second window that this config floats and centres (the
-- popup classifier above) -- because a popup can be up while focus still sits
-- on the window BEHIND it, and then the swipe closed the window the popup was
-- covering. The pointer is the honest answer to "which window am I
-- dismissing": it is the one the user is pointing at, and it is what the
-- gesture means on every other desktop.
--
-- Fails OPEN: an unreadable pointer, or no window under it (the bar, a shell
-- panel, the gap between two floats), returns nil and the caller keeps the
-- focused window -- exactly the behaviour that was there before.
--
-- Fullscreen counts (it is what the pointer is on when one is up), and a float
-- beats a tile, because the float is drawn above the tiled layer -- which is
-- the whole reason a popup is a popup. Among equals the most recently focused
-- window wins, which is the closest thing this API offers to z-order.
windowUnderCursor = function()
    -- Every read here is guarded, for the reason cursorHold's note gives: this
    -- runs inside a gesture callback, and an exception on any line of it is the
    -- whole close-drag failing, not a missing log line. A pointer position or
    -- window list this build cannot produce has to read as "unknown", which
    -- the caller treats as "keep the focused window".
    local okPos, x, y = pcall(cursorXY)
    if not okPos or not x or not y then return nil end
    local okMon, mon = pcall(hl.get_monitor_at_cursor)
    if not okMon then mon = nil end
    -- Only the workspaces the pointer's monitor is SHOWING. A window on any
    -- other workspace is not on screen however neatly its old rect contains
    -- the point: hidden workspaces keep their geometry.
    local wsId, spId = nil, nil
    if mon then
        if mon.active_workspace then wsId = mon.active_workspace.id end
        if mon.active_special_workspace then spId = mon.active_special_workspace.id end
    end
    -- `hl.get_monitor_at_cursor` can be missing or not carry workspaces on
    -- this build (measured: the pointer lookup matched a window on ANOTHER
    -- workspace, because with no ids every window was treated as shown).
    -- Fall back to the active workspace, and if that is unknown too, match
    -- nothing -- the caller then keeps the focused window.
    if not wsId then
        local okAws, aws = pcall(hl.get_active_workspace)
        if okAws and aws and aws.id then wsId = aws.id end
    end
    local okWins, wins = pcall(hl.get_windows)
    if not okWins or type(wins) ~= "table" then return nil end
    local best, bestRank, bestOrder = nil, -1, -1e9
    for _, w in ipairs(wins) do
        if w.mapped ~= false and w.hidden ~= true and w.at and w.size then
            local wid = w.workspace and w.workspace.id
            local shown = (w.pinned and true)
                or (wid ~= nil and ((wsId ~= nil and wid == wsId)
                    or (spId ~= nil and wid == spId)))
            if shown then
                local wx = tonumber(w.at.x) or 0
                local wy = tonumber(w.at.y) or 0
                local ww = tonumber(w.size.x) or 0
                local wh = tonumber(w.size.y) or 0
                if ww > 0 and wh > 0
                    and x >= wx and x <= wx + ww
                    and y >= wy and y <= wy + wh then
                    local rank = 1
                    if (tonumber(w.fullscreen) or 0) ~= 0 then
                        rank = 3
                    elseif w.floating then
                        rank = 2
                    end
                    local order = tonumber(w.focus_history_id) or 0
                    if rank > bestRank or (rank == bestRank and order > bestOrder) then
                        best, bestRank, bestOrder = w, rank, order
                    end
                end
            end
        end
    end
    return best
end

-- ── How far the fingers must travel before the window follows ───────────
-- The delay exists so palm/grip noise under libinput's gesture detection does
-- not drag a window, and it is expressed as a share of the SCREEN -- but the
-- units have to match the thing it is compared against.
--
-- THEY DID NOT (fixed 2026-12-01). A gesture's `delta` arrives in LOGICAL
-- pixels while `screenH` is the frame buffer's (1600 on this panel), so a 6%
-- dead zone meant 96 LOGICAL px, i.e. 9% of the visible screen instead of the
-- 6% intended. Measured on a real swipe in the trace: `start` carried
-- delta.y=16.1, the gesture finished at dy=270, and the window had actually
-- travelled 241 of the 1067 a logical screen is tall -- deltas and window
-- offsets are the same units, so only the 6% was wrong. The report that
-- follows from it is exact: "the swipe down sometimes does not start to move
-- the app until I retry" -- a normal push spends its first ~100 px of travel
-- doing nothing, and a slightly shorter one springs back having done nothing
-- at all.
--
-- AND, with the pad's own contacts there, it can do better than a fixed 6%:
-- four REAL fingers is the one signal this pad gives that the motion cannot be
-- palm noise (`fourFingersConfirmed`, the same reading the phantom guard uses),
-- so a confirmed push starts following almost immediately. Noise cannot
-- confirm four contacts, so the conservative distance stays for everything
-- else. `d.confirmed` is re-read during the gesture, so this is live.
local function closeDragDead(d)
    local h = d.logicalH or d.screenH or 900
    local share = d.confirmed and 0.02 or 0.06
    return h * share
end

hl.gesture({
    fingers = 4,
    direction = "down",
    -- Closing the window you are looking at should not stop working just
    -- because it is fullscreen.
    disable_inhibit = true,
    action = {
        start = function(e)
            -- The desktop grid is up. This swipe belongs to IT here: it puts
            -- the grid away and the gesture ends, so no window behind it is
            -- ever grabbed, moved or closed. Checked first, before the
            -- wallpaper carousel and the close-drag below, because the
            -- carousel's branch is a plain `return` and would otherwise
            -- swallow the swipe on a desktop that happens to be empty.
            if desktopOverviewOpen() then
                hl.dispatch(hl.dsp.global("quickshell:desktopOverviewDismiss"))
                closeDrag = nil
                return
            end
            -- Empty desktop: the close-drag has no window to close, but an
            -- open wallpaper carousel does -- four fingers DOWN over it is
            -- its close, the mirror of the 4f-up open. The shell's close
            -- shortcut is a no-op when the stage is shut. (popup.lua's
            -- is_workspace_empty, not desktopIsEmpty, which is declared
            -- further down and would be nil in scope here.)
            local aws = hl.get_active_workspace()
            if aws and aws.id and aws.id >= 1 and popup.is_workspace_empty(aws.id) then
                hl.dispatch(hl.dsp.global("quickshell:wallpaperSwipeClose"))
                closeDrag = nil
                return
            end
            -- A shell popup is up: THIS swipe belongs to it. The compositor
            -- cannot close a layer surface, so it asks the shell -- one global,
            -- `quickshell:popupDismiss` (Bar.qml) -- and touches NO window.
            -- Grabbing the window behind the popup is exactly the report:
            -- "popup windows like taskmanager etc are still not being closed
            -- when having them open in the front".
            if shellPopupOpen() then
                hl.dispatch(hl.dsp.global("quickshell:popupDismiss"))
                closeDrag = nil
                trace("4f-down start: a shell popup is up -> quickshell:popupDismiss")
                return
            end
            -- The window the POINTER is on, falling back to the focused one
            -- (see windowUnderCursor above for why the pointer decides).
            --
            -- The focus call below is not cosmetic: on this build every
            -- dispatcher here -- float, move, close -- acts on the FOCUSED
            -- window, so a target that is not focused would be dragged, and
            -- then closed, as the window BEHIND it. That was the reported bug.
            local focused = hl.get_active_window()
            local target = windowUnderCursor()
            local win = target or focused
            if not win then
                trace("4f-down start: no active window")
                closeDrag = nil
                return
            end
            if target and target.address
                and (not focused or focused.address ~= target.address) then
                -- focusAddr warps the pointer onto the window it focuses
                -- (input.follow_mouse), so hold the pointer where the user
                -- left it -- the same guard the geometry swipes use.
                local restoreCursor = cursorHold()
                focusAddr(target.address)
                restoreCursor()
                tracef("4f-down start: pointer target %s, focus was %s",
                    tostring(target.class or "?"),
                    tostring(focused and focused.class or "(none)"))
            end
            tracef("4f-down start: %s fs=%.0f floating=%s",
                tostring(win.class or "?"), tonumber(win.fullscreen) or 0,
                tostring(win.floating and true or false))
            local addr = win.address
            -- Screen height, measured from the window's monitor so a second
            -- display does not skew it. TWO numbers, because they differ:
            --
            --   screenH   -- the framebuffer's height (1600 on this 2560x1600
            --             panel). This is the number the DEAD TRAVEL and the
            --             pad-confirm window have always been expressed in, so
            --             it stays exactly as it was.
            --   logicalH  -- the height the user sees, screenH / scale (1067
            --             here at 1.5). The commit rule below is about how much
            --             of the SCREEN the window covers, and that is this one.
            --             Using screenH there would have asked for 384 logical
            --             pixels, i.e. 36% of the screen, not a quarter.
            local mon = win.monitor
            local screenH = (mon and mon.height) or 900
            local msc = (mon and mon.scale) or 1
            if msc <= 0 then msc = 1 end
            local logicalH = math.floor(screenH / msc + 0.5)
            closeDrag = { addr = addr, dy = 0, t0 = e.time_ms, screenH = screenH,
                logicalH = logicalH,
                -- Where the window sat when the fingers landed. finish() reads
                -- the window again and measures how far it actually travelled,
                -- which is the same thing the user is watching -- see the commit
                -- note there.
                startY = (win.at and win.at.y) or 0,
                wasFloating = win.floating, wasFullscreen = (win.fullscreen or 0) ~= 0,
                -- Did the PAD have four real fingers on it when this started?
                -- See fourFingersConfirmed: a phantom swipe is the same shape
                -- as a deliberate short push, so the confirm is what decides
                -- which distance rule this gesture gets (finish()). Read here,
                -- at the top, and again during the first 3% of travel in
                -- update(): the shell's reader can land a few milliseconds
                -- after the compositor's own libinput detection.
                confirmed = fourFingersConfirmed(),
                -- Highest real contact count seen during the swipe; start()
                -- seeds it so a gesture whose fingers never move still counts.
                padMax = padFingersFresh() or 0 }
            -- The RAW event, dumped once per gesture. The timing arithmetic in
            -- finish() needs a timestamp field, and this build's gesture event
            -- has never been confirmed to carry the one that code assumed --
            -- which is exactly why a missing field there silently killed the
            -- entire close (see finish). Rather than guess a field name again,
            -- the keys are recorded once so the next swipe names them.
            trace("4f-down start: " .. describeGestureEvent(e))
            if closeDrag.wasFullscreen then
                -- FULLSCREEN FOLLOWS THE FINGERS (2026-10-27, requested:
                -- "4finger swipe down animation doesnt move the desktop app
                -- down depending on the finger movement, when in fullscreen").
                --
                -- Third revision of this branch, and the two earlier ones are
                -- why it is shaped the way it is:
                --
                --   * 2026-10-24 it DETACHED at the START of every swipe --
                --     fullscreen off, float, resize and move back onto its own
                --     rect so the first frame looked unchanged. The report was
                --     "when dragging things on desktop apps they go from
                --     fullscreen to attached windows. I dont want that": a
                --     fullscreen app BECAME an attached window for as long as
                --     the fingers were down, on every swipe including the
                --     phantom ones this pad produces.
                --   * 2026-10-24, second pass: the gesture stopped moving a
                --     fullscreen window at all (`follow = false`). Nothing
                --     flashed -- and the fingers moved nothing, which is the
                --     report that brought us here: the app is dragged and the
                --     app does not move.
                --
                -- The detach is not gone, it has MOVED: update() performs it
                -- the moment the drag becomes DELIBERATE (past the dead
                -- travel), so a short push, a palm or a phantom never converts
                -- the window and there is nothing to see or to restore. A real
                -- drag converts it for exactly as long as the fingers are down,
                -- and finish() puts the fullscreen back when the swipe does not
                -- commit (the `weUnfullscreened` restore, which keeps the
                -- window floating through the spring-back and only toggles at
                -- the end -- no tiled frame is ever on screen).
                --
                -- Everything below is then the floating-window path, which is
                -- the point: once detached, a fullscreen window drags exactly
                -- like any other, 1:1 with the fingers.
                closeDrag.follow = true
                closeDrag.weUnfullscreened = false
                closeDrag.detached = false
                hl.animation({ leaf = "windowsMove", enabled = false, speed = 1 })
            elseif win.floating then
                -- Floating already: follow the fingers 1:1. Kill the move
                -- animation so per-frame dispatches land instantly. (speed is
                -- REQUIRED by hl.animation even when disabling -- leaving it
                -- out throws, which is how an older revision of this gesture
                -- silently skipped the disable: every follow move then played
                -- the windowsMove tween and the card rubber-banded behind the
                -- fingers instead of tracking them.)
                closeDrag.follow = true
                hl.animation({ leaf = "windowsMove", enabled = false, speed = 1 })
            else
                -- Tiled: the tiler owns the position and ignores pixel moves,
                -- so float the window first (remembering that we did, to undo
                -- it on a spring-back) and then follow like any floating
                -- window. Float alone RESIZES the window to its last floating
                -- geometry (a 696x883 tile became an 800x700 float -- the
                -- "app changes size when swiping down" bug), so measure the
                -- tiled rect BEFORE floating and reassert it right after:
                -- resize to the exact tiled size, move to the exact tiled
                -- position. Each dispatch is separate (multi-statement evals
                -- with locals have thrown in this build), and each was verified
                -- to land the exact geometry on a floating window. From the
                -- user's eye the window is now the SAME SIZE while it starts
                -- following the fingers.
                closeDrag.follow = true
                closeDrag.weFloated = true
                -- size/at are {x=,y=} tables, NOT arrays -- size[1] was nil and
                -- the resize/move then dispatched nil geometry (which throws
                -- inside dsp.focus -- its own x&y validator).
                closeDrag.savedW = win.size and win.size.x or nil
                closeDrag.savedH = win.size and win.size.y or nil
                closeDrag.savedX = win.at and win.at.x or nil
                closeDrag.savedY = win.at and win.at.y or nil
                hl.animation({ leaf = "windowsMove", enabled = false, speed = 1 })
                hl.dispatch(hl.dsp.window.float({ address = addr }))
                if closeDrag.savedW and closeDrag.savedH then
                    hl.dispatch(hl.dsp.window.resize({ x = closeDrag.savedW, y = closeDrag.savedH, address = addr }))
                    hl.dispatch(hl.dsp.window.move({ x = closeDrag.savedX, y = closeDrag.savedY, address = addr }))
                end
            end
        end,
        update = function(e)
            local d = closeDrag
            if not d or e.cancelled then return end
            -- `delta` is read defensively. An event field that is missing or
            -- renamed must cost a frame of drag, not the whole gesture: this
            -- handler used to index `e.delta.y` blind, and a nil there threw
            -- inside a per-frame callback, where Hyprland has no interest in
            -- telling anyone.
            local delta = e.delta or {}
            local dy = tonumber(delta.y) or 0
            d.dy = d.dy + dy
            if d.dy < 0 then d.dy = 0 end -- one-way: this is a dismiss gesture
            -- The pad's live contact count, as a HIGH-WATER MARK over the
            -- gesture (see finish()). Reading it once at the END is what made
            -- a real four-finger close fail: the last sample lands as the
            -- fingers are already lifting, so a genuine push reported 1-3
            -- contacts and was thrown away as a phantom.
            local pn = padFingersFresh()
            if pn and pn > (d.padMax or 0) then d.padMax = pn end
            -- The pad confirmation is re-read for EVERY frame until four real
            -- contacts are seen (2026-12-01).
            --
            -- It used to give up after 3% of travel, and that is why the dead
            -- zone felt arbitrary: the shell reads the contacts off evdev and
            -- is routinely a frame or two behind the compositor, so a genuine
            -- push whose reading landed at 4% was never confirmed -- and the
            -- dead travel stayed at the noise-floor 6% for a gesture that was
            -- never noise. A real swipe in the trace shows exactly that:
            -- `pad44=false` at start while `padn=4` by the end.
            --
            -- This is the same file padFingersFresh() reads on the line above,
            -- so the cost is one extra open on frames that are already opening
            -- it, and only while the fingers are down.
            if not d.confirmed then
                d.confirmed = fourFingersConfirmed()
            end
            -- ── Nothing moves until the gesture is deliberate ────────────────
            -- This touchpad reports four-finger swipes WITHOUT four fingers on
            -- it: measured on 2026-10-22, 530 gestures in one session and two
            -- of them inside a single 90-second window where nobody touched the
            -- pad. Each phantom arrives as 100-150px of travel at 900-3100px/s
            -- (palm and grip noise underneath libinput's gesture detection), and
            -- each one used to drag the focused window with it.
            --
            -- So the first ~6% of the screen is dead travel: the window does
            -- not follow, because a gesture that never becomes deliberate is
            -- noise and has to look like nothing happened. A real drag simply
            -- starts a few pixels later, where the fingers already are.
            if d.dy < closeDragDead(d) then return end
            -- ── The fullscreen detach, at the moment the drag is real ─────────
            -- See the branch in start() for the history. A fullscreen window
            -- cannot be translated -- the compositor owns its rect -- so to
            -- follow the fingers it has to stop being fullscreen first. Doing
            -- that HERE rather than at the start is the whole fix: a short push
            -- or palm noise (everything under the dead travel above) never
            -- touches the window, and a real drag gets the movement it asks
            -- for.
            --
            -- The rect is captured and re-applied immediately, so the frame the
            -- fingers start moving from is the frame the user was looking at:
            -- un-fullscreen (a tiled frame, for one dispatch), float, then the
            -- exact size and position it already had. finish() restores the
            -- fullscreen if the swipe does not commit.
            if d.wasFullscreen and not d.detached then
                d.detached = true
                local w = findWindow(d.addr)
                if w and isTrayAppMainWindow(w) then
                    -- A tray app that is about to be PARKED keeps its
                    -- fullscreen. Detaching it here is what reads as the app
                    -- "opening up" (un-fullscreen, float, resize) a moment
                    -- before it disappears into the tray -- on every dismissal
                    -- of a fullscreen tray app. Nothing needs to follow the
                    -- fingers either, because the commit puts the window
                    -- away: smartClose() un-fullscreens it in the SAME
                    -- dispatch burst as the park, so the vault never holds a
                    -- fullscreen window and no intermediate frame is shown
                    -- (batched dispatches apply together, measured).
                    d.follow = false
                    tracef("4f-down: tray app %s stays fullscreen (park on commit)",
                        tostring(w.class or "?"))
                    return
                end
                if w then
                    local at, sz = w.at or {}, w.size or {}
                    -- 1 = maximized, 2 = fullscreen on this build; unsetting the
                    -- wrong mode would stack the two states (see demoteFullscreen).
                    d.fsMode = ((tonumber(w.fullscreen) or 0) == 1) and "maximized" or "fullscreen"
                    local dw, dh = tonumber(sz.x), tonumber(sz.y)
                    local dx, dy0 = tonumber(at.x) or 0, tonumber(at.y) or 0
                    d.weUnfullscreened = true
                    -- Focus first: every verb below acts on the focused window
                    -- on this build. The pointer target was focused at start,
                    -- but a focus dispatch is queued, so state it again here --
                    -- it cannot warp the pointer any more, `cursor.no_warps` is
                    -- on (see hyprland/general.lua).
                    focusAddr(d.addr)
                    hl.animation({ leaf = "windowsMove", enabled = false, speed = 1 })
                    hl.dispatch(hl.dsp.window.fullscreen({ mode = d.fsMode, action = "unset" }))
                    hl.dispatch(hl.dsp.window.float({ action = "set" }))
                    if dw and dh then
                        hl.dispatch(hl.dsp.window.resize({ x = dw, y = dh }))
                        hl.dispatch(hl.dsp.window.move({ x = dx, y = dy0 }))
                    end
                    tracef("4f-down detach: %s left fullscreen to follow the fingers (%s)",
                        tostring(w.class or "?"), tostring(d.fsMode))
                end
            end
            -- …and the moment it becomes deliberate, catch the window up in one
            -- dispatch, so the dead travel is not a permanent offset between
            -- the fingers and the window: after this the two are 1:1 again.
            if d.follow and not d.armed then
                d.armed = true
                -- The dead zone that was actually used, and why: this is the
                -- number to read when "the swipe does not start to move" comes
                -- back, and `confirmed` says whether the pad's four real
                -- contacts were seen in time to shorten it.
                tracef("4f-down arm: dead=%.0f confirmed=%s dy=%.0f",
                    closeDragDead(d), tostring(d.confirmed), tonumber(d.dy) or 0)
                hl.dispatch(hl.dsp.window.move({ x = 0, y = d.dy, relative = true }))
                return
            end
            -- FOLLOW THE FINGERS IN EVERY MODE (changed 2026-10-20).
            --
            -- This used to be gated on `not performance.performance`: with
            -- Performance mode on, the drag recorded its travel and finish()
            -- closed or sprang back, with no per-frame dispatch. That is the
            -- mode's documented contract -- fewer dispatches, same features --
            -- but on this gesture the saving was not invisible: the window sat
            -- still under a moving hand and then did something on release.
            -- Measured live (the flag was on, `performance.performance` = true):
            -- four fingers down on a tiled window dispatched no movement at
            -- all, so the gesture read as broken -- "the swipe does not move
            -- the app with the fingers".
            --
            -- A direct-manipulation gesture has to track the pointer; there is
            -- no version of "the window follows your fingers" that is cheaper
            -- and still true. The cost is bounded by the gesture: dispatches
            -- only happen while fingers are on the pad and moving, a fraction
            -- of a second, and the mode keeps every other saving (all the
            -- animation leaves stay off, so these moves are instant).
            if d.follow then
                -- One line per gesture, not per frame: proof in the trace that
                -- the drag is actually tracking (the only previous evidence was
                -- "the window did not move", which reads the same whether the
                -- follow was disabled, the window was tiled, or the dispatch
                -- failed).
                if not d.followTraced then
                    d.followTraced = true
                    tracef("4f-down follow: %s tracking the fingers",
                        tostring(findWindow(d.addr) and (findWindow(d.addr).class or "?")))
                end
                hl.dispatch(hl.dsp.window.move({ x = 0, y = dy, relative = true }))
            end
        end,
        finish = function(e)
            local d = closeDrag
            closeDrag = nil
            if not d then
                -- No window was taken: nothing was focused. (The popup-app
                -- fallback that used to close a layer-surface app here is
                -- retired with the popups.)
                trace("4f-down finish: no drag armed (start bailed early)")
                return
            end
            -- Commit: a quarter of the screen. A cancelled gesture never
            -- commits -- the fingers went somewhere else.
            --
            -- THE QUARTER RULE (2026-10-23, asked for): "if the app gets to 3/4
            -- of the screen, so if it goes down 1/4 of the screen, then close
            -- it". That is the rule now, and it is the only one: push the window
            -- down a quarter of the screen -- it is showing three quarters of
            -- itself -- and release, and it closes. Release before that and it
            -- springs back into place. The distance is read off the window
            -- itself (see `moved` below), so "three quarters" means exactly what
            -- it says on the panel, whatever the touchpad or the scale is doing.
            --
            -- 0.22, which is deliberately a little EARLIER than the quarter
            -- (2026-10-23, second pass: "even very slightly more sensitive so it
            -- closes when the app is swiped even slightly less"). A hand lifts a
            -- few pixels short of the mark it is aiming at, and the release
            -- itself takes a moment, so the commit point sits under the visual
            -- quarter rather than on it: the window is still ~78% of the screen
            -- when it fires, and the close then plays as the continuation of the
            -- push instead of a snap-back. The 6% dead travel needs no
            -- correction -- the catch-up dispatch in update() moves the window
            -- the whole distance the fingers have already made.
            --
            -- THIS NUMBER IS THE TUNING KNOB. `moved=` and `need>` in the trace
            -- file are what to compare after a swipe feels wrong: moved falling
            -- just short of need means the constant is a touch high, a close
            -- that surprises means it is low.
            --
            -- WHAT THIS REPLACES, and why each had to go:
            --   * 0.09 for a pad-confirmed swipe ("close with a strong short
            --     push"). It fired while the window had barely moved -- ~145px
            --     on this display -- so an ordinary drag closed things on its
            --     way past, which is the "not sensible" this rule undoes. The
            --     window's own size going to three quarters is the feedback;
            --     a short push gives none.
            --   * the speed rules. A fast swipe used to commit EARLY (5% of the
            --     screen at 900px/s), which closed windows on palm noise, and a
            --     later revision refused fast swipes outright, which broke
            --     deliberate quick drags (dy=967 at 5689px/s, commit=false).
            --     Speed is not evidence of intent once distance is: a hand that
            --     pushes the window a quarter of the way down meant it, however
            --     fast it did so. `speed` is still measured -- for the trace
            --     below, and nothing else.
            --
            -- The phantom swipes this pad produces (measured with nobody on it:
            -- 98-272px at 900-3100px/s, at most 0.17 of the screen) are rejected
            -- by the distance test alone, which is why the pad confirm no longer
            -- moves the threshold (2026-10-23). It used to add 4% of the screen
            -- for an unconfirmed swipe; that looked harmless and was not. Three
            -- consecutive swipes in this log read pad44=true, false, false --
            -- the tracker samples the contacts on its own schedule and misses
            -- the real start often enough that the SAME push closed on one
            -- attempt and sprang back on the next. One number for every swipe
            -- is worth more than that. The confirm is still measured, and still
            -- traced; it just has nothing to decide here.
            local screenH = d.logicalH or d.screenH
            local needsScreen = screenH * 0.22
            -- THE DISTANCE IS THE WINDOW'S OWN, not the finger-delta sum.
            -- `dy` accumulates this build's swipe deltas, and those are in the
            -- framebuffer's pixels while a window move dispatch is in logical
            -- ones -- two different scales on any desk that is not 1:1. The
            -- question the rule asks is "does the window cover three quarters
            -- of the screen", and the honest way to answer it is to read where
            -- the window ended up. It also covers the case where the drag was
            -- clamped at the bottom of the screen: the window stops, the
            -- fingers do not, and the window's position is what the user sees.
            --
            -- `d.armed` is set by update() at the moment the drag actually
            -- started moving the window; before that (a tray app pinned
            -- fullscreen, or a drag whose follow never came up) nothing moved,
            -- and there the raw delta is the only distance there is.
            local moved = d.dy
            if d.armed then
                local wend = findWindow(d.addr)
                if wend and wend.at and d.startY then
                    moved = math.max(0, (tonumber(wend.at.y) or d.startY) - d.startY)
                end
            else
                -- NOT ARMED: nothing followed the fingers, so the window's own
                -- position says nothing and the finger travel is the distance.
                -- Two corrections are needed before it can be compared with a
                -- rule expressed as a share of the SCREEN:
                --
                --   * `dy` is in framebuffer pixels (1600 tall here) while
                --     needsScreen is logical ones (1067) -- a fullscreen window
                --     never moves, so this is now the normal path, not the
                --     tray-app exception it used to be. Convert by
                --     logicalH/screenH, or a quarter of the screen would be
                --     asked for at 1.5x the travel.
                --   * the dead travel is included in `dy` (update() only
                --     refuses to MOVE before it, it still accumulates it) and
                --     there is no catch-up dispatch on this path to absorb it,
                --     so it is subtracted here: the distance that counts is the
                --     one past the point where the gesture became deliberate.
                -- `dy` and this rule are the SAME units (logical px) -- the
                -- ratio conversion that used to stand here shrank the travel
                -- by the display scale a second time, so a fullscreen tray app
                -- (which never arms, see the park path) needed ~450 px of push
                -- to commit instead of the ~235 the rule asks for.
                moved = math.max(0, (tonumber(d.dy) or 0) - closeDragDead(d))
            end
            -- No speed term. See the note above: distance alone decides, and
            -- the phantom swipes this pad emits cannot reach a quarter of the
            -- screen, so nothing else has to stand between them and a close.
            --
            -- THAT MEASUREMENT NO LONGER HOLDS (2026-11-06). Re-measured with
            -- nobody on the pad, a phantom four-finger swipe travelled 605
            -- logical px -- 0.56 of the screen, well past the 0.22 mark -- and
            -- closed the focused window. Consecutive phantom swipes now reach
            -- 400-600px, so the distance rule cannot tell them from a
            -- deliberate push, and every open window was a swipe away from
            -- closing (reported as "the window glitches when I press Ctrl+C":
            -- typing puts a palm near the pad).
            --
            -- So the pad's own contacts are consulted again, but as a
            -- CONTRADICTION rather than a requirement: when the shell's
            -- tracker is fresh and says fewer than four fingers are on the
            -- pad, this swipe cannot be the four-finger close-drag and does
            -- not close anything. When the answer is missing or stale the
            -- distance rule decides exactly as before -- which is what keeps
            -- a real push working even when the tracker misses its start
            -- (measured: the same real push read pad44 true, false, false).
            -- Read as a MAXIMUM over the gesture, not as "what is on the pad
            -- right now": at release the fingers are leaving, so the live
            -- count is 0-3 even for a real four-finger push (measured: a real
            -- close attempt logged padn=1 at finish and was refused -- "closing
            -- apps with four fingers never worked as badly as this").
            -- padn here is therefore the gesture's PEAK, which is what a real
            -- four-finger push always reaches.
            --
            -- A phantom, by contrast, is a PALM: ONE contact resting on the
            -- pad while libinput calls it a four-finger swipe. One contact is
            -- the phantom's signature; three is not -- a real push was logged
            -- at padn=3 mid-gesture, and refusing that (the first version of
            -- this guard demanded all four) is what made the gesture feel
            -- laggy and unreliable. Erring permissive on purpose: a gesture
            -- that does not work is worse than a phantom slipping through.
            --
            -- 0 = the tracker never answered (missing or stale file): no
            -- information, not a contradiction, so the distance rule decides
            -- exactly as it always did.
            local padFingers = d.padMax or 0
            local phantom = padFingers == 1
            local commit = not e.cancelled and moved > needsScreen and not phantom
            -- Traced UNCONDITIONALLY, including the non-committing case. A
            -- trace that only appears on success cannot answer "why did it not
            -- close", which is the question that matters when a dismiss gesture
            -- misbehaves -- and it is exactly why the last few rounds of this
            -- were guesswork. `moved` against `need>` is the pair to read when the
            -- window follows the fingers and springs back: it says whether the
            -- swipe simply did not travel far enough, or was cancelled. `dy` is
            -- kept beside them -- the finger-delta sum in the compositor's own
            -- units -- because a wide gap between the two is itself a finding.
            -- %.0f, NOT %d. `dy` accumulates touchpad deltas and is routinely
            -- fractional, and `%d` on a non-integral float is a hard error in
            -- Lua 5.3+ -- "bad argument to 'format' (number has no integer
            -- representation)". That error is thrown from inside the gesture
            -- END callback, so it aborts the very code path the log line was
            -- added to observe: the diagnostic took down the feature it was
            -- diagnosing. A log line that can throw is worse than no log line,
            -- because it converts a silent failure into a loud one that still
            -- loses the behaviour.
            tracef("4f-down finish: %s moved=%.0f dy=%.0f need>%.0f speed=%.0f pad44=%s padn=%s phantom=%s commit=%s",
                tostring(findWindow(d.addr) and (findWindow(d.addr).class or "?")),
                tonumber(moved) or 0, tonumber(d.dy) or 0, tonumber(needsScreen) or 0,
                tonumber(speed) or 0, tostring(d.confirmed),
                tostring(padFingers), tostring(phantom), tostring(commit))
            if commit then
                restoreMoveAnim()
                -- Traced, because this branch is where "the swipe did nothing"
                -- is decided and there was no way to see it happen. Every
                -- question worth asking about a dismiss that misbehaves --
                -- did the swipe commit at all, on which window, and how far it
                -- travelled -- is answered here, in one log.
                tracef("4f-down COMMIT %s moved=%.0f/%.0f dy=%.0f speed=%.0f",
                    tostring(findWindow(d.addr) and (findWindow(d.addr).class or "?")),
                    tonumber(moved) or 0, tonumber(screenH) or 0,
                    tonumber(d.dy) or 0, tonumber(speed) or 0)
                --
                -- CLOSES, EXCEPT THE CLASSES THAT OPTED INTO THE TRAY (see
                -- the restored branch below). The paragraphs after that are
                -- the record of why the per-app mechanism was OUT from
                -- 2026-10-22 until now, and they still bind what is allowed
                -- back: no sweep, no permit file, no verify/retry, no
                -- fallback that could turn a park into a quit -- and only a
                -- class named true in config.json's tray.closeToTray (WhatsApp
                -- Desktop today) can take the branch at all. What returned on
                -- 2026-10-27 is one config-gated call, not the machinery.
                --
                -- The per-app tray mechanism was removed at the user's
                -- request, after it failed to deliver the one thing it was
                -- for -- minimising a mail client to a tray instead of closing
                -- it -- across several attempts. What it actually cost is
                -- worth stating plainly, because the cost was structural and
                -- not a matter of a bug here or there:
                --
                --   * It needed a second process to watch the desktop and pull
                --     windows off it, so "is this app allowed on screen"
                --     became a question two processes had to agree on, live,
                --     via files with timestamps.
                --   * Every mechanism built for that -- a 150ms sweep, a 400ms
                --     re-assert, a permit handshake, a heartbeat -- was a
                --     place where one process could rearrange another
                --     process's windows, and each one is where the bugs lived.
                --   * Its failure modes were all silent, and all of them
                --     presented as "the four-finger swipe does not work".
                --
                -- So the honest trade is the one now in force: Thunderbird
                -- closes like every other app on this desktop, and the user
                -- gets no tray icon for it. If minimising instead of closing
                -- is wanted later, the right shape is the app's OWN mechanism
                -- (Thunderbird has none on Linux -- `mail.closeToTray` is
                -- Windows-only), not a compositor-side impersonation of one.
                --
                -- Window dispatchers ignore an `address` argument in this
                -- build and act on the FOCUSED window (the note at the top of
                -- this file) -- so the close is focus-scoped: make sure the
                -- dragged window is the focused one first, then close. A raw
                -- `{ address = ... }` here would close whatever holds focus
                -- if anything stole it mid-drag.
                focusAddr(d.addr)
                -- Per-app minimize-to-tray, restored 2026-10-27 (the full
                -- why sits in the vault section above): the MAIN window of a
                -- class opted in through config.json's tray.closeToTray
                -- (WhatsApp Desktop and Thunderbird) is PARKED on
                -- `special:tray` here instead of closed, so the shell's tray
                -- icon for it survives the swipe and is the way back in.
                -- A window the app OPENED -- a compose, a message in its own
                -- window -- is not the app (isTrayAppMainWindow), so swiping
                -- one CLOSES it like any other document window. Every other
                -- class still closes,
                -- and the 2026-10-22 hazards stay out: no verify, no retry,
                -- no fallback sits in this branch -- a park that does not
                -- land leaves the window ON SCREEN (the safe direction),
                -- never hidden with no way back.
                --
                -- A tray app is about to be PARKED, not closed -- and the
                -- drag may have floated it (the tiled-start dance). Park it
                -- ATTACHED: a floating window in the vault is what every
                -- later tray-icon open then restored (the "opens as popup"
                -- regression). The float dispatcher is focus-scoped and
                -- focusAddr above already aimed the focus, so unset WITHOUT
                -- naming an address. Non-tray apps skip this: they close
                -- below, and the spring-back already knows how to un-float a
                -- window that survived.
                if d.weFloated or d.weUnfullscreened then
                    local w = findWindow(d.addr)
                    if w and isTrayAppCls(w.class or w.initialClass or "") then
                        focusAddr(d.addr)
                        hl.dispatch(hl.dsp.window.float({ action = "unset" }))
                    end
                end
                if smartClose(d.addr) then return end
                if deliberateDemote and d.addr then
                    deliberateDemote[d.addr] = os.time()
                end
                hl.dispatch(hl.dsp.window.close())
                -- A close that asks for confirmation ("Save before
                -- quitting?") does not actually close: the window survived,
                -- still floating, still dragged half off its slot -- and
                -- pressing No left it there (the "app stays floating" report).
                -- So shortly after the close dispatch, check: if the window
                -- still exists, undo the drag -- spring it back up to where it
                -- sat, then hand it home (fullscreen for a detached one, the
                -- tiler for a floated one). A window that closed as expected
                -- makes the check a no-op.
                hl.timer(function()
                    if not findWindow(d.addr) then return end
                    -- Same focus-first contract as the spring-back below: these
                    -- three verbs ignore `address`, so each one has to be aimed
                    -- by focusing the window it is meant for.
                    focusAddr(d.addr)
                    if d.dy > 0 then
                        hl.dispatch(hl.dsp.window.move({ x = 0, y = -d.dy, relative = true }))
                    end
                    if d.weUnfullscreened then
                        hl.timer(function()
                            focusAddr(d.addr)
                            -- The MODE the window had, not always "fullscreen":
                            -- a maximized window restored with the wrong mode
                            -- stacks the two states (see demoteFullscreen).
                            hl.dispatch(hl.dsp.window.fullscreen({
                                mode = d.fsMode or "fullscreen", action = "toggle" }))
                        end, { timeout = 350, type = "oneshot" })
                    elseif d.weFloated then
                        hl.timer(function()
                            focusAddr(d.addr)
                            hl.dispatch(hl.dsp.window.float({ action = "unset" }))
                        end, { timeout = 350, type = "oneshot" })
                    end
                end, { timeout = 450, type = "oneshot" })
                return
            end
            if d.follow then
                -- NOTHING MOVED and nothing was converted: the swipe never
                -- became a drag -- a palm, a phantom, or a push that stayed
                -- inside the dead travel. There is nothing to spring back to,
                -- so nothing is dispatched: focusing and moving here put two
                -- dispatches behind every noise gesture, and the move-back
                -- would shove the window the wrong way (case 1 of
                -- close-drag-check.lua holds this).
                if not d.armed and not d.weFloated and not d.weUnfullscreened then return end
                -- Spring back: re-enable the animation FIRST so this single
                -- move tweens smoothly to the origin, then hand the state
                -- back (the timer keeps nothing alive -- it is one-shot).
                restoreMoveAnim()
                -- FOCUS FIRST, then every verb below. `address` is IGNORED by
                -- these dispatchers on this build -- measured, not assumed: a
                -- relative move naming a window moved the focused one instead.
                -- So the spring-back was aiming at a window that could be
                -- anywhere, and when it was not the focused one the window was
                -- never re-tiled and stayed floating for the rest of the
                -- session. That is the "Thunderbird will not close any more,
                -- it just sits there" report, and it is why every verb in this
                -- function -- here and in the close-survived path above --
                -- focuses explicitly first.
                focusAddr(d.addr)
                -- ONLY if the fingers actually moved something (`d.armed`). A
                -- swipe that never reached the dead travel moved nothing, and
                -- a move-back here would shove the window UP the distance the
                -- fingers travelled -- the exact shape of the bug that appeared
                -- when a fullscreen window joined this path: a 60px palm swipe
                -- dispatched `move y=-60` against a window that had never moved
                -- down (caught by case 1 of close-drag-check.lua).
                if d.armed and d.dy > 0 then
                    hl.dispatch(hl.dsp.window.move({ x = 0, y = -d.dy, relative = true }))
                end
                -- A window we floated for the drag goes back to the tiler once
                -- its spring-back has had time to play (the tween above is
                -- ~300ms); a barely-moved swipe re-tiles immediately.
                if d.weUnfullscreened then
                    -- It was fullscreen and was detached only so it could follow
                    -- the fingers. The swipe did not commit, so put it back
                    -- exactly as it was.
                    --
                    -- The old sequence un-floated the window on the way back:
                    -- float unset -> a TILED frame at whatever split geometry
                    -- -> fullscreen. That tiled frame is the flash -- the
                    -- "weird transition" the swipe-down close showed from
                    -- fullscreen. So the window STAYS floating through the
                    -- spring-back and only the fullscreen toggle comes after
                    -- the tween: a floating window that fullscreens keeps its
                    -- exact size for that instant, so no intermediate geometry
                    -- is ever on screen. (A toggled float-unset on the way back
                    -- also risked landing the window tiled in the WRONG state
                    -- when the tween had not finished.)
                    hl.timer(function()
                        focusAddr(d.addr)
                        hl.dispatch(hl.dsp.window.fullscreen({
                            mode = d.fsMode or "fullscreen", action = "toggle" }))
                    end, { timeout = 350, type = "oneshot" })
                elseif d.weFloated then
                    -- Re-tile EXPLICITLY (action = "unset"), never a toggle:
                    -- the bare float() call toggles, and if the spring-back
                    -- timer raced a second gesture (or the immediate path ran
                    -- while the window had already been un-floated), the toggle
                    -- re-FLOATED the window -- the "app stays floating after a
                    -- short swipe-down" report. Stating `unset` is
                    -- idempotent: floating or tiled afterwards, the tiler owns
                    -- the window again either way.
                    local retiler = function()
                        -- Focus first, for the reason given above: without it
                        -- this unset is aimed at whatever the user is looking at
                        -- now, and the dragged window keeps its float.
                        focusAddr(d.addr)
                        hl.dispatch(hl.dsp.window.float({ action = "unset" }))
                    end
                    if d.dy < 20 then
                        retiler()
                    else
                        hl.timer(retiler, { timeout = 350, type = "oneshot" })
                    end
                end
            end
            -- ── A fullscreen window leaves this gesture fullscreen ──────────
            --
            -- This is the belt, and it must NOT run when the gesture's own
            -- detach is what took the fullscreen out (`weUnfullscreened`): the
            -- spring-back above has already queued that restore on its 350ms
            -- timer, and a second one here toggles fullscreen back ON right
            -- away -- then the queued timer toggles it OFF again when it
            -- fires, leaving the window FLOATING at whatever point the
            -- spring-back tween had reached. That is the 2026-10-27 report
            -- "when moving down with 4 fingers on a fullscreen app and then
            -- canceling it remains weirdly suspended": the window sat mid-
            -- screen, floating, under a fullscreen that had been restored and
            -- then taken away again a third of a second later.
            --
            -- What is left for the belt: a window that WAS fullscreen when the
            -- fingers landed, did not close, and is not fullscreen now WITHOUT
            -- our own detach having run -- a client that dropped its own
            -- fullscreen on the way past, or a restore that never landed. A
            -- window the user was watching fullscreen is put back the way they
            -- left it. Only the toggle is needed, and the float flag is left
            -- alone on purpose: unsetting it first would show a tiled frame on
            -- the way back (the flash documented in the spring-back above).
            if not commit and d.wasFullscreen and not d.weUnfullscreened then
                local wend = findWindow(d.addr)
                if wend and (wend.fullscreen or 0) == 0 then
                    focusAddr(d.addr)
                    hl.dispatch(hl.dsp.window.fullscreen({
                        mode = d.fsMode or "fullscreen", action = "toggle" }))
                    tracef("4f-down restore: %s was fullscreen, put back",
                        tostring(wend.class or "?"))
                end
            end
        end,
    }
})

-- Layer surfaces: the popups (settings, the task manager, Wi-Fi, Bluetooth,
-- the sidebars) live on the layer shell, and the base config gives layers the
-- `menu_accel` / `stall` pair -- curves that start lazily and are still moving
-- at the end, which reads as sluggish rather than settled. These are the same
-- motion as a window's, just quicker: fast away, long settle, and the fade
-- finishing first so the surface is already gone when the frame drops.
hl.animation({
    leaf = "layersIn",
    enabled = true,
    speed = 3.8,
    bezier = "emphasizedDecel",
    style = "popin 96%"
})
hl.animation({
    leaf = "fadeLayersIn",
    enabled = true,
    speed = 2.6,
    bezier = "emphasizedDecel"
})
hl.animation({
    leaf = "layersOut",
    enabled = true,
    speed = 4.2,
    bezier = "emphasizedDecel",
    style = "popin 97%"
})
hl.animation({
    leaf = "fadeLayersOut",
    enabled = true,
    speed = 4.4,
    bezier = "standardDecel"
})

-- Windows, on both ends of a window's life: the same drop-in the sidebars use.
--
-- The layer surfaces above swing in with `popin 96%` on emphasizedDecel at
-- 3.4. A window used to OPEN with `popin 80%` at speed 3 and CLOSE with
-- `popin 90%` at speed 2 -- two different motions, the exit lazier and flatter
-- than the entry, which is why dismissing a window (four fingers down, or the
-- close button) read as a plain fade rather than the app's own swing played
-- backwards. Entry and exit now carry identical numbers, and those numbers are
-- the sidebars' own, so the entry swing and the exit swing are one gesture
-- seen in two directions. The fades are matched the same way.
hl.animation({
    leaf = "windowsIn",
    enabled = true,
    speed = 3.4,
    bezier = "emphasizedDecel",
    style = "popin 96%"
})
hl.animation({
    leaf = "windowsOut",
    enabled = true,
    speed = 3.4,
    bezier = "emphasizedDecel",
    style = "popin 96%"
})
hl.animation({
    leaf = "fadeIn",
    enabled = true,
    speed = 3.0,
    bezier = "emphasizedDecel"
})
hl.animation({
    leaf = "fadeOut",
    enabled = true,
    speed = 3.0,
    bezier = "emphasizedDecel"
})

-- Four fingers up makes the open popup a REAL fullscreen window.
--
-- With a window open this mirrors SUPER+F on the focused window (the
-- "fills the screen" toggle), so the app anchors with the desktop's other
-- windows when you swipe up again, exactly as asked. (It used to also morph
-- the settings / task-manager popups into windows; those apps are ordinary
-- desktop windows now, so the compositor handles them like everything else
-- and the popup branch is gone.)
-- ═══ Why the swipe up is instrumented ═══════════════════════════════════
--
-- "Sometimes the windows are not reacting to my four finger swipe up" could not
-- be reproduced from outside: a swipe cannot be synthesised (`ydotool` sends
-- keys and pointers, not libinput gesture events) and Hyprland fires this action
-- only at the END of a recognised swipe, with no distance and no way to ask it
-- what it decided. And `print()` from Lua never reaches the compositor log on
-- this build (verified: a marker print from the config VM leaves nothing in
-- hyprland.log), which is why the old failure message here was never seen.
--
-- So every swipe up now leaves a one-line trace in a file, saying what it found
-- and what it did: whether a popup app was present, whether the popup window was
-- found by title, what state it was in, and which branch ran. If it ever "does
-- nothing" again, that file says exactly which step came up empty instead of it
-- being guesswork -- and a swipe that reaches the end without matching anything
-- is recorded too, because "the gesture never fired at all" looks identical from
-- the outside and is the one thing this cannot distinguish for you.
-- Title match, forgiving: exact first, then case/whitespace-insensitive, then
-- "contains". A window whose title is still settling must not cost you a swipe.
local function titleMatches(title, want)
    if title == want then return true end
    local a = tostring(title or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local b = tostring(want or ""):lower()
    return a == b or a:find(b, 1, true) ~= nil
end

-- The swipe-up body, as a named function so it can run under pcall (below).
local function swipeUpBody()
    -- Four fingers up is "fill the screen WITHOUT telling the app it is
    -- fullscreen": the window is MAXIMIZED (mode = "maximized") and the bar is
    -- asked to give up its exclusive strip.
    --
    -- An earlier version of this comment described the opposite design -- real
    -- fullscreen, "mode = fullscreen" -- and claimed the cover handshake could
    -- not be trusted. The measurements it cited were real, but the diagnosis
    -- was not: the handshake was fine and the BAR half was reading two
    -- properties that do not exist on its own object (see coverAlive in
    -- modules/ii/bar/Bar.qml), so it returned false on every single evaluation.
    -- The bar therefore never yielded, which left the maximized window at
    -- [5,50] 1590x945 with the strip still reserved -- exactly the symptom that
    -- was blamed on the handshake.
    --
    -- Both halves are wanted, and they are wanted together:
    --
    --   * "maximized", NOT "fullscreen". This is the difference between sizing
    --     the window and TELLING THE APP it is fullscreen. mode = "fullscreen"
    --     asks the client to enter its own fullscreen state, which in a browser
    --     is F11 -- tabs, address bar and bookmarks all disappear, and the
    --     window that comes back is not the window that went out. What this
    --     gesture is for is "make this app fill the screen".
    --
    --   * the bar gets out of the way, so the expanded window reaches the top
    --     edge instead of stopping at the workarea. It does that by itself:
    --     the bar reads the covering window from its own window list, the same
    --     authority it already uses for real fullscreen, so nothing here has
    --     to ask it to.
    --
    --     That half used to be a REQUEST -- `qs ipc call barCover ...`, a full
    --     Qt process per swipe, on the critical path of the transition
    --     (measured 89ms and 78% of a core, twice per toggle) -- and by the end
    --     it changed nothing: the bar's exclusive zone answers to auto-hide
    --     alone, and its hide, slide and edge-reveal are all derived from the
    --     window list. Removed 2026-10-14 along with the last call sites, so
    --     the transition is the only thing running; custom/cover.lua's header
    --     has the measurements, both cover shapes verified without it.
    local active = hl.get_active_window()
    trace("swipe up: active=" .. tostring(active and active.class)
        .. " fs=" .. tostring(active and active.fullscreen))
    if not active then
        trace("swipe up: no active window")
        return
    end
    if (active.fullscreen or 0) ~= 0 or cover.owns(active) then
        -- Coming back OUT: one step, because there is nothing to order against
        -- any more -- no strip is returned (see the header), so the window
        -- leaving its expanded state IS the whole of it.
        --
        -- Three shapes of "out", and the routing matters:
        --   * the cover THIS module creates -- internal fullscreen, client
        --     never told (fs == 2, fullscreenClient == 0): cover.exit. It is
        --     ONE dispatch and the compositor animates the way back, which is
        --     the whole point of the rewrite in custom/cover.lua. Sending it
        --     to anchoredTransition instead would hand-play a glide it does not
        --     need and toggle the CLIENT fullscreen ON -- the tab-strip bug.
        --   * the float-cover (fs == 0, floating at the full monitor): also
        --     cover.exit -- it restores the old tile.
        --   * fs ~= 0 with the client TOLD (an app fullscreened itself):
        --     anchoredTransition toggles it off and re-tiles, unchanged.
        if cover.isInternalCover(active) or (active.fullscreen or 0) == 0 then
            cover.exit(active)
        else
            if deliberateDemote and active.address then
                deliberateDemote[active.address] = os.time()
            end
            anchoredTransition(active.address, false)
        end
        return
    end
    -- Where it sat before it covered the screen. It cannot be read back from
    -- the tiler once the window is out of the layout, which is what
    -- anchoredTransition lands on the way home.
    popup.rememberSlot(active)
    -- (Nothing to yield first: the bar takes itself out of the way from the
    -- window list as soon as the window is expanded -- see the header. The
    -- request that used to sit here is gone, and with it a Qt process per
    -- swipe.)
    --
    -- "maximized", NOT "fullscreen". This is the difference between sizing
    -- the window and TELLING THE APP it is fullscreen: mode = "fullscreen"
    -- asks the client to enter its own fullscreen state, which in a browser
    -- is F11 -- the tabs, the address bar and the bookmark bar all disappear,
    -- and the window that comes back is not the window that went out. What
    -- this gesture is for is "make this app fill the screen", so it fills
    -- the work area and the app is left alone. Probed states on this build
    -- are 1 = maximized and 2 = fullscreen.
    -- The cover itself: float + pin to the exact full-monitor geometry. NOT
    -- "maximized" (gaps_out framed it on all four sides -- the visible
    -- background border), and NOT "fullscreen" (that is F11 to the client).
    -- The app is never told anything; fs stays 0. See custom/cover.lua.
    cover.enter(active)
    trace("swipe up: cover " .. tostring(active.address))
end

-- Four fingers up is TWO gestures now, split by what the desktop looks like:
--
--   EMPTY desktop  -> the wallpaper carousel, opened by the swipe itself: the
--   shell's stage maps on the first travel and follows the fingers 1:1 until
--   release (WallpaperSwipe.qml). The open is triggered at the swipe's START,
--   not its end -- that is the whole point of the follow-finger feel -- and
--   the finish trigger tells the shell the fingers came up (commit or abort).
--
--   BUSY desktop   -> the focused window is MAXIMIZED: it fills the work
--   area and the app is never told it is fullscreen. It used to be
--   mode = "fullscreen", which is an F11 to the client -- a browser lost its
--   tabs, address bar and bookmark bar, and the window that came back was
--   not the one that went out. Sizing the window is what this gesture is
--   for; the app's own fullscreen mode is the app's business.
--   (The four-finger-DOWN close-drag gesture is a separate binding and is
--   untouched; this only re-shapes the UP gesture.)
--
-- The empty-desktop check happens in `start`, on the same predicate the 3f
-- and pinch paths use (popup.is_workspace_empty -- NOT desktopIsEmpty, which
-- is a local declared further down this file and reads as nil from a closure
-- created before that declaration runs). `fourUpSwipeArmed` records that the
-- swipe was handed to the shell, and `finish` consumes it -- so even if the
-- desktop somehow stops being empty mid-swipe, the finish never ALSO fires
-- the fullscreen toggle. A 4-finger TAP also passes through `start` -- the
-- shell only opens its stage after real travel, so taps still fall through
-- to the overview untouched.
--
-- The same throw-rule as before applies, now to both halves: ANY throw inside
-- a gesture callback aborts the whole gesture silently (that is how
-- four-fingers-up once died on `hl.get_window({class = ...})` -- "expected a
-- window object or selector" -- with nothing in the log). Everything runs
-- under pcall, and failures are named in the trace file instead of vanishing.
local fourUpSwipeArmed = false
-- The four-finger-up attach, for the same reason and with the same
-- start/finish split: `start` attaches, `finish` must not also maximize.
-- Declared here, beside the flag it mirrors, so the two cannot drift apart.
local fourUpAttachArmed = false

hl.gesture({
    fingers = 4,
    direction = "up",
    disable_inhibit = true,
    action = {
        start = function(e)
            -- The flag is cleared FIRST, every time, before anything else.
            -- It is the only state this gesture keeps, and a leftover "true"
            -- from an earlier swipe (one the shell never finished, e.g. a
            -- swipe started on an empty desktop and lifted before the stage
            -- mapped) makes the NEXT four-finger-up return out of `finish`
            -- without fullscreening anything -- the gesture silently does
            -- nothing and looks like some other gesture is eating it. Reset
            -- here and a stale flag can never outlive its own swipe.
            fourUpSwipeArmed = false
            -- Same attach verdict as the three-finger swipes, on the gesture
            -- that otherwise maximizes. It runs in START and sets its own
            -- flag, because the maximize lives in FINISH: attaching here and
            -- letting finish run would attach the window and then maximize
            -- it in the same swipe, which is the opposite of what was asked.
            fourUpAttachArmed = false
            local ok, err = pcall(function()
                if attachFocusedFloat() then
                    fourUpAttachArmed = true
                    return
                end
                local aws = hl.get_active_workspace()
                if not aws or not aws.id or aws.id < 1 then
                    trace("4f-up start: no usable workspace")
                    return
                end
                if not popup.is_workspace_empty(aws.id) then
                    trace("4f-up start: busy desktop -> fullscreen path")
                    return
                end
                fourUpSwipeArmed = true
                trace("4f-up start: empty desktop -> wallpaper carousel")
                hl.dispatch(hl.dsp.global("quickshell:wallpaperSwipeOpen"))
            end)
            if not ok then trace("4f-up start FAILED: " .. tostring(err)) end
        end,
        finish = function(e)
            -- Always told to the shell: it resolves the swipe-open (commit,
            -- or abort a too-tiny drag). A no-op when nothing was armed.
            local ok, err = pcall(function()
                hl.dispatch(hl.dsp.global("quickshell:wallpaperSwipeFinish"))
            end)
            if not ok then trace("4f-up finish FAILED: " .. tostring(err)) end
            -- The swipe was the carousel's: resolved above, and the
            -- fullscreen toggle must not also fire.
            if fourUpSwipeArmed then
                fourUpSwipeArmed = false
                trace("4f-up finish: swipe belonged to the carousel")
                return
            end
            -- The swipe belonged to the attach above. Checked immediately
            -- after the carousel, and before the empty-desktop test, so no
            -- later branch can maximize what was just attached.
            if fourUpAttachArmed then
                fourUpAttachArmed = false
                trace("4f-up finish: swipe belonged to the attach")
                return
            end
            local aws = hl.get_active_workspace()
            if not aws or not aws.id or aws.id < 1 then
                trace("4f-up finish: no usable workspace")
                return
            end
            if popup.is_workspace_empty(aws.id) then
                trace("4f-up finish: desktop went empty mid-swipe, not touching anything")
                return
            end
            trace("swipe up fired")
            local ok2, err2 = pcall(swipeUpBody)
            if ok2 then return end
            -- Written to a file, not printed: see the trace note above -- print()
            -- from this VM never reaches hyprland.log on this build.
            trace("action FAILED: " .. tostring(err2))
            local w = hl.get_active_window()
            if not w then return end
            if (w.fullscreen or 0) == 0 then popup.rememberSlot(w) end
            -- Same shape as swipeUpBody, and for the same reason: it COVERS
            -- (the compositor's internal fullscreen, client never told) rather
            -- than fullscreening the app, so this gesture can never put an app
            -- into its own fullscreen mode (the F11 case -- a browser losing
            -- its tabs). Going out it restores whatever the window actually
            -- was -- cover.exit for our own cover, or a real fullscreen (2)
            -- toggled off; the two never stack.
            if cover.isInternalCover(w) then
                cover.exit(w)
            elseif (w.fullscreen or 0) == 2 then
                hl.dispatch(hl.dsp.window.fullscreen({
                    mode = "fullscreen", action = "toggle", address = w.address }))
            else
                cover.toggle(w)
            end
        end
    }
})

-- (No animation leaf is set for fullscreening here: this build has no
-- `fullscreen` leaf -- setting one is an error, "no such animation leaf", and
-- a red badge on the config. See anchoredTransition above for how the way back
-- out of fullscreen is animated.)

-- ═══ Desktop swap: the "card whip" ════════════════════════════════════════
-- Not the usual horizontal conveyor: switching desktops now
--   1. holds a beat (the screen barely moves for the first third),
--   2. WHIPS vertically through the swap in one punchy motion,
--   3. settles hard, no float.
-- The direction flip (vertical instead of horizontal) plus the
-- anticipation-and-whip curve makes the swap read as flicking a card
-- off a deck rather than sliding a drawer.
--
-- `deskwhip` curve: cubic-bezier(0.42, 0.02, 0.16, 0.96) -- flat launch,
-- explosive middle, instant settle. Deliberately NOT an ease-out: the
-- stillness before the punch is the character of the motion.
hl.curve("deskwhip", {
    type = "bezier",
    points = {{0.42, 0.02}, {0.16, 0.96}}
})

-- The workspace glide itself: HORIZONTAL (the desktops are arranged left to
-- right, so the swap travels the way the bar's own widget reads), with a
-- follow-through settle. That curve choice is what makes it "go together
-- with the swipe": the native four-finger swipe drags the desktops 1:1 with
-- the fingers, and on release THIS animation finishes the trip -- so it must
-- start fast (carrying the hand's momentum) and ease out, not punch from a
-- standstill. The tiny ~5% overshoot lands the deck with a settle-bounce.
hl.curve("desksettle", {
    type = "bezier",
    points = {{0.16, 1.05}, {0.30, 1.0}}
})

-- ON, and SHORT (2026-11-26, third pass: "the desktops are ... teleporting").
--
-- The four-finger swipe is the native live drag again (hyprland/general.lua),
-- so this leaf is what carries the gesture over the line when the fingers
-- lift: the drag has already moved the desktops most of the way, and this
-- finishes the remaining distance instead of snapping it in one frame.
--
-- It is deliberately not the old 360 ms slide: speed 9 against
-- `desksettle` is a ~120 ms settle with the same tiny overshoot, short enough
-- that the motion reads as the hand's own momentum rather than as an
-- animation the desktop performs after you let go. `fadeSwitch` stays off
-- below -- a full-screen dim is exactly the kind of per-frame alpha pass this
-- machine cannot spare.
hl.animation({
    leaf = "workspaces",
    enabled = true,
    speed = 9,
    bezier = "desksettle"
})

-- The dim that used to separate the two decks mid-slide. With no slide left
-- to separate it has nothing to do, and as a full-screen alpha pass it was
-- the one part of the transition that composited the whole panel per frame.
hl.animation({
    leaf = "fadeSwitch",
    enabled = false
})

-- The special-workspace overlay (the dropdown deck) plays the same whip,
-- so every desktop change speaks one motion language.
hl.animation({
    leaf = "specialWorkspaceIn",
    enabled = true,
    speed = 3.4,
    bezier = "deskwhip",
    style = "slidevert"
})
hl.animation({
    leaf = "specialWorkspaceOut",
    enabled = true,
    speed = 3.0,
    bezier = "deskwhip",
    style = "slidevert"
})

-- ═══ Desktop switch: straight to the compositor ══════════════════════════
-- Nothing to do here. SUPER+digit used to be unbound and re-bound through
-- custom/scripts/anamorphic.py, which armed the anamorphic-illusion screen
-- shader around the switch. That shader has been off since it tore mid-hold
-- on this machine (see the driver: unless II_ANAMORPHIC_ON is set it just
-- dispatches the switch), so the binding bought nothing and cost ~90 ms of
-- Python startup between the keypress and the dispatch -- precisely the beat
-- that made a desktop change read as a teleport.
--
-- Upstream's binds (hyprland/keybinds.lua, which loads before this file) are
-- already the right ones: `hl.dispatch(hl.dsp.focus({ workspace =
-- workspace_in_group(i) }))`, on the number row, the raw keycodes and the
-- numpad. They are left alone, so the switch starts on the keypress frame and
-- plays the `workspaces` slide configured above -- the same horizontal glide
-- the four-finger swipe finishes with, with `fadeSwitch` dimming the desktop
-- you are leaving. The notification click in the shell (services/
-- Notifications.qml) goes through that one dispatcher as well, so both ways
-- of arriving on an app's desktop look alike.
-- (The bar's desktop clicks and scroll wheel still call the driver; the
-- indirection is harmless there because the shader is off, it just carries
-- the same ~90 ms of latency.)

-- ═══ Pinch: open/close the wallpaper carousel ═════════════════════════
--
-- REQUESTED (2026-09-26): the wallpaper pill is gone; the wallpaper carousel
-- (the shell's "theatre", modules/ii/background/WallpaperModal.qml) opens by
-- PINCHING OUT on the touchpad, and only when the ACTIVE DESKTOP IS EMPTY --
-- no app window on it. Pinching in closes it again (and while it is open
-- there is by definition nothing else on the desktop, so the empty check
-- costs nothing there).
--
-- Like every gesture this fires once, on completion: no distance, no live
-- scale -- so both directions get one decisive action. The empty-desktop
-- rule is the same one the retired pill's own gesture layer used (zero
-- mapped windows on the active workspace; special workspaces never count).
-- 3-finger pinch is deliberately untouched: it stays the fullscreen toggle
-- from the base config.
local function desktopIsEmpty()
    local active = hl.get_active_workspace()
    if not active or not active.id or active.id < 1 then return false end
    for _, w in ipairs(hl.get_windows() or {}) do
        if w.workspace and w.workspace.id == active.id
            and w.mapped ~= false and w.hidden ~= true then
            return false
        end
    end
    return true
end

hl.gesture({
    fingers = 2,
    direction = "pinchout",
    disable_inhibit = true,
    action = function()
        if not desktopIsEmpty() then return end
        hl.dispatch(hl.dsp.global("quickshell:wallpaperStageOpen"))
    end
})

hl.gesture({
    fingers = 2,
    direction = "pinchin",
    disable_inhibit = true,
    action = function()
        -- No empty-desktop gate on the way in: closing what is open must
        -- always work, whatever the desktop looks like behind the modal.
        hl.dispatch(hl.dsp.global("quickshell:wallpaperStageClose"))
    end
})

-- SUPER + 3-finger swipe UP: the second way into the wallpaper carousel.
-- Same empty-desktop rule as the pinch (both were requested together):
-- desktops with app windows keep the swipe for the window gestures (the
-- popup morph / fullscreen toggle). The plain 3-finger up stays the popup
-- morph / fullscreen toggle; this SUPER variant only ever opens the
-- carousel -- it must not double as a close, so a misfire on a busy desktop
-- does nothing instead of closing something.
hl.gesture({
    fingers = 3,
    direction = "up",
    mods = "SUPER",
    disable_inhibit = true,
    action = function()
        if not desktopIsEmpty() then return end
        hl.dispatch(hl.dsp.global("quickshell:wallpaperStageOpen"))
    end
})

-- SUPER + 3-finger swipe DOWN closes the carousel: the mirror of the open
-- gesture, so both hands-full gestures are reversible without a pinch.
hl.gesture({
    fingers = 3,
    direction = "down",
    mods = "SUPER",
    disable_inhibit = true,
    action = function()
        hl.dispatch(hl.dsp.global("quickshell:wallpaperStageClose"))
    end
})

-- ═══ New windows must not cover the desktop ═════════════════════════════
--
-- REQUESTED (2026-09-26): SUPER+Return opened the terminal FULLSCREEN over
-- the apps already on the desktop — "it hides the other desktop apps". The
-- repro (probe + clients polling) showed it is not the terminal bind at all:
-- this fork's dwindle hands EVERY new tiled window a maximized frame on
-- arrival (fs=1 at ~200ms, the live client list confirms it for kitty and
-- for any other class), which demotes whatever held the screen before it —
-- so any app launched from anywhere lands covering the desktop. The
-- fullscreen-first DESIGN stays: a window arriving on an EMPTY desktop (or
-- being the only one there) still gets the whole screen; that is the
-- desktop's identity. What is removed is only the eviction: when the target
-- desktop ALREADY has windows, the newcomer opens as a plain tile beside
-- them instead of stealing the screen. Applies to every application (the
-- rule is "any window", not per-class), and deliberately also to dialogs —
-- a dialog on a busy desktop is equally a tile, and the float rules below
-- still apply on top of this for the ones that float.
--
-- Mechanics, the parts that were learned the hard way:
--   * `hl.on("window.open", ...)` fires AT MAP TIME — but the tiler applies
--     the maximized frame LATER (~200ms after map on this build, measured);
--     a single early check would read fs=0 and do nothing. So the check is
--     a RETRY LOOP: every 60ms for up to ~1.2s, until the window's state
--     settles (maximized -> demote and stop; still tiled past the window ->
--     give up quietly).
--   * Dispatchers in this build ignore `{ address = ... }` for some verbs;
--     acting on `hl.dsp.focus({window = w})` first is the reliable way to
--     aim the fullscreen dispatcher at the right window (the codebase's own
--     "focus-then-act" pattern, as used by the swipe-down close).
--   * `action = "unset"` (not "toggle") is idempotent: a double delivery of
--     the event can never RE-maximize the window.
--   * The window may already be gone when a retry runs (fast apps, spawns
--     that fail) — every step is guarded and pcall-wrapped so a dying
--     window can never take the config down.
--   * Special workspaces (the minimized store) are skipped entirely: their
--     windows are hidden by definition and must not be unmapped/rearranged.
--   * Only windows on the ACTIVE workspace are demoted: that is the whole
--     SUPER+Return case (spawns follow focus here), and it means a window
--     an app restores onto a BACKGROUND desktop can never yank the view
--     there — the focus-then-act dispatch below would otherwise do that.
--     Background arrivals keep the fullscreen-first frame; the user meets
--     them on navigation, where the empty-desktop design still applies.
-- A DIALOG must never be able to disturb the window it was opened from.
-- Two bugs came out of that not being true here, both reported as "clicking
-- a dropdown (Auswählen) breaks the app":
--
--   1. A FULLSCREEN app lost its fullscreen the instant a chooser opened.
--      The picker is its own window, and it is not floating (the float rule
--      loses the race to the catch-all float=false -- see the picker block in
--      rules.lua), so the count below saw TWO tiled windows on the desktop
--      and unset fullscreen on the parent. Reproduced: brave went fs=2 at
--      16:11:44 to fs=0 the frame org.hypr.Explorer.Picker appeared.
--   2. An ATTACHED app visibly reflowed for about a second on every click.
--      Same count, opposite direction: the picker joined the tiler, so the
--      parent's tile was recomputed (measured live: brave's y went 96 -> 6 ->
--      96 across consecutive frames as the picker was placed and the layout
--      settled).
--
-- So the fix is not in the fullscreen logic at all -- it is to make sure a
-- DIALOG is never treated as an occupant of the layout. The picker, portal
-- dialogs, polkit agents and the "wants to open/save" prompts are all
-- dialogs; they float, they are transient, and they must be invisible to
-- every count below.
--
-- Matching is by CLASS, deliberately, and the list is the same one the float
-- rules use. Matching by title alone was not enough: the chooser's title is
-- set by whoever opened it ("Auswählen", "Save As", a file name), which is
-- exactly the "dropdown menus like in the image" case, and no title pattern
-- covers every one of them.
local DIALOG_CLASSES = {
    ["org.hypr.Explorer.Picker"] = true,   -- every portal Open/Save dialog
    ["org.hypr.Explorer"] = true,         -- the file manager itself
    ["xdg-desktop-portal-gtk"] = true,
    ["xdg-desktop-portal-gtk4"] = true,
}

-- Portals pick their window class at runtime, so a substring match on
-- "portal" and "polkit" is the net for the ones not listed by name. Kept
-- narrow on purpose: this predicate EXCLUDES a window from the layout logic
-- below, so a false positive would let a real app cover the desktop.
function isDialogClass(class)
    local c = tostring(class or "")
    if DIALOG_CLASSES[c] then return true end
    if c:find("portal", 1, true) then return true end
    if c:lower():find("polkit", 1, true) then return true end
    return false
end

hl.on("window.open", function(w)
    local addr = tostring(w)
    local tries = 0
    local function check()
        pcall(function()
            local wins = hl.get_windows() or {}
            local live = nil
            for _, x in ipairs(wins) do
                if tostring(x) == addr then live = x break end
            end
            if not live then return end -- gone: nothing to do, stop
            local ws = live.workspace
            if not ws or (ws.id or 0) < 1 then return end -- special/hidden
            -- Dialogs are not ours: not counted as occupants below, and never
            -- demoted themselves.
            if live.floating or isDialogClass(live.class) then return end
            local act = hl.get_active_workspace()
            if not act or act.id ~= ws.id then return end -- background spawn
            if (live.fullscreen or 0) ~= 0 then
                -- The expanded frame has landed (or was already there).
                --
                -- UNCONDITIONAL, and this used to be gated on the desktop
                -- already being occupied (`if count > 1`, counting the
                -- non-dialog, non-floating windows on the workspace). That
                -- gate meant the ONE case nobody wants was the only case
                -- left alone: start an app on an empty desktop, it is the
                -- only window there, so it kept the fullscreen-first frame
                -- and filled the screen, while every arrival onto a busy
                -- desktop was demoted. The count is gone rather than kept
                -- as dead code.
                --
                -- This is the same rule as `float = false` in rules.lua,
                -- applied to the other half of "attached": a window that
                -- starts covering the whole monitor is not attached to
                -- anything, it is a card on top of the desktop.
                --
                -- Mirror anchoredTransition's mode pick: unsetting
                -- "maximized" on a TRUE fullscreen window would stack
                -- states — leave the window in the mode it is in.
                local mode = ((live.fullscreen or 0) == 2) and "fullscreen" or "maximized"
                hl.dispatch(hl.dsp.focus({ window = live }))
                hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "unset" }))
                return -- settled: stop watching
            end
            -- Not expanded YET — the tiler may still be about to do it.
            tries = tries + 1
            if tries < 20 then hl.timer(check, { timeout = 60, type = "oneshot" }) end
        end)
    end
    hl.timer(check, { timeout = 60, type = "oneshot" })
end)

-- ═══ A window that opens over a fullscreen app no longer evicts it ═════
--
-- REVERSAL (2026-11-16). This used to be a hook -- "a new app must be SEEN, so
-- a fullscreen neighbour steps aside": it found the expanded incumbent and
-- un-fullscreened it (or exited a cover, or shrank a floating one), then
-- handed focus to the newcomer. The user has since asked for the opposite:
-- "instead of minimizing the fullscreen, I want a small signal that something
-- has opened in the background". The eviction therefore has to go from both
-- places it existed in:
--
--   * the compositor's own policy. Measured while the hook was written: with
--     the hook disabled, the fullscreen window still dropped to fs=0 at about
--     300ms. That is `misc:on_focus_under_fullscreen`, and custom/env.lua now
--     sets it to 0 -- the newcomer opens BEHIND the fullscreen window without
--     being focused, and the fullscreen window is left alone.
--   * the hook that used to live here, which demoted the incumbent itself so
--     that the newcomer could be seen.
--
-- What replaces the reveal is a signal rather than a rearrangement: while a
-- fullscreen window covers its monitor, the shell draws one small card naming
-- the window that just arrived (modules/ii/bar/BackgroundArrival.qml, on the
-- overlay layer so it renders above the fullscreen client). Nothing steals
-- focus, nothing leaves fullscreen, and going to look stays the user's
-- decision -- SUPER+Tab and the overview do that exactly as before.
--
-- The case above is deliberately untouched: a window that itself ARRIVES
-- fullscreen is still demoted to a tile. That is the newcomer taking the whole
-- screen, not the incumbent being pushed off it.
--
-- Set HERE rather than in custom/env.lua, which is sourced before
-- hyprland/general.lua: that file sets 2 itself, so an early override is
-- simply overwritten. This file is sourced after it, which is why the value
-- below is the one the compositor runs with. Verified after a reload with
-- `hyprctl getoption misc:on_focus_under_fullscreen`.
hl.config({
    misc = {
        on_focus_under_fullscreen = 0,
    },
})
-- ── And a restore, for the half the option does not cover ───────────────
--
-- The option governs what the COMPOSITOR does with a focus request. It does
-- not stop the rest of this config, and measured on this desktop an arrival
-- still left the incumbent out of fullscreen with the option at 0 -- the
-- tiler gives every new window a maximized frame on arrival, so the
-- workspace's expanded state changes underneath the window that had it.
--
-- So the incumbent is put back. Its address and mode are remembered at map
-- time, and a beat later -- twice, because the burst settles across several
-- frames -- the fullscreen is re-asserted if it went missing. The guards are
-- the part that matters, because this is the one thing here that could fight
-- the user:
--
--   * only an incumbent that WAS fullscreen at map time is restored;
--   * a window that is still fullscreen is left alone (the common case);
--   * nothing happens once the active desktop has changed, so navigating away
--     to go and look at the newcomer ends the matter immediately;
--   * it gives up after two tries (~1.1s) and never re-arms, so a deliberate
--     SUPER+F inside that second costs at most one extra press.
-- ── ...EXCEPT when the arrival is one a click asked for ────────────────
--
-- The card and the restore above are the answer to a PASSIVE arrival. A
-- notification click is the opposite: the user has already named the app, so
-- services/Notifications.qml un-fullscreens the covering window itself and
-- focuses/launches the sender. This hook would cover it again ~1s later, which
-- is why the shell leaves a marker just before it acts:
--
--   $XDG_RUNTIME_DIR/ii-notify-reveal.json   {"ts": <unix-seconds>}
--
-- Fresh (within the window below) = "the next arrival is a reveal, do not
-- restore". The shell removes it once its own reveal has run -- or when its
-- 15-second wait expires -- so it can never excuse a later, unrelated arrival.
-- Read, never deleted here: a launch that maps several windows (an Electron
-- splash and then the real one) must not have its second window covered, and
-- the shell is the one that knows when the reveal is done.
local NOTIFY_REVEAL_PATH = (os.getenv("XDG_RUNTIME_DIR") or "/tmp")
    .. "/ii-notify-reveal.json"
local NOTIFY_REVEAL_WINDOW = 15

local function notificationRevealFresh()
    local fh = io.open(NOTIFY_REVEAL_PATH, "r")
    if not fh then return false end
    local body = fh:read("*a") or ""
    fh:close()
    local ts = tonumber(body:match('"ts"%s*:%s*(%d+)'))
    if not ts then return false end
    return (os.time() - ts) <= NOTIFY_REVEAL_WINDOW
end

hl.on("window.open", function(w)
    local newcomer = w.address
    if newcomer == nil then return end
    if notificationRevealFresh() then
        tracef("fullscreen: %s arrived for a notification reveal, incumbent left alone",
            tostring(w.class))
        return
    end
    -- Only a SCRIPT launch keeps a cover up (the arrival rule above). A click
    -- ("asked") or the app's own spawn ("none") takes the screen: the shell's
    -- BackgroundArrival hands it over, and restoring the cover here is the
    -- fight that kept the screen on the old app. The source is checked when
    -- the restore timer fires, because at window.open the newcomer is usually
    -- not in the live list yet.
    pcall(function()
        local act = hl.get_active_workspace()
        if not act then return end
        local incumbent, mode = nil, nil
        for _, other in ipairs(hl.get_windows() or {}) do
            if other.address ~= newcomer
                and other.workspace and other.workspace.id == act.id
                and (other.fullscreen or 0) ~= 0 then
                incumbent = other.address
                mode = ((other.fullscreen or 0) == 1) and "maximized" or "fullscreen"
                break
            end
        end
        if not incumbent then return end

        -- A close or explicit fullscreen exit is the user's decision. Do not
        -- restore this window while that decision is fresh: the arrival hook
        -- used to put it back fullscreen twice on the way out, causing the
        -- open-close-open-close flicker after a new window was opened.
        local function deliberateExit()
            return type(deliberateDemote) == "table"
                and deliberateDemote[incumbent] ~= nil
                and (os.time() - deliberateDemote[incumbent]) <= 5
        end
        if deliberateExit() then return end

        local function restore(triesLeft)
            pcall(function()
                if deliberateExit() then return end
                local live = findWindow(incumbent)
                if not live then return end
                local now = hl.get_active_workspace()
                if not now or now.id ~= act.id then return end
                if (live.fullscreen or 0) ~= 0 then return end   -- still expanded
                if not isScriptArrival(newcomer, w) then
                    tracef("fullscreen: %s arrived by click/app, cover left to step aside",
                        tostring(live.class))
                    return
                end
                hl.dispatch(hl.dsp.focus({ window = live }))
                hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "set" }))
                tracef("fullscreen: restored %s after %s arrived",
                    tostring(live.class), tostring(newcomer))
            end)
            if triesLeft > 1 then
                hl.timer(function() restore(triesLeft - 1) end,
                    { timeout = 650, type = "oneshot" })
            end
        end
        hl.timer(function() restore(2) end, { timeout = 380, type = "oneshot" })
    end)
end)

-- ═══ The file chooser must be a DIALOG, not a tile ═════════════════════
--
-- rules.lua gives org.hypr.Explorer.Picker a `float = true` rule, and the
-- comment above it explains why that alone is not enough: the catch-all
-- `float = false` RE-ASSERTS ITSELF after map-time state changes, so a
-- runtime float dispatch loses the race and the picker stays TILED.
--
-- That comment describes the working recipe as "this rule is the login-time
-- baseline, and the picker ALSO anchors itself live with address-targeted
-- dispatches" -- but that second half did not exist in this file. Only the
-- baseline did, so the picker arrived tiled, which is both reported bugs:
-- a fullscreen app lost its fullscreen, and an attached app reflowed for
-- about a second. This is that missing half.
--
-- Why a retry loop and not a single dispatch: the tiler applies its own
-- layout ~200ms after map on this build, and the catch-all re-asserts inside
-- that window. Floating once at map time is undone. Retrying for a short
-- while is the same technique the hook above uses, for the same reason.
--
-- Sized and placed from the FOCUSED MONITOR rather than the active one: the
-- dialog must land on the monitor the app that opened it is on. The
-- dispatcher's move() rejects expression strings, so the coordinates are
-- computed here.
--
-- Deliberately NO pin. A pinned window follows every desktop switch, which
-- is the "the chooser did not stay on the desktop I opened it on" report;
-- a floating window is already independent of the tiler and stays put.
hl.on("window.open", function(w)
    local addr = tostring(w)
    local tries = 0
    local function anchor()
        pcall(function()
            local live = nil
            for _, x in ipairs(hl.get_windows() or {}) do
                if tostring(x) == addr then live = x break end
            end
            if not live then return end
            if live.class ~= "org.hypr.Explorer.Picker" then return end
            local ws = live.workspace
            if not ws or (ws.id or 0) < 1 then return end

            -- SET, not "unset" -- and that is the whole fix for a picker
            -- that flickered between 780x560 and a full-height tile.
            --
            -- This used to say `action = "unset"` under a comment claiming
            -- that was the idempotent choice. It is the opposite: "unset"
            -- means REMOVE from floating, i.e. RE-ATTACH TO THE TILER. The
            -- picker was therefore being tiled by this hook 12 times, 60ms
            -- apart, while explorer.py's own `_hypr_anchor` was floating it
            -- 10 times, 180ms apart. Two loops, two opposite verbs, and the
            -- dialog visibly flipped: measured live at 780x560/floating ->
            -- 802x988/tiled -> 780x560/floating -> 802x988/tiled, settling
            -- only once this hook ran out of retries. That is the "glitches
            -- strongly" and "sizing off everywhere" report.
            --
            -- "set" is also the idempotent one here: floating an
            -- already-floating window is a no-op, whereas "unset" on a
            -- floating window always produces a visible re-tile.
            --
            -- FOCUS FIRST, then float with NO address. Measured on this build:
            -- `float({... , address=...})` is accepted and returns ok but
            -- does nothing. Focusing first and dispatching against the
            -- focused window works, and is the codebase's own idiom (see the
            -- demotion hook above and the four-finger-down close).
            hl.dispatch(hl.dsp.focus({ window = live }))
            -- FLOAT ONLY IF IT IS NOT ALREADY FLOATING.
            --
            -- `action = "set"` is NOT idempotent on this build. Measured on a
            -- live save dialog, dispatching it three times in a row:
            --
            --   before      floating=False size=[802, 988]
            --   after set #1 floating=True  size=[780, 560]
            --   after set #2 floating=False size=[791, 988]
            --   after set #3 floating=True  size=[780, 560]
            --
            -- It TOGGLES. So this line used to be the cause of the whole
            -- "glitches strongly / sizing off everywhere" report rather than
            -- the cure for it: every tick of the retry loop re-asserted
            -- float on a dialog that was already floating and pushed it
            -- straight back into the layout, and the next tick pulled it out
            -- again. That is the 780x560 <-> 802x988 flip, measured
            -- repeatedly on real opens, and it is why the dialog could not
            -- settle no matter how long the loop watched.
            --
            -- The codebase already had the answer and this hook had been
            -- ignoring it: setFloat() at the top of this file guards on
            -- `isFloating(addr) == on` for exactly this reason, and the
            -- "only if it is still floating" check before the unset at the
            -- end of the swipe-to-tile gesture is the same idea.
            if not live.floating then
                hl.dispatch(hl.dsp.window.float({ action = "set" }))
            end

            -- ACT ONLY WHEN WRONG.
            --
            -- The resize/move below used to run on EVERY tick, unconditionally,
            -- for as long as the loop lasted. Each one is a forced relayout of
            -- the chooser's grid and sidebar, so a dialog that was already
            -- correct was still being re-laid-out a dozen times in the first
            -- second -- the shimmer that made the panel look like it was
            -- "sizing off everywhere" even in the frames where its geometry
            -- was right. Geometry is read BEFORE dispatching and the whole
            -- block is skipped when it already matches.
            local sz0 = live.size
            local at0 = live.at
            -- CENTRED, AND AT MOST HALF THE SCREEN IN EACH DIRECTION.
            --
            -- This used to place the chooser flush to the TOP-RIGHT corner,
            -- which read as an attached panel rather than a dialog that had
            -- come and would go. Centred is the same card the shell's own
            -- popups draw.
            --
            -- Coordinates are computed HERE because move() rejects expression
            -- strings. Monitors report PHYSICAL width/height while the
            -- geometry dispatchers work in LOGICAL units, so the scale is
            -- divided out: using the raw numbers halves the offset on a
            -- scaled display instead of centring it.
            local mon = live.monitor
            local want_w, want_h, want_x, want_y
            if mon then
                local sc = (mon.scale or 1)
                if sc <= 0 then sc = 1 end
                local mw = math.floor((mon.width or 1920) / sc + 0.5)
                local mh = math.floor((mon.height or 1080) / sc + 0.5)
                want_w = math.min(780, math.floor(mw / 2))
                want_h = math.min(520, math.floor(mh / 2))
                want_x = (mon.x or 0) + math.floor((mw - want_w) / 2)
                want_y = (mon.y or 0) + math.floor((mh - want_h) / 2)
            end
            local already_centred = false
            if sz0 and at0 and want_w then
                already_centred = math.abs((sz0.x or 0) - want_w) < 6
                    and math.abs((sz0.y or 0) - want_h) < 6
                    and math.abs((at0.x or 0) - want_x) < 6
                    and math.abs((at0.y or 0) - want_y) < 6
            end

            -- The rules.lua `size` is applied by the same map-time state change
            -- the catch-all overrides, so it is lost in exactly the same way
            -- the float is -- the dialog needs its geometry given live too.
            --
            -- No `address` on either: same measured reason as the float
            -- above -- these act on the focused window, which is the picker we
            -- just focused.
            if mon and not already_centred then
                hl.dispatch(hl.dsp.window.resize({ x = want_w, y = want_h }))
                hl.dispatch(hl.dsp.window.move({ x = want_x, y = want_y }))
            end
            -- WATCH LONGER THAN YOU ACT -- the same distinction explorer.py's
            -- _hypr_anchor makes, and for the same reason.
            --
            -- Acting is conditional (the dispatches above run only when the
            -- window is real, and resize/move only matter when the geometry
            -- is off), but WATCHING is not conditional on being right: the
            -- catch-all `float = false` re-asserts ~200ms after map, so a
            -- loop that returns the first time it sees a correct 780x560
            -- float stops BEFORE the re-assert and leaves the dialog tiled
            -- at 802x988. The floor below is what keeps it watching through
            -- that window; without it, speeding the first tick up made the
            -- dialog end up TILED on three of five measured opens.
            local sz = live.size
            local geom_ok = live.floating and already_centred
            tries = tries + 1
            if geom_ok and tries >= 12 then return end
            if tries >= 24 then return end
            -- Fast ticks through the vulnerable window, then a slower tail.
            -- Ten 12ms retries cover the ~200ms the tiler needs to
            -- re-assert; the geometric check means none of them re-lay-out
            -- a dialog that is already right.
            local delay = tries < 10 and 12 or 60
            hl.timer(anchor, { timeout = delay, type = "oneshot" })
        end)
    end
    -- 1ms, not 10ms and not the 40ms this used to be. The catch-all in
    -- rules.lua has ALREADY stretched the window into the layout by the time
    -- a 40ms timer runs -- the comment on the second window.open hook below
    -- records that measurement (40ms produced a full-size window, 1ms
    -- produced the correct one), and the same race applies here with the
    -- same answer. The loop's later ticks are the ones that fight the
    -- re-assert; this first one is the one that gets in before the tiler has
    -- sized the dialog.
    hl.timer(anchor, { timeout = 1, type = "oneshot" })
end)

-- ═══ An app's SECOND window is a popup; the app itself stays attached ════
--
-- The catch-all in rules.lua attaches EVERY window to the tiler. That is
-- right for applications and wrong for the dialogs an application opens: a
-- GTK "Preferences" window or an Electron "About" box is sized by its parent
-- and is unusable stretched across the screen. rules.lua could only fix that
-- with a list of dialog TITLES, and a list is always one release behind --
-- which is why "that dialog opened fullscreen" kept coming back.
--
-- Hyprland gives rules no way to ask "is this window transient for another":
-- xdg popups are not toplevels at all, and transient-for is not exposed to
-- the config. So the test here STARTS from the one thing a dialog always is
-- and an application window never is: IT IS NOT THE FIRST WINDOW OF ITS
-- APP -- and that used to be the whole test, which is why a private browser
-- window and a keybind-opened terminal floated. It is now the first gate of
-- a three-signal verdict (class, title, size); see "The middle ground"
-- below for the rest and for why the sibling test cannot stand alone.
--
-- Deliberately NOT applied to:
--   * the shell's own windows (settings, the task manager, the files app) --
--     they are chrome, not popups. The launcher's search bar, the tray menu
--     and every other panel the shell draws are LAYER surfaces, so they are
--     not toplevels and can never reach this code at all;
--   * the Explorer and its picker -- they carry their own geometry rules and
--     their own live hook above;
--   * portals and polkit agents -- already floated by rules.lua, and their
--     size is dictated by the portal that asked for them.
local popupExempt = {
    -- The shell's own windows: settings, the task manager and the files app.
    -- BOTH spellings, because the one that was here was the wrong one -- a
    -- Quickshell toplevel reports its class as `org.quickshell` (read off the
    -- running windows with `hyprctl clients`), so the `quickshell` key matched
    -- nothing, and every SECOND window of a shell app was judged a popup and
    -- floated at its own size. That is exactly the window which has to tile
    -- now: the files app opens a new window per launch (2026-10-14,
    -- filemanager.qml) and its 2nd, 3rd and 4th windows came up floating
    -- 1100x760 instead of taking a tile like any other app.
    ["quickshell"] = true,
    ["org.quickshell"] = true,
    ["org.hypr.Explorer"] = true,
    ["org.hypr.Explorer.Picker"] = true,
}

local function popupExemptClass(cls)
    if popupExempt[cls] then return true end
    if not cls then return true end
    local lower = string.lower(cls)
    if string.find(lower, "portal", 1, true) then return true end
    if string.find(lower, "polkit", 1, true) then return true end
    return false
end

-- ═══ Per-app popup handling: the settings switch ═════════════════════
--
-- The classifier above has no off switch: for every app it decides that a
-- second window is a popup. That is right often enough that it should stay
-- the default, and wrong for the apps whose "second window" is a real
-- application window -- TradingView among them.
--
-- The exceptions are owned by the shell (Settings -> Apps), which writes one
-- app class per line to a file in the cache. This side only reads it.
--
-- WHY A FILE: the classifier runs on every window open, and asking the shell
-- over IPC would spawn a `qs` process each time -- tens of milliseconds on
-- the critical path of a window appearing.
--
-- WHY THE FILE LISTS THE EXCEPTIONS: a missing or empty file has to mean
-- "everything behaves as it always has", because the shell may not be
-- running and the cache may have been cleared. If the file listed the
-- inventory instead, those two states would silently mean "nothing floats",
-- which is the one outcome a user cannot diagnose from the symptom.
--
-- Read at most every POPUP_OFF_TTL seconds. The same window is judged
-- several times (the rule re-asserts on later ticks to fight the tiler), and
-- re-opening the file on each of those is the sort of thing that turns a
-- 1ms rule back into a slow one.
local POPUP_OFF_PATH = ((os.getenv("XDG_CACHE_HOME")
    or ((os.getenv("HOME") or "/tmp") .. "/.cache")) .. "/quickshell/popup-handling-off.txt")
local POPUP_OFF_TTL = 2

local popupOffCache = nil
local popupOffReadAt = 0

-- True when the shell has switched popup handling OFF for this app, i.e.
-- every window of it attaches to the tiler like a first window does.
local function popupHandlingOff(cls)
    if not cls then return false end
    local now = os.time()
    if popupOffCache == nil or (now - popupOffReadAt) >= POPUP_OFF_TTL then
        local set = {}
        local f = io.open(POPUP_OFF_PATH, "r")
        if f then
            for line in f:lines() do
                local c = line:gsub("^%s+", ""):gsub("%s+$", "")
                -- Lower-cased on both sides: Hyprland's class and the shell's
                -- app id are the same string in practice, but not reliably
                -- the same case, and a switch that silently does nothing
                -- because of a capital letter is indistinguishable from a
                -- switch that does not work.
                if c ~= "" then set[string.lower(c)] = true end
            end
            f:close()
        end
        popupOffCache = set
        popupOffReadAt = now
    end
    return popupOffCache[string.lower(cls)] == true
end

-- ═══ An app's SECOND window: popup or real window? ═══════════════════
--
-- THE HISTORY, because the symptom looked like something else. The rule
-- here used to be the sibling test ALONE:
--
--     if siblingsOfClass(liveCls, addr) >= 1 then float + centre end
--
-- and it read on the desktop as "any window not opened from the menu
-- floats". Being precise about this matters because the fix depends on it:
-- the sibling test counts OTHER toplevels of the same class. A window
-- opened from the LAUNCHER is normally its app's FIRST window, so 0
-- siblings, so it tiled. A window opened from INSIDE a running app -- the
-- browser's own File > New Private Window, a keybind opening a terminal
-- while a terminal is already running -- is that app's SECOND window, so
-- 1 sibling, so it floated. The launcher was never tested; what was
-- actually being tested was the window's POSITION IN THE APP'S HISTORY.
--
-- ═══ The middle ground: POPUP or APPLICATION ═══════════════════════════
--
-- REQUESTED (2026-09-30): "any window not opened from the menu floats" is
-- wrong in three named ways. The sibling test below cannot tell a dialog
-- from a second REAL window, because both are "a window of an app that
-- already had one":
--
--   * a private/incognito browser window opened from the browser's own
--     menu -- a full application window, and it must be ATTACHED;
--   * a terminal opened from a keybind while a terminal is already running
--     -- also an application window, and it must be ATTACHED;
--   * a temporary verification window -- captcha/anti-bot popups, the
--     screen-share chooser, permission/certificate/print dialogs -- which
--     must FLOAT, because it is sized by its parent and is unusable
--     stretched across the screen.
--
-- So "second window" stops being the answer on its own and becomes one of
-- three signals, in this order:
--
--   1. CLASS. Terminals and browsers are APPLICATION windows; every window
--      of those classes is attached unless it is recognisably a popup (2)
--      or recognisably small (3). This is what makes the private window
--      tile without having to detect "private" at all -- there is nothing
--      to detect, the window is simply never a popup candidate.
--   2. TITLE. The dialog wordings the popups actually use ("Print",
--      "Permission Request", "Verifying you are human", "Choose what to
--      share"). Deliberately the exact dialog phrasing, never a word like
--      "Permission" or "Certificate" on its own -- a web page titled
--      "Permissions" must not turn its browser window into a popup.
--   3. SIZE. The app's OWN requested geometry, read on the first tick
--      where the window exists and before the tiler has stretched it. Small
--      (< 62% of the work area in both directions) = popup. This is the
--      generic fallback: it covers captcha windows whose title we do not
--      recognise, and it is why an unknown app's second window is only
--      floated when it is actually small.
--
-- Anything else -- a second window that arrived at (or near) full size --
-- is an application window and stays attached. That is the answer for
-- every private browser window, whatever it is titled.
local TERMINAL_CLASSES = {
    -- A terminal's second window is ALWAYS an application window: a
    -- keybind-opened kitty while kitty is already running is the worked
    -- example, and it used to float loose on top of the desktop every
    -- single time. There is no kitty dialog to catch, so these are exempt
    -- from the popup test outright rather than merely unlikely.
    ["kitty"] = true,
    ["kitty-icbns"] = true,
    ["foot"] = true,
    ["footclient"] = true,
    ["alacritty"] = true,
    ["Alacritty"] = true,
    ["ghostty"] = true,
    ["wezterm"] = true,
    ["wezterm-gui"] = true,
    ["konsole"] = true,
    ["gnome-terminal"] = true,
    ["gnome-terminal-server"] = true,
    ["org.gnome.Console"] = true,
    ["xterm"] = true,
    ["XTerm"] = true,
    ["st"] = true,
    ["contour"] = true,
    ["rio"] = true,
}

-- Browsers. Every browser window is attached -- normal, private and
-- incognito alike -- so nothing here has to detect "private" at all; the
-- private window simply never becomes a popup candidate. The popups these
-- apps open are recovered by the title patterns or by arriving small.
local BROWSER_CLASSES = {
    ["brave-browser"] = true,
    ["brave"] = true,
    ["firefox"] = true,
    ["firefox-esr"] = true,
    ["firefoxdeveloperedition"] = true,
    ["org.mozilla.firefox"] = true,
    ["chromium"] = true,
    ["chromium-browser"] = true,
    ["google-chrome"] = true,
    ["google-chrome-stable"] = true,
    ["vivaldi-stable"] = true,
    ["opera"] = true,
}

-- The wordings a popup actually arrives with. Patterns, not plain words:
-- a rule (or this hook) that matches "Permission" also matches a web page
-- titled "Permissions", and would float that page's browser window.
local POPUP_TITLE_PATTERNS = {
    "^Print$",
    "^Print%.%.%.$",
    "^Print Preview",
    "^Page Setup$",
    "^Certificate Viewer",
    "^View Certificate",
    "^Site Information",
    "^Permission Request",
    "^Firefox is requesting",
    -- Lua patterns have no alternation: `|` is a literal character, so
    -- "wants to (open|save)" would never match the real title
    -- "brave.com wants to open" -- it would match the literal text
    -- "wants to (open|save)" and float nothing. One pattern per verb.
    "wants to open",
    "wants to save",
    "wants to connect",
    "^Verifying you are human",
    "^Just a moment",
    "^Attention Required",
    "^Checking your browser",
    "^Are you a robot",
    "^Verify (that )?you are",
    "^Choose what to share",
    "^Select a window to share",
    "^Select a Window or Screen to Share",
    "^Share your (screen|window)",
    "^Sharing your (screen|window)",
    "^Screen(sharing| Sharing) ",
    "^Capture your screen",
    "^Choose a Window",
}

local function isPopupTitle(title)
    if not title or title == "" then return false end
    for _, pat in ipairs(POPUP_TITLE_PATTERNS) do
        if string.match(title, pat) then return true end
    end
    return false
end

-- Is this window's OWN geometry small enough to be a dialog?
--
-- Read on the first tick where the window exists. That matters: by the time
-- the tiler has finished (about 200ms after map on this build) EVERY new
-- window is stretched to the whole layout, and the test would then read
-- "big" for every window including the popups it exists to catch. The first
-- observation is the app's own request.
local function isPopupSized(live, frac)
    local mon = live.monitor
    local size = live.size
    if not mon or not size then return nil end -- unknown yet: ask again
    local mscale = mon.scale or 1
    if mscale <= 0 then mscale = 1 end
    local mw = math.floor((mon.width or 1920) / mscale + 0.5)
    local mh = math.floor((mon.height or 1080) / mscale + 0.5)
    local ww = size.x or mw
    local wh = size.y or mh
    if ww <= 0 or wh <= 0 then return nil end
    frac = frac or 0.62
    return (ww < mw * frac) and (wh < mh * frac)
end

-- How many OTHER toplevels of this class are mapped. Counted across desktops
-- on purpose: an app with a window on desktop 1 that opens another window on
-- desktop 3 is still an app that already had a window.
--
-- Addresses are compared RAW, never through tostring(): findWindow() (and so
-- setFloat, isFloating and focusAddr) compares w.address for EQUALITY, so a
-- stringified address silently fails every lookup -- which is exactly how this
-- rule managed to run, match its own class, and still do nothing at all.
local function siblingsOfClass(cls, addr)
    local n = 0
    for _, x in ipairs(hl.get_windows() or {}) do
        if x.address ~= addr then
            local c = x.class or x.initialClass
            if c == cls then n = n + 1 end
        end
    end
    return n
end

-- Put the dialog at a size you can actually use, centred on the monitor the
-- opening app is on.
--
-- The 1ms first tick wins that race MOST of the time but not always: the
-- catch-all in rules.lua stretches a new window to the whole layout at map
-- time, and when that lands first the dialog comes up 1600x1000 -- which is
-- the exact "that dialog opened fullscreen" report this rule exists to
-- remove. So the outcome is made deterministic rather than left to the
-- scheduler: a window that came out the size of the entire layout is put
-- back to something dialog-shaped, and one that kept its own size is left
-- strictly alone.
--
-- Logical units throughout, so the monitor scale comes out first -- the same
-- correction the Explorer hook makes. resize/move act on the FOCUSED window,
-- which is the one setFloat just focused.
local function placeDialog(addr)
    -- Re-fetched by address, NOT taken from the window object the open event
    -- handed over: that one is a snapshot from map time, when the window was
    -- still small, so the "is this stretched to the whole layout?" test read
    -- stale and never fired.
    local live = findWindow(addr)
    if not live then return end
    local mon = live.monitor
    if not mon then return end
    local mscale = mon.scale or 1
    if mscale <= 0 then mscale = 1 end
    local mw = math.floor((mon.width or 1920) / mscale + 0.5)
    local mh = math.floor((mon.height or 1080) / mscale + 0.5)
    local size = live.size or {}
    local ww = size.x or mw
    local wh = size.y or mh

    -- resize/move act on the FOCUSED window, and by the time this runs the
    -- focus is not reliably still ours: the float above was three dispatches
    -- ago and anything on screen can have taken it. Measured -- without this
    -- the resize was dispatched and simply landed on another window, which is
    -- why a stretched dialog stayed 1600x1000 while the code claimed to have
    -- fixed it. Claim the window first, then place it.
    hl.dispatch(hl.dsp.focus({ window = live }))

    if ww >= mw * 0.95 and wh >= mh * 0.95 then
        ww = math.max(320, math.floor(mw * 0.55))
        wh = math.max(240, math.floor(mh * 0.55))
        hl.dispatch(hl.dsp.window.resize({ x = ww, y = wh }))
    end

    hl.dispatch(hl.dsp.window.move({
        x = (mon.x or 0) + math.floor((mw - ww) / 2),
        y = (mon.y or 0) + math.floor((mh - wh) / 2),
    }))
end

hl.on("window.open", function(w)
    local addr = w.address
    local cls = w.class or w.initialClass
    if addr == nil or popupExemptClass(cls) then return end
    -- The app has popup handling switched off in the shell's settings: do
    -- nothing at all for this window, rather than judging it and then
    -- ignoring the verdict. Cheapest place for the check and the only one
    -- that leaves the window entirely alone.
    if popupHandlingOff(cls) then return end

    -- Every exit re-arms the timer, because the window is NOT in
    -- hl.get_windows() when this event fires. Measured: at `window.open`
    -- findWindow() returns nil while siblingsOfClass() already sees the
    -- other two windows of the same app. Returning on a nil window is
    -- therefore not "nothing to do" -- it is the normal first tick, and it
    -- is what silently disabled this whole rule until it was logged.
    --
    -- The FIRST tick is 1ms, not the 40ms the Explorer hook above uses, and
    -- that difference is the whole point. The catch-all in rules.lua has
    -- already stretched the window to the full layout by the time a 40ms
    -- timer runs: measured on the same app, a 40ms first tick produced a
    -- 1600x1000 floating window (the app's own 805x505 lost), while 1ms
    -- produced 805x505 centred. A dialog that opens at screen size is the
    -- exact failure this rule exists to remove, so the window has to be
    -- pulled out of the tiler before the tiler has sized it. The later ticks
    -- stay at 60ms and are only there to fight the re-assert afterwards.
    -- `decided` is the whole shape of the fix. The verdict is taken ONCE,
    -- from the first tick where the window exists, and then held: a later
    -- tick would read the tiler's stretched geometry instead of the app's
    -- own, so re-deciding every 60ms would quietly turn "small popup" into
    -- "full-size window" and stop floating anything.
    local decided = nil
    local tries = 0
    local function judge(live, liveCls)
        if popupExemptClass(liveCls) then return false end
        -- Same switch, re-read on the judge path too: `window.open` is not
        -- the only way a window reaches here, and a class that turned the
        -- switch off between the event and the first tick must still be
        -- honoured.
        if popupHandlingOff(liveCls) then return false end
        -- "Not the first window of its app" stays the gate for EVERYTHING,
        -- including the title match: an app's own first window is an
        -- application window by definition, and a browser launched from the
        -- bar is as likely to come up small as it is to come up maximised.
        -- Only a window opened BY an already-running app is a popup
        -- candidate at all.
        if siblingsOfClass(liveCls, addr) < 1 then return false end
        -- A terminal's own popup still gets the title test (a terminal
        -- asking to open a file must float), but never the size test.
        if isPopupTitle(live.title) then return true end
        if TERMINAL_CLASSES[liveCls] then return false end
        -- BROWSERS: the title is the ONLY evidence, with no size net under
        -- it. This replaces a stricter size test (50% rather than 62%, i.e.
        -- under 800x500 on this 1600x1000 logical work area) whose stated
        -- reason was exactly this case -- and that reasoning was wrong.
        --
        -- A private/incognito window is by definition opened BY another
        -- window of the same app, so it always clears the siblings gate
        -- above and is always a popup candidate. Chromium does not give it a
        -- fresh default size either: it INHERITS the opening window's. So a
        -- private window's size tracks the size of the window that spawned
        -- it -- which is precisely the quantity the test was deciding on.
        -- Start Brave at half the screen and every private window arrives
        -- under the threshold and floats. Size cannot separate "private
        -- window that inherited a small size" from "real popup that is
        -- genuinely small", because they are literally the same size.
        --
        -- The title does separate them. Every genuine Chromium popup
        -- announces itself -- Print, Certificate Viewer, Site Information,
        -- Permission Request, "wants to open", "Verifying you are human",
        -- the screen-share prompts -- all in POPUP_TITLE_PATTERNS, and
        -- isPopupTitle() has already run by the time we get here. A private
        -- window carries the PAGE title, which matches none of them.
        --
        -- The trade is deliberate and its failure mode is the better one: a
        -- Chromium dialog whose title is missing from the list will now
        -- ATTACH instead of floating. That is a visible mistake with a
        -- one-word fix (add the pattern above), which beats silently
        -- mis-classifying every private window the user opens.
        if BROWSER_CLASSES[liveCls] then return false end
        local small = isPopupSized(live, 0.62)
        if small == nil then return nil end
        return small
    end
    local function floatIfPopup()
        if tries >= 12 then return end
        tries = tries + 1
        pcall(function()
            local live = findWindow(addr)
            if live then
                if decided == nil then
                    -- Re-read the class: some toolkits set a better one
                    -- after map.
                    local liveCls = live.class or live.initialClass or cls
                    -- ONLY a real verdict is stored. judge() returns nil to
                    -- mean "the geometry has not landed yet, ask again", and
                    -- `judge(...) or false` -- which is what this said --
                    -- turns that nil into a PERMANENT false on the very
                    -- first tick. A popup whose size was not readable yet
                    -- was then denied for the rest of the retry loop and
                    -- arrived tiled. Measured on this machine: a 520x380
                    -- second browser window came up as a 791x469 half-tile
                    -- instead of floating, which is the dialog behaviour
                    -- this hook exists to prevent.
                    local verdict = judge(live, liveCls)
                    if verdict ~= nil then decided = verdict end
                end
                if decided then
                    -- setFloat, not a bare dispatch: it VERIFIES w.floating
                    -- afterwards, so a lost race is retried, not believed.
                    if setFloat(addr, true) and isFloating(addr) then
                        placeDialog(addr)
                    end
                end
            end
            hl.timer(floatIfPopup, { timeout = 60, type = "oneshot" })
        end)
    end
    hl.timer(floatIfPopup, { timeout = 1, type = "oneshot" })
end)

-- ═══ Why there is no "re-anchor what is already open" sweep ══════════════
--
-- The request was to anchor the apps already on screen as well as the new
-- ones. Window rules apply when a window MAPS, so a reload cannot re-apply
-- them -- and on this build there is no runtime way to do it by hand either.
-- Measured, all four attempts against a live floating window, each one
-- checked through w.floating afterwards:
--
--     float({ action = "unset", address = addr })   floating stays true
--     focus(addr) + float({ action = "unset" })     floating stays true
--     float({ action = "toggle", address = addr })  floating stays true
--     focus(addr) + float({ action = "toggle" })    floating stays true
--
-- Floating ON works at runtime (`action = "set"` -- that is how the popup
-- rule above floats a dialog), but nothing puts a window BACK. There is no
-- hl.dsp.tiler.* and no window.settiled in this build's Lua API, and the
-- tiler only inserts a window at map time. So a sweep here would be dead
-- code that looks like it works: it would dispatch on every reload, change
-- nothing, and quietly cost a focus steal each time.
--
-- Nothing is lost in practice. The attaching half of the request was ALREADY
-- true and always was: rules.lua's catch-all (`class = ".*"` -> float = false)
-- attaches every application, settings, the task manager and the files app
-- included, and it is a login-time baseline rather than something that has to
-- be re-applied. The only genuinely new behaviour is the one above -- an app's
-- dialogs float -- and that is inherently a map-time event.
--
-- …except for the apps in SELF_FLOATING below, which is what the note above
-- gets wrong, and the correction is worth recording because it contradicts
-- a measurement taken here earlier in the session.

-- ═══ Apps that ask to float AFTER the rules have run ═══════════════════
--
-- A window rule is applied at MAP time. Discord does not map floating, so
-- the catch-all (`class = ".*"` -> float = false) attaches it correctly --
-- and then Electron asks for a floating window with its remembered
-- geometry a moment later, and that request is not a map, so no rule sees
-- it. Measured on this machine, a cold `discord` start:
--
--     flt True   at [159, -214]   size [1282, 1427]
--
-- A 1282x1427 window at a NEGATIVE y on a 943px-tall work area: it is
-- bigger than the screen, hanging off the top, loose on top of the layout.
-- That is the "discord opens as a popup, not attached" report, and the
-- catch-all is powerless against it by construction.
--
-- The fix is the one the tray's restore already uses: focus the window,
-- then `float unset`, then READ IT BACK. The note above claims that
-- nothing puts a window back into the tiler at runtime, and that was true
-- of the four forms it tried -- all of which either passed an address the
-- dispatcher ignores or toggled instead of setting. Focus-then-set with
-- verification is a different thing, and it is verified working: the
-- Thunderbird park/restore round trip goes `floating: true` ->
-- `floating: false` through exactly that sequence (see `show()` in
-- services/TrayApps.qml).
--
-- An explicit list, not a general "un-float everything that floats": the
-- dialogs that are MEANT to float (the popup rule above, the file chooser,
-- the polkit agents, a screen recorder's preview) are all floating for a
-- reason, and a general sweep would take them all down with it. Each entry
-- here is an app measured to arrive floating with a broken geometry.
local SELF_FLOATING = {
    ["discord"] = true,
    -- Claude Desktop, for the same reason and by the same measurement.
    --
    -- Reported 2026-11-25: "claude doesn't open attached but cut off" --
    -- opening it from the SUPER launcher left part of the window outside the
    -- screen. Electron restores its OWN window geometry after the map, in
    -- device-independent pixels, and XWayland on this desk runs at the panel's
    -- native pixels (xwayland:force_zero_scaling = true), so a remembered
    -- 1696x1011 DIP window comes back as ~2544x1516 device pixels -- bigger
    -- than the whole 1706x1066 work area, and a floating window is not shrunk
    -- to a tile. That is the same shape as Discord's report above, so it gets
    -- the same answer.
    --
    -- MEASURED on this machine before adding it: a Claude window put into
    -- exactly that state (float at [159,-214] 1282x1427) stayed there through
    -- pass after pass of this sweep, and only a four-finger-up gesture ever
    -- attached it -- "10:35:00 attach-gesture: attaching com.anthropic.Claude"
    -- in the trace, twice, with no sweep line in between. The launcher-pid
    -- path does not cover it: that memory is 45 seconds long, which is right
    -- for a cold start but says nothing about a window the app raises later
    -- (a restored session, a "New window"). A class entry does not expire.
    ["com.anthropic.Claude"] = true,
}

-- ═══ Launched from the shell's launcher? Then it ATTACHES. ═════════════
--
-- The rule this implements, in one line: an application you start from the
-- SUPER menu is an application you are going to WORK IN, so it goes into
-- the layout. A popup is a thing that arrives on its own and leaves again.
-- The user's words for it: apps they actively work on attach, temporary
-- popups fired by a browser or something else do not.
--
-- WHY THIS IS NOT A WINDOW RULE
-- ------------------------------
-- Because a window rule can only see class, title and geometry, and none of
-- those carry launch origin. The same app launched two ways is the same
-- window: Bitwarden from the Brave extension (a small utility panel, wants
-- to float) and Bitwarden from SUPER (an app you will use for a while,
-- wants to attach) are byte-identical from the compositor's point of view.
-- No static rule can separate them.
--
-- The compositor CAN see it, though, because the launcher stamps it. Every
-- app the shell starts goes through scripts/launch/open.sh, which runs it as
--
--     env II_OPENED_BY_II=1 bash -c "<command>"
--
-- and that variable is inherited by the app and by everything it spawns --
-- which is the part that makes this work for Chromium and Electron apps,
-- since they all re-exec themselves and the WINDOW belongs to a grandchild.
-- open.sh documents that inheritance as the reason its own error reporting
-- is reliable; here it is read from the other end.
--
-- So the launch origin is recovered from the window's own process:
--
--     HL.Window.pid  ->  /proc/<pid>/environ  ->  II_OPENED_BY_II=1
--
-- `pid` is a field on HL.Window on this build (checked against
-- /usr/share/hypr/stubs/hl.meta.lua), and /proc/<pid>/environ is readable
-- for a process the compositor is already managing as this user.
--
-- WHY A PID REGISTRY, NOT THE ENVIRONMENT STAMP
-- ----------------------------------------------
-- The obvious way to tell "launched by SUPER" from "launched by something
-- else" is the variable open.sh already sets: every app the shell starts
-- runs as `env II_OPENED_BY_II=1 ...`, and that is inherited all the way
-- down. So the compositor could read the window's own process environment.
--
-- MEASURED, AND IT DOES NOT WORK for exactly the apps that matter:
--
--     window pid : 1375421  comm=electron
--     /proc/1375421/environ -> Permission denied
--
-- Chromium and Electron deliberately clear their own dumpable flag at
-- startup, which is what makes /proc/<pid>/environ root-owned and
-- unreadable. The window belongs to the renderer, not to the shell that
-- started it. Walking UP the process tree does not rescue it either: the
-- intermediate processes were exec'd away, so the pid that carried the
-- variable IS the electron process, and it is the one process that cannot be
-- read. Every Chromium-family app -- Bitwarden, Brave, Discord, VS Code,
-- Freebuff -- hits this, so the stamp is useless precisely where the rule
-- is needed.
--
-- A PID REGISTRY has none of that problem. ppid comes from /proc/<pid>/stat
-- and is readable whatever the dumpable flag says, and open.sh knows the
-- pid of the process it started. So the launcher writes that pid down, and
-- the sweep walks up from the window's pid until it hits a recorded one.
--
-- open.sh appends "<pid> <unix-seconds>" and prunes anything older than
-- LAUNCH_WINDOW seconds on every launch, so the file stays a few lines long
-- and a stale entry cannot attach something the user opened by hand much
-- later.
--
-- WHY IT OVERRIDES THE FLOAT RULES
-- --------------------------------
-- This runs in the sweep, AFTER the window rules, and it uses the same
-- focus-then-`float unset`-and-read-back that SELF_FLOATING above already
-- uses and that is verified working. That ordering is the whole point: the
-- Bitwarden rule in rules.lua floats Bitwarden so the extension's copy stops
-- grabbing the whole workspace, and this pass puts the SUPER-launched copy
-- back into the layout one second later. Both halves of "Bitwarden floats
-- from the extension, attaches from SUPER" therefore hold at the same time,
-- which no single rule can express.
--
-- Dialogs are still exempt. `isDialogClass` is checked first on purpose: an
-- app opened from SUPER can still open a genuine dialog afterwards, and a
-- dialog that snapped into the layout would be the same class of wrong the
-- popup engine above exists to prevent.
local LAUNCH_REGISTRY = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/ii-super-launched"
-- Long enough for a slow app (an AppImage unpacking itself, an Electron
-- cold start on a spinning disk -- Bitwarden took over 4s to map), short
-- enough that it cannot claim a window the user opened by hand much later.
local LAUNCH_WINDOW = 45

-- A line is "<pid> <unix-seconds> [<workspace-id>]". The third column was
-- added 2026-11-21 and is OPTIONAL on purpose: an older line has to keep
-- reading as "started from the launcher, desktop unknown" instead of being
-- dropped, and a line with no desktop is still the answer to "was this window
-- launched from the launcher" for the attach half of this sweep.
local function recentLauncherPids()
    local now = os.time()
    local set = {}
    local fh = io.open(LAUNCH_REGISTRY, "r")
    if not fh then return set end
    for line in fh:lines() do
        -- Four columns on a click's line: "<pid> <ts> <ws> asked". The old
        -- pattern anchored at $ after the third column, so every line open.sh
        -- writes for a click failed to match and the whole launcher registry
        -- read as empty. Take the first three tokens and ignore any mark.
        local pid, ts, rest = string.match(line, "^(%d+)%s+(%d+)%s*(.-)%s*$")
        if pid and ts and (now - tonumber(ts)) <= LAUNCH_WINDOW then
            local ws = rest and rest:match("^(%-?%d+)")
            local id = tonumber(ws or "")
            set[tonumber(pid)] = (id and id > 0) and id or true
        end
    end
    fh:close()
    return set
end

-- The registry VALUE for the window's process tree: the desktop it was
-- launched from (a positive id), or `true` when the line predates the column.
-- nil means the launcher did not start it.
local function launcherPidFor(win, pids)
    if not pids or next(pids) == nil then return nil end
    local pid = win and win.pid
    if not pid or pid <= 0 then return nil end
    -- Up the tree, not just the window's own pid: the launcher starts a
    -- wrapper which may fork the real binary, and it is the WRAPPER's pid
    -- that got recorded. Bounded, because ppid is not guaranteed to
    -- terminate and a cycle must not hang the sweep.
    local seen = {}
    for _ = 1, 12 do
        if not pid or pid <= 1 or seen[pid] then return nil end
        seen[pid] = true
        if pids[pid] then return pids[pid] end
        local fh = io.open("/proc/" .. tostring(pid) .. "/stat", "r")
        if not fh then return nil end
        local stat = fh:read("*a")
        fh:close()
        -- The ppid is field 4, and the comm field (2) is parenthesised and
        -- may itself contain spaces or parentheses, so the scan starts after
        -- the LAST ')' rather than splitting on whitespace.
        local close = stat and stat:find("%)[^%)]*$")
        if not close then return nil end
        local rest = stat:match("^.*%)%s+(%d+)")
        pid = rest and tonumber(rest) or nil
    end
    return nil
end

local function launchedByLauncher(win, pids)
    return launcherPidFor(win, pids) ~= nil
end

-- ── Who opened this window? (the shell's arrival rule, 2026-12-14) ───────
-- A different app that turns up over a fullscreen app TAKES THE SCREEN -- the
-- fullscreen app steps down -- unless a SCRIPT launched the newcomer. The
-- shell takes that decision (BackgroundArrival.qml, launch-source.sh) and
-- hands the screen over for "asked" (a click) and "none" (the app's own
-- spawn); only "script" keeps the fullscreen app alone. The repair hooks in
-- this file must apply the SAME rule: restoring a cover over an "asked" or
-- "none" arrival puts it straight back on top of the app the user just
-- opened, which is the "discord opening forces my screen to stay" report
-- (2026-12-28, 19:44:33: [arrival] discord came from "none" and in the same
-- second this file logged "fullscreen: restored kitty after ... arrived").
--
-- launch-source.sh reads the fourth column of the SAME registry: "asked" is a
-- click in the shell, an unmarked line is a script's launch, and a process
-- tree the registry never saw ("none") is the app's own spawn.
local function recentLaunchSources()
    local now = os.time()
    local set = {}
    local fh = io.open(LAUNCH_REGISTRY, "r")
    if not fh then return set end
    for line in fh:lines() do
        local pid, ts, rest = string.match(line, "^(%d+)%s+(%d+)%s*(.-)%s*$")
        if pid and ts and (now - tonumber(ts)) <= LAUNCH_WINDOW then
            local mark = rest and rest:match("^%-?%d*%s*(%S*)")
            set[tonumber(pid)] = (mark == "asked") and "asked" or "script"
        end
    end
    fh:close()
    return set
end

-- The source of the launch that produced this window, up the process tree the
-- same way launch-source.sh walks it. "none" means the registry never saw it.
local function launchSourceOf(win, sources)
    if not win or not sources or next(sources) == nil then return "none" end
    local pid = win.pid
    if not pid or pid <= 0 then return "none" end
    local seen = {}
    for _ = 1, 12 do
        if not pid or pid <= 1 or seen[pid] then return "none" end
        seen[pid] = true
        if sources[pid] then return sources[pid] end
        local fh = io.open("/proc/" .. tostring(pid) .. "/stat", "r")
        if not fh then return "none" end
        local stat = fh:read("*a")
        fh:close()
        local rest = stat and stat:match("^.*%)%s+(%d+)")
        pid = rest and tonumber(rest) or nil
    end
    return "none"
end

-- Only a script's launch may be answered by keeping/restoring the cover.
-- `eventWin` is the window.open argument: at that moment the newcomer is
-- often not in hl.get_windows() yet, so the live list or the event object is
-- used, whichever has the pid.
local function isScriptArrival(addr, eventWin)
    local win = findWindow(addr) or eventWin
    if not win then return false end
    local ok, sources = pcall(recentLaunchSources)
    if not ok then return false end
    return launchSourceOf(win, sources) == "script"
end

-- THE TRIGGER IS A SWEEP, NOT THE EVENT, and that is measured rather than
-- preferred. `hl.on("window.open", ...)` never fires for this window: a
-- zenity window logs the hook immediately, and a cold `discord` start logs
-- NOTHING at all -- not the hook, not the fullscreen-demote hook above,
-- nothing. So an event-driven rule is not "late" here, it is blind, and
-- any amount of retrying inside the callback would have been retrying in a
-- function that is never called.
--
-- The sweep is one pass over the window list per second, and it only does
-- anything when an app on the list is actually floating. The cost of the
-- idle case is reading a list of a dozen objects once a second; the cost
-- of the busy case is one focus and one float dispatch, which is what
-- attaching a window costs anyway.
local clientFullscreen = {}

-- Windows the launcher has already been given their desktop. One attempt per
-- window, marked BEFORE the dispatch: a window the user then moves by hand
-- must stay where they put it, and the registry's 45-second memory outlives
-- the placement.
local launchPlaced = {}

-- Undo a COMPOSITOR fullscreen whose client has already withdrawn its own
-- request: the window goes back into the layout as a tile, which is the
-- "attached" half of the report. Takes an ADDRESS (the event hands over a
-- window object that is not safe to hold across a timer).
local function settleStaleFullscreen(addr)
    if not addr then return end
    local w = findWindow(addr)
    if not w then
        clientFullscreen[addr] = nil
        return
    end
    if (w.fullscreenClient or 0) ~= 0 then return end
    if (w.fullscreen or 0) == 0 then
        -- Already back in the layout (a clean exit, or this repair): the
        -- memory has done its job.
        clientFullscreen[addr] = nil
        return
    end
    if not clientFullscreen[addr] then return end
    -- The guard is the cover module's MEMORY, not its owns() predicate.
    --
    -- measured, and it is the reason the first version of this repair never
    -- fired: owns() falls back to isCoverState(), and isCoverState() answers
    -- true for ANY window with fs ~= 0 -- so every genuine client fullscreen
    -- (a YouTube video, F11) came back "the cover module owns this" and was
    -- skipped. The trace said so plainly, for a browser deliberately put into
    -- exactly the broken state (compositor half on, client half off):
    --
    --     sweep halves: brave-browser fs=2 client=0 owns=true
    --
    -- owns() has to stay that broad for the TOGGLE path (a cover that has
    -- been dragged out of the monitor rect is still ours to put back), so the
    -- repair asks the narrower question instead: did this module actually
    -- make a cover here? That is the memory it sets on the way in, and it is
    -- only ever set by this desktop's own cover, never by an app's request.
    if cover and cover.remember and cover.remember[w.address] then return end
    -- Focus first: window dispatchers on this build act on the FOCUSED window
    -- and ignore an address (the note at the top of this file).
    hl.dispatch(hl.dsp.focus({ window = w }))
    hl.dispatch(hl.dsp.window.fullscreen_state({
        internal = 0, client = 0, action = "set" }))
    clientFullscreen[addr] = nil
    tracef("fullscreen: client left, cleared the stale compositor half on %s \"%s\"",
        tostring(w.class), tostring(w.title))
end

-- ── A MOVE-IN beside a fullscreen app is the one thing that attaches it ──
--
-- REQUESTED: "when swiping desktops the fullscreen goes attached, i want it to
-- stay fullscreen and only attach if i moved another app into that desktop."
--
-- So the trigger is neither ARRIVAL at a desktop (the earlier hook that did
-- this was wrong and is gone -- see the section further down) nor a window
-- OPENING on it: the newcomer-card rule above already covers the second case,
-- deliberately leaving the incumbent fullscreen and just naming the arrival on
-- screen. Moving a window IN is a different act -- it is the user saying "this
-- belongs here too" -- and that is when the layout has to become visible.
--
-- Telling the two apart needs no event taxonomy: a window that was on ANOTHER
-- desktop in the previous pass has been moved here; a window that was nowhere
-- has just opened. One address->desktop map per pass answers it, and it does
-- so for every route that can move a window: a field-swipe swap, a drag to the
-- desktop indicator, SUPER+SHIFT+<number>, a script.
--
-- Dialogs are not "another app" (isDialogClass, the same list the layout
-- uses): a save prompt or a portal chooser lands on top of a fullscreen window
-- all the time and must not collapse it. Special workspaces are excluded on
-- the way in AND out, so restoring a parked window from the tray vault is not
-- read as a move-in.
--
-- The first pass is adopted without a verdict: at login every window is new to
-- this map, and a restored fullscreen app beside two restored windows must not
-- be demoted during startup.
local placeSeen = nil

local function demoteFullscreenForMovedIn(allWins)
    local place, fullscreenOn = {}, {}
    for _, w in ipairs(allWins) do
        local id = w.workspace and w.workspace.id
        local addr = w.address
        if id and id > 0 and addr and w.mapped ~= false
            and not isDialogClass(w.class or w.initialClass) then
            place[addr] = id
            local fs = tonumber(w.fullscreen) or 0
            local fsClient = tonumber(w.fullscreenClient) or 0
            if fs == 2 or fsClient ~= 0 then
                fullscreenOn[id] = fullscreenOn[id] or w
            end
        end
    end
    if placeSeen then
        -- One desktop per pass is enough: the map is about to be replaced, so
        -- a second hit would be detected again on the next pass anyway. The
        -- flag replaces a `return`, which would skip the assignment below and
        -- leave a STALE map that keeps reporting the same move forever.
        local acted = false
        for id, win in pairs(fullscreenOn) do
            for addr, here in pairs(place) do
                local was = placeSeen[addr]
                if not acted and here == id and addr ~= win.address
                    and was and was ~= id then
                    -- TWO shapes of fullscreen, and each goes back its own way.
                    -- A SUPER+F / swipe-up COVER is this desktop's own state
                    -- -- it is what most of this desk's fullscreen actually
                    -- is -- and cover.exit() is the door the module owns:
                    -- one dispatch, landing the window in the tile it left.
                    -- Anything else (an app's own F11/fullscreen) is the
                    -- compositor + client pair, which demoteFullscreen clears.
                    -- Skipping covers here would have been the easy mistake:
                    -- the windows this rule exists FOR are almost all covers.
                    if cover and cover.owns and cover.owns(win) then
                        cover.exit(win)
                        tracef("desktop %s: a window was moved in beside the covered app "
                            .. "-> attached %s", tostring(id), tostring(win.address))
                    else
                        demoteFullscreen(win.address)
                        tracef("desktop %s: a window was moved in beside the fullscreen app "
                            .. "-> attached %s", tostring(id), tostring(win.address))
                    end
                    acted = true
                    break
                end
            end
        end
    end
    placeSeen = place
end

-- ═══ A covering window keeps its screen while an app opens behind it ════
-- REQUESTED (2026-12-07): "make sure that opening apps from commands doesnt
-- minimize the fullscreen".
--
-- The rule above (the window.open hook, "And a restore") is the right rule on
-- the wrong trigger. It puts the incumbent back 380ms and ~1s after an
-- arrival, which is enough for a fast app -- but it only ever runs if this
-- build FIRES window.open for the arriving window, and it is measured blind
-- for some of them (the launcher sweep's own note says exactly that about a
-- cold `discord`: "not the hook, not the fullscreen-demote hook above,
-- nothing"). Reproduced 2026-12-07 with `code`: a fullscreen kitty held its
-- screen for eight seconds while VSCode started, then went fs=2 -> fs=0 on the
-- frame VSCode's window mapped, and STAYED out -- the hook never ran, so
-- nothing put it back. That is the report: an app opened from a COMMAND
-- (a terminal line, `exec`, an app's own spawn) leaves the fullscreen app
-- attached instead of leaving it alone.
--
-- So the same contract moves onto the sweep, which is the trigger this file
-- already trusts for arrivals ("THE TRIGGER IS A SWEEP, NOT THE EVENT"). One
-- pass a second, and the memory it needs is tiny: what each window's
-- fullscreen looked like last pass, and when a window last ARRIVED on each
-- desktop.
--
-- A demote is only repaired when an arrival EXPLAINS it -- a window mapped on
-- that desktop within the last couple of seconds -- so nothing here fights a
-- deliberate exit. SUPER+F, an app's own F11, the swipe, the tray park and the
-- notification reveal all happen with no arrival behind them and are left
-- exactly as they are.
--
-- Two arrivals are excluded on purpose, because the user asked for those and
-- machinery above already stepped the cover aside for them:
--   * a launcher launch (open.sh's registry) -- that is the SUPER menu, whose
--     stepAsideFullscreen is the behaviour it is supposed to have;
--   * a launch from a SUPER app chord, which marks the window it demoted in
--     `deliberateDemote` below (custom/keybinds.lua, stepAsideFullscreen).
-- A window MOVED onto the desktop (demoteFullscreenForMovedIn, above) is not
-- an arrival either -- it was already mapped -- so that rule is untouched.
--
-- The restore uses the shape the window HAD, not "fullscreen": unsetting the
-- wrong mode stacks the two states (see demoteFullscreen), and a cover that
-- came back as an app fullscreen would tell the app it is fullscreen when it
-- never asked to be.

-- Global on purpose: custom/keybinds.lua loads AFTER this file and marks the
-- covering window its SUPER app chords demote, so the sweep can tell "the
-- user asked for this one" from "a window arrived and took the screen".
deliberateDemote = deliberateDemote or {}

-- One marker for every explicit close/exit path. The repair hooks skip a
-- window while this mark is fresh, so a fullscreen window that is being
-- closed or exited stays out instead of being re-fullscreened on the way out.
function markDeliberateDemote(addr)
    if type(deliberateDemote) ~= "table" then deliberateDemote = {} end
    if type(addr) == "string" and addr ~= "" then
        deliberateDemote[addr] = os.time()
    end
end

-- Close/kill through Hyprland so the exact window can be marked first. The
-- shell's close buttons and window-controls.sh call these by name via
-- `hyprctl dispatch`, since the compositor runs Lua in this same state.
function closeFocusedWindowDeliberately()
    local w = hl.get_active_window()
    if w and w.address then markDeliberateDemote(w.address) end
    return hl.dsp.window.close()
end

function killFocusedWindowDeliberately()
    local w = hl.get_active_window()
    if w and w.address then markDeliberateDemote(w.address) end
    return hl.dsp.window.kill()
end

function closeWindowDeliberately(addr)
    if not addr or addr == "" then return closeFocusedWindowDeliberately() end
    markDeliberateDemote(addr)
    return hl.dsp.window.close({ window = "address:" .. addr })
end

local coverMemory = {}   -- addr -> { mode, client, ws, at } while it covers
local lastArrival = {}   -- ws id -> unix time of the last uninvited arrival
local knownAddrs = {}    -- the previous pass's address set

local function restoreCover(w, was)
    if not w or not w.address then return end
    if not focusAddr(w.address) then return end
    if was.mode == 1 then
        hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "set" }))
    elseif (was.client or 0) ~= 0 then
        hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "set" }))
    else
        -- This desktop's cover: the compositor's own expanded state with the
        -- client never told, which is exactly the door cover.enter goes in by.
        hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 2, client = 0, action = "set" }))
    end
end

-- ── The same repair, on the event that actually exists ─────────────────
-- The sweep above is the safety net (it also covers the case where a demote
-- lands with no event at all), but it costs up to a second -- and a second of
-- desktop showing through a fullscreen app IS the report. This build does have
-- `window.fullscreen` (listed by hl.on), so the demote itself is the trigger
-- and the repair can land one frame later.
--
-- "Explained" is decided here rather than read from the sweep, because the
-- sweep has not run yet: a window on this desktop that the last pass had not
-- seen is an arrival in progress, and the launcher registry still answers
-- whether it was the SUPER menu's own (which must NOT be repaired -- that
-- demote is the point of the press). The window being repaired is excluded
-- from that scan: an app that ARRIVES fullscreen is demoted on purpose by the
-- rule above, and that demote is not an arrival pushing a cover off the
-- screen.
local function arrivalOnDesktop(wsId, ignoreAddr)
    local ok, sources = pcall(recentLaunchSources)
    if not ok then sources = nil end
    for _, x in ipairs(hl.get_windows() or {}) do
        local addr = x.address
        local ws = x.workspace
        if addr and ws and ws.id == wsId and addr ~= ignoreAddr
            and not knownAddrs[addr] and x.mapped ~= false
            and not isDialogClass(x.class or x.initialClass)
            and launchSourceOf(x, sources) == "script" then
            return x
        end
    end
    return nil
end

local function repairCover(addr, was)
    if not was then return end
    -- Not the user's decision, and not this config's own launch demotes.
    if deliberateDemote[addr] and (os.time() - deliberateDemote[addr]) <= 5 then return end
    if notificationRevealFresh() then return end
    -- Only on the desktop the window is on, and only while it IS the focused
    -- one: the restore focuses the window first, and focusing a window on
    -- another desktop would yank the view there.
    local act = hl.get_active_workspace()
    if not act or act.id ~= was.ws then return end
    local live = findWindow(addr)
    if not live or not live.workspace or live.workspace.id ~= was.ws then return end
    if (tonumber(live.fullscreen) or 0) ~= 0 or (tonumber(live.fullscreenClient) or 0) ~= 0 then return end
    restoreCover(live, was)
    tracef("cover: repaired %s (%s) one frame after it lost the screen",
        tostring(live.class), tostring(addr))
end

-- ── The same repair, triggered by the demote itself ────────────────────
-- The sweep is the safety net (it also catches a demote that fires no event
-- at all), but it costs up to a second, and a second of desktop showing
-- through a fullscreen app IS the report. `window.fullscreen` fires on the
-- demote, so the cover comes back on the next frame instead.
--
-- Strict on purpose. Only a cover this file REMEMBERED, only on the desktop
-- that cover is on, and only when a window the last sweep had not seen is on
-- that desktop RIGHT NOW -- i.e. an arrival whose demote is happening under
-- our feet. If the sweep already adopted the arrival, nothing here matches and
-- the sweep's own rule (lastArrival) decides; that is the net, not this.
-- SUPER+F, an app's own F11, the tray park and the notification reveal are all
-- exits with no arrival behind them, so they are never undone here.
local repairAt = { 40, 160, 420 }

local function repairEventDemote(addr)
    if not addr then return end
    local was = coverMemory[addr]
    if not was then return end
    if deliberateDemote[addr] and (os.time() - deliberateDemote[addr]) <= 5 then return end
    if notificationRevealFresh() then return end
    local act = hl.get_active_workspace()
    if not act or act.id ~= was.ws then return end
    if not arrivalOnDesktop(was.ws, addr) then return end
    -- Forgotten before the timers run: this is a repair, not a lock. A second
    -- demote needs a second arrival to explain it, so the user's SUPER+F wins.
    coverMemory[addr] = nil
    -- Dispatchers are queued, so a read in the same tick still shows the old
    -- state. Three goes: the first that lands after the demote sticks, the
    -- later ones find the window fullscreen again and do nothing.
    for _, ms in ipairs(repairAt) do
        hl.timer(function() repairCover(addr, was) end, { timeout = ms, type = "oneshot" })
    end
end

local function keepCovers(allWins, pids, sources)
    local now = os.time()
    local act = hl.get_active_workspace()
    local activeId = act and act.id or -1
    local current = {}

    -- 1. Arrivals first. Only a SCRIPT launch may have the cover put back
    --    (the arrival rule, 2026-12-14): a click ("asked") and an app's own
    --    spawn ("none") take the screen, and the shell's BackgroundArrival
    --    steps the cover down for them -- restoring it here was the fight.
    --    Dialogs are skipped: a portal chooser landing on a fullscreen app
    --    must not count as "something opened here".
    for _, w in ipairs(allWins or {}) do
        local addr = w.address
        local ws = w.workspace
        if addr and ws and (ws.id or 0) > 0 then
            current[addr] = true
            if not knownAddrs[addr] and w.mapped ~= false
                and not isDialogClass(w.class or w.initialClass)
                and launchSourceOf(w, sources) == "script" then
                lastArrival[ws.id] = now
            end
        end
    end

    -- 2. Repair a cover an arrival pushed off the screen. Only on the ACTIVE
    --    desktop: restoring means focusing the window, and focusing a window
    --    on another desktop would yank the view there.
    for _, w in ipairs(allWins or {}) do
        local addr = w.address
        local ws = w.workspace
        if addr and ws and (ws.id or 0) > 0 and ws.id == activeId then
            local fs = tonumber(w.fullscreen) or 0
            local fc = tonumber(w.fullscreenClient) or 0
            if fs ~= 0 or fc ~= 0 then
                coverMemory[addr] = { mode = fs, client = fc, ws = ws.id, at = now }
            else
                local was = coverMemory[addr]
                if was then
                    local arrival = lastArrival[was.ws]
                    local fresh = (now - (was.at or 0)) <= 3
                    local explained = arrival ~= nil
                        and (now - arrival) <= 2
                        and arrival >= (was.at or 0) - 1
                    local deliberate = deliberateDemote[addr] ~= nil
                        and (now - deliberateDemote[addr]) <= 5
                    if fresh and explained and not deliberate
                        and not notificationRevealFresh() then
                        restoreCover(w, was)
                        tracef("cover: an arrival pushed %s (%s) off the screen -> restored",
                            tostring(w.class), tostring(addr))
                    end
                    -- Forgotten either way: this is a repair, not a lock. A
                    -- second demote needs a second arrival to explain it, so
                    -- the user's next SUPER+F always wins.
                    coverMemory[addr] = nil
                end
            end
        end
    end

    -- 3. Prune, so nothing grows across a long session.
    for addr in pairs(coverMemory) do
        if not current[addr] then coverMemory[addr] = nil end
    end
    for addr, ts in pairs(deliberateDemote) do
        if not current[addr] or (now - ts) > 60 then deliberateDemote[addr] = nil end
    end
    for id, ts in pairs(lastArrival) do
        if (now - ts) > 60 then lastArrival[id] = nil end
    end
    knownAddrs = current
end

local function attachSweep()
    -- Read the registry ONCE per pass, not once per window: it is a file
    -- read, and doing it per window would be the only I/O in the sweep.
    local pids, sources = nil, nil
    pcall(function()
        pids = recentLauncherPids()
        sources = recentLaunchSources()
        -- Reconcile the user-fullscreen marks against the live client list
        -- FIRST, before any demote decision: a fullscreen the APP closed
        -- itself stops being protected here, on every pass.
        local allWins = hl.get_windows() or {}
        sweepFullscreenMarks(allWins)
        -- A window MOVED onto a desktop that is holding a fullscreen app: the
        -- fullscreen is hiding what the user brought in, so hand the layout
        -- back. See the section above this function.
        demoteFullscreenForMovedIn(allWins)
        -- A window that opens behind a covering window must not take its
        -- screen away. Runs after the move-in rule, which is a different
        -- gesture and must never be undone by this repair.
        keepCovers(allWins, pids, sources)
        local seen = {}
        for _, win in ipairs(allWins) do
            local cls = win.class or win.initialClass
            seen[win.address or ""] = true
            if cls and not isDialogClass(cls) then
                -- ── The two halves of a fullscreen, reconciled ──────────────
                -- See the section above settleStaleFullscreen for the
                -- measurements. The CLIENT's half is remembered here (this is
                -- the only place that sees every window every second, so it is
                -- what makes the repair happen even when the event is missed),
                -- and a compositor half the client has abandoned is cleared --
                -- which puts the window back in the layout as an attached
                -- window instead of leaving it covering the screen.
                local addr = win.address or ""
                if addr ~= "" then
                    if (win.fullscreenClient or 0) ~= 0 then
                        clientFullscreen[addr] = true
                    elseif (win.fullscreen or 0) ~= 0 then
                        settleStaleFullscreen(addr)
                    else
                        clientFullscreen[addr] = nil
                    end
                end
                -- ── The desktop it was started FROM ─────────────────────
                -- A window started from the launcher carries no
                -- HL_INITIAL_WORKSPACE_TOKEN -- that token is only planted on
                -- processes the COMPOSITOR spawns, and the launcher starts
                -- apps itself so it can watch them -- so the window lands on
                -- whatever desktop is focused when it finally maps. Launch on
                -- desktop 1, flip to 2 while it starts, and it appeared on 2:
                -- the report this answers.
                --
                -- open.sh records the desktop it was asked from in the same
                -- registry this sweep already reads, and the window is put
                -- there the first time the sweep sees it. `follow = false`,
                -- so the desktop the user is actually on does not move; only
                -- the new window does, and only if it landed somewhere else.
                --
                -- Special workspaces are excluded on both ends: open.sh
                -- records "-" for a launch from one, and a window that landed
                -- in one is left alone rather than dragged out.
                local launchWs = launcherPidFor(win, pids)
                if type(launchWs) == "number" and win.address
                    and not launchPlaced[win.address] then
                    launchPlaced[win.address] = true
                    local ws = win.workspace
                    if ws and (ws.id or 0) > 0 and ws.id ~= launchWs then
                        hl.dispatch(hl.dsp.window.move({
                            workspace = launchWs,
                            follow = false,
                            address = win.address,
                        }))
                        tracef("launch: %s started on desktop %s, landed on %s -> moved back",
                            tostring(cls), tostring(launchWs), tostring(ws.id))
                    end
                end

                -- Two states a window of ours must not arrive in: floating
                -- with broken geometry (un-float it) or fullscreen (demote
                -- it, ONCE). Everything else is left as it arrived -- a
                -- popup, a file chooser, a polkit agent, a recorder's
                -- preview all float or fullscreen on purpose.
                --
                -- ONE float is deliberately NOT "broken geometry": the one
                -- SUPER+F (cover.enter) makes on purpose. That float IS the
                -- "fills the screen" state -- the window is floated so the
                -- compositor honours its exact pixel geometry -- and this
                -- sweep un-floating it is what made fullscreen do nothing on
                -- the apps it was most wanted on. MEASURED, on Discord:
                --
                --   09:33:21 float=1 at=[-425,-23] 1708x1068   <- cover's float
                --   09:33:21 float=0 at=[1620,6]     81x1055    <- this sweep
                --   09:33:25 float=0 at=[857,51]     844x1010   <- a half tile
                --
                -- Discord is in SELF_FLOATING and is launched through
                -- open.sh, so `wants` is true for it on every pass and its
                -- cover was undone within a second of being made -- the
                -- window flashed and came back a tile, which is the report
                -- "discord can't be put in fullscreen". The same held for
                -- every launcher app (Thunderbird included), which is the
                -- larger half of that report.
                --
                -- cover.owns() is the right test, not a geometry check:
                -- the module REMEMBERS the window it covered, and that
                -- memory is set before the float is dispatched, so the
                -- window is protected even in the frames where its geometry
                -- is still mid-flight (the [-425,-23] read above is exactly
                -- such a frame -- geometry alone would have called it not a
                -- cover and the bug would have survived the fix).
                -- A window that merely ARRIVS floating with broken geometry
                -- is not owned by the module, so the original job of this
                -- sweep is unchanged.
                local wants = SELF_FLOATING[cls] or launchedByLauncher(win, pids)
                if wants and win.address then
                    -- The function guards are not decoration: this sweep is
                    -- wrapped in a pcall, so a call to a field the module does
                    -- not have (an older table held by a timer that outlived a
                    -- config reload) would abort the WHOLE pass silently --
                    -- floats fixed, demotes, prunes, all of it -- forever.
                    --
                    -- (Verified from the outside, on the live config: with a
                    -- live cover held by the sweep's own module, the guard's
                    -- owns() answers true and the float survives sweep after
                    -- sweep -- measured over four consecutive passes.)
                    -- A window the four-finger-down close has floated to
                    -- follow the fingers is NOT a stray float: re-attaching
                    -- it here mid-gesture froze the drag (Discord's moved=0
                    -- at 19:45:29, three swipes in a row). The spring-back in
                    -- finish() re-tiles it if the drag does not commit.
                    local dragging = closeDrag ~= nil and closeDrag.addr == win.address
                    if not dragging and win.floating and not (cover and cover.owns and cover.owns(win)) then
                        -- Not a live cover -- see the guard above.
                        -- setFloat focuses the window FIRST (the float
                        -- dispatcher is focus-scoped on this build) and only
                        -- reports success once it has read the window back,
                        -- so a lost dispatch is retried on the next pass
                        -- rather than believed.
                        setFloat(win.address, false)
                    elseif isFullscreened(win) and not demotedFullscreen[win.address]
                        and not userFullscreen[win.address] then
                        demoteFullscreen(win.address)
                    end
                end
            end
        end
        -- Prune the demote markers of windows that are gone, so the table
        -- cannot grow across a long session (a relaunched app must be
        -- demotable again, too). The user-fullscreen markers ride the same
        -- prune: a closed window's mark is meaningless.
        for addr in pairs(demotedFullscreen) do
            if not seen[addr] then demotedFullscreen[addr] = nil end
        end
        for addr in pairs(userFullscreen) do
            if not seen[addr] then userFullscreen[addr] = nil end
        end
        -- Placement markers ride the same prune: a closed window's address
        -- must not stop a relaunched app from getting its desktop.
        for addr in pairs(launchPlaced) do
            if not seen[addr] then launchPlaced[addr] = nil end
        end
        -- Drop a cover memory that has stopped being true: a window PARKED in
        -- the tray vault (special:tray) is not covering anything, by
        -- cover.lua's own definition (canCoverScreen refuses a special
        -- workspace), but its memory outlived the park. The vault itself
        -- un-floats a window on the way back out (see TrayApps.show), so the
        -- cover it remembered is gone -- and a stale memory is not harmless:
        -- `owns()` reads the MEMORY as the truth, so the next SUPER+F was
        -- spent "exiting" a cover that no longer existed and only the press
        -- after that one actually filled the screen. That is "can't put it in
        -- fullscreen" for every close-to-tray app: park it, bring it back,
        -- and the first fullscreen press did nothing.
        --
        -- Deliberately the same predicate the cover module uses for "can this
        -- window be seen covering the screen at all" rather than a second
        -- copy of it, so the two can never disagree about the vault.
        if cover and cover.canCoverScreen and cover.forget then
            for _, win in ipairs(allWins) do
                if win.address and not cover.canCoverScreen(win) then
                    cover.forget(win.address)
                end
            end
        end
    end)
    hl.timer(attachSweep, { timeout = 1000, type = "oneshot" })
end
hl.timer(attachSweep, { timeout = 1000, type = "oneshot" })
-- ═══ The tray guard is gone too ══════════════════════════════════════
--
-- The second half of the removed mechanism: the 150ms sweep that watched
-- every window on the desktop and pulled close-to-tray apps off it, the
-- release-permit file it honoured, and the `offDesktop` predicate. None of
-- it has a reason to exist now that there is no per-app tray behaviour, and
-- all of it was I/O on a timer, forever, for a feature that is gone.

-- ═══ Restacking a row into a column: MEASURED, and it is one-sided ═══════
--
-- CORRECTION (2026-10-02). An earlier version of this file, and earlier
-- sessions, recorded that Dwindle "cannot re-cut a row into a column" and
-- that a two-window stacked column could not be constructed on this build.
-- BOTH CLAIMS ARE WRONG. The user caught it by pointing at a working layout,
-- which was the right thing to do, and the measurement below is what actually
-- happens.
--
-- COLUMN -> ROW WORKS, on the first attempt, through the ordinary shim:
--
--     before                    @6,559 1695x502  |  @6,51 1695x502   (column)
--     move({direction="right"}) @857,51 844x1010 |  @6,51 845x1010    (row)
--
-- So the tiler re-cuts a column into a row without complaint. A two-window
-- column is also plainly constructible -- workspace 2 held exactly that
-- (two kitty, 1695x502 each, stacked) with no floats.
--
-- ROW -> COLUMN DOES NOT, and this is the half that is genuinely blocked:
--
--     before                @857,51 844x1010  |  @6,51 845x1010   (row)
--     move({direction="up"})  unchanged, twice, on BOTH windows
--     movewindow up/down      unchanged
--     swapwindow up           unchanged
--
-- Tried on a two-window row AND on a two-window row with each window focused
-- in turn. So the asymmetry is real: Dwindle will re-split a stacked pair
-- into a side-by-side pair, but will not re-split a side-by-side pair into a
-- stacked one. A swipe up or down on a side-by-side pair therefore has no
-- tiler-native restack, which is why FIELD_SWIPE refuses it.
--
-- WHY THE EARLIER TESTS PROVED NOTHING. Two mistakes, both mine, both of
-- which made the operation look impossible when it was merely untried:
--
--   1. `hl.get_workspace(2).windows` is a COUNT, a number -- not a list of
--      window objects. Iterating it errored or silently produced nothing, so
--      several "measured" runs logged empty and I read the silence as "no
--      change". `hl.get_workspace_windows(id)` is the list.
--   2. Those runs also went through `hl.dsp.window.move`, which I had
--      concluded was a no-op because an EARLIER run had shown it doing
--      nothing. It is not a no-op -- the run above uses the very same
--      dispatcher and it converted a column to a row.
--
-- Both mistakes have the same shape: an empty or unchanged reading was
-- recorded as a property of Hyprland rather than as a fault in the
-- measurement. Anything in this file that claims a compositor behaviour is
-- "impossible" deserves the same scepticism it just earned.
--
-- NOT ATTEMPTED: constructing a stacked pair by floating both windows into
-- column-shaped rects and un-floating them. That was tried and it un-floats
-- back into a row -- but given the correction above, it is worth re-testing
-- now that the measurement itself is known to have been unsound.

-- ═══ The graphical refusal shake: VERIFIED WORKING 2026-10-02 ═══════════
--
-- The neighbour-growth bug is GONE, and the proof is that the geometry of
-- every window is identical before, during and after a refusal. Sampled on a
-- live shake of a tiled firefox in a five-window layout:
--
--   BEFORE  brave@857,559 844x502 | kitty@6,51 1695x1010 | firefox@857,51
--           844x502 | brave@6,51 845x1010 | thunder@6,51 1695x1010
--   DURING  (byte-identical)
--   AFTER   (byte-identical)
--
-- Compare with the float shake this replaced, which held the partner at
-- 1695x1010 -- the whole work area -- for the full 144ms. Nothing moves now.
-- The window is never floated, so Dwindle is never asked to re-cut.
--
-- HOW IT WORKS, in one line: the window's PIXELS are hidden with
-- `set_prop opacity=0` (verified by md5 of a grim capture, and geometry
-- unchanged while invisible) while the shell paints the captured image in a
-- layer-shell overlay and vibrates THAT.
--
-- The sequencing lives in the shell, not here, and has to: grim takes ~140ms
-- cold, so capturing first (while the window is still visible, which is
-- invisible to the user because nothing has changed yet) is the only order
-- that does not flash a black hole where the window was.

-- ═══ A client that leaves its OWN fullscreen comes back as an attached window
--
-- REQUESTED 2026-10-29: "when making something fullscreen like a youtube video
-- in the brave browser or f11 etc, make sure the desktop app is also treated
-- as actually fullscreen and put back as attached window when done".
--
-- A fullscreen on this build is TWO fields, and they are set and cleared
-- separately:
--
--     fullscreen        -- the COMPOSITOR's half  (1 = maximized, 2 = fullscreen)
--     fullscreenClient  -- the CLIENT's request   (same encoding)
--
-- Entering works untouched: a YouTube video (or F11) and the compositor follows
-- on its own. MEASURED on the running Brave window with `hyprctl clients`:
-- fs=2 fullscreenClient=2 at=[0,0] size=[1707,1067] -- the whole 2560x1600
-- panel at scale 1.5, bar strip not reserved. Nothing here asks for that.
--
-- Leaving is where the halves come apart. Three F11 presses on that window
-- produced:
--
--     before   fs=2 client=2   (fullscreen, correct)
--     F11 #1   fs=2 client=0   <- client gone, COMPOSITOR STILL FULLSCREEN
--     F11 #2   fs=2 client=2
--     F11 #3   fs=2 client=1
--
-- The window keeps the fullscreen rect and stays on top of everything: the app
-- is a window again, the desktop still treats it as fullscreen. That is the
-- "put back as attached window when done" half of the report -- and it is a
-- STALE half, not a re-assert, measured by clearing both fields directly:
--
--     fullscreen_state({ internal = 0, client = 0, action = "set" })
--     -> fs=0 client=0 at=[6,51] size=[845,1010], and ten reads over the next
--        5s were identical: nothing in this config puts it back.
--
-- So the repair is one dispatch, in the direction the client cannot take for
-- itself: when the CLIENT's half is clear and the COMPOSITOR's half is still
-- set, the stale half is cleared and the window rejoins the layout as a tile.
--
-- It RUNS FROM TWO PLACES, deliberately: `window.fullscreen` (immediate), and
-- the attach sweep below (once a second, as the guarantee). The sweep is what
-- makes it converge even when an event is coalesced or missed -- measured: a
-- compositor-side un-fullscreen of a browser in HTML5 fullscreen produced no
-- readable event at all, because the app re-asserted in the same frame.
--
-- Two things keep it off the paths it must not touch:
--
--   * `cover.remember` -- SUPER+F and the four-finger swipe up deliberately
--     set the internal half while the client is NEVER told (that is the point:
--     a browser keeps its tabs). That state is client=0 internal=2 by
--     construction, i.e. indistinguishable from the bug by the numbers alone,
--     so the cover module's own MEMORY is the authority, not the numbers. Its
--     owns() predicate cannot be used here: owns() falls back to
--     isCoverState(), which is true for any fs ~= 0 window, so it excluded
--     every real client fullscreen from the repair.
--   * `clientFullscreen` -- the repair only ever undoes a fullscreen the client
--     ASKED for, and it only knows that because it watched the request. A
--     window in an internal fullscreen this desktop did not create is left
--     alone rather than demoted by the wrong code path.
--
-- Deliberately NOT done: forcing the compositor's half ON when only the
-- client's is set. That is the other shape of the same desync (fs=0
-- client=2, "the video fills the page but the window is a normal window"), and
-- it looks like the obvious symmetric fix -- but it turns every deliberate
-- un-fullscreen into a bounce: the sweep would put the window back fullscreen
-- a second later, forever, and SUPER+ALT+Space would stop being able to leave
-- fullscreen at all. The safe direction is the one that converges: towards the
-- layout, which is where the exit lands anyway.
--
-- The event hands over an HL.Window, NOT the address string that window.open
-- passes: measured, `tostring(arg)` reads "HL.Window(0x56464b22ca40)" while
-- findWindow() compares against `w.address` ("0x56464b22ca40"), so the first
-- version of this handler matched nothing and was a silent no-op (the trace
-- showed the event arriving and nothing ever happening). The address is
-- resolved here, while the object is certainly alive; the deferred step then
-- only sees a string.
local function addressOfEventWindow(win)
    if win == nil then return nil end
    if type(win) == "table" then return win.address end
    -- userdata: the fields hl.get_windows() exposes are on it too.
    local ok, addr = pcall(function() return win.address end)
    if ok and type(addr) == "string" and addr ~= "" then return addr end
    -- Last resort, the way window.open identifies its window: the string form
    -- is stable per window, so it can be matched against the live list.
    local key = tostring(win)
    for _, w in ipairs(hl.get_windows() or {}) do
        if tostring(w) == key then return w.address end
    end
    return nil
end

hl.on("window.fullscreen", function(win)
    local addr = addressOfEventWindow(win)
    if not addr then return end
    -- One frame: dispatchers are queued, so a read in the same tick as the
    -- event returns the state from before it (the note at anchoredTransition).
    hl.timer(function()
        local w = findWindow(addr)
        if not w then return end
        if (w.fullscreenClient or 0) ~= 0 then
            -- The entry half: remember the request so the exit can be
            -- recognised, and leave the compositor alone.
            clientFullscreen[addr] = true
            return
        end
        -- A cover an arriving window just pushed off the screen: put it back
        -- now, not on the next sweep. Everything else falls through to the
        -- stale-half repair below, exactly as before.
        repairEventDemote(addr)
        settleStaleFullscreen(addr)
    end, { timeout = 32, type = "oneshot" })
end)

-- ═══ Coming back to a desktop leaves its fullscreen window ALONE ════════
--
-- This used to sit here as a `workspace.active` hook that demoted the arriving
-- desktop's fullscreen window, written for the earlier report "when switching
-- a desktop make sure it goes from full screen back to attached". That is NOT
-- what the desktop wants: swiping or SUPER+<number>-ing back to the app you
-- left fullscreen must land on it fullscreen -- the switch is how you get back
-- to that app, not a request to un-fullscreen it.
--
-- What replaced it is the other half of the same report, "only attach if i
-- moved another app into that desktop": demoteFullscreenForMovedIn, in the
-- sweep above. Arrival cannot answer that question -- the only fact at
-- arrival is the desktop, which is true of every switch -- so it is answered
-- from the window list instead, by noticing a window that changed desktops.

-- ═══ A window opens on the desktop it was started from ═══════════════════
--
-- The base config sets `misc:initial_workspace_tracking = false`, which means a
-- window is placed on whatever desktop is focused at MAP time. Launch on
-- desktop 1, flip to 2 while a cold Electron start is still loading its window,
-- and it appears on 2. Turned on here, for every process the COMPOSITOR spawns
-- (keybinds, exec-once lines, the shell's own dispatchers): Hyprland plants
-- HL_INITIAL_WORKSPACE_TOKEN with the desktop that was active when the exec
-- ran, and the window lands there instead.
--
-- 1, not 2: single-shot. A token per launch, good for
-- `misc:initial_workspace_token_timeout` seconds (10 by default), so only the
-- window that launch is starting is pinned -- NOT every child the app opens
-- afterwards. Persistent (2) would keep a browser's windows on the desktop the
-- browser was started from for the whole session, which is the opposite of what
-- "keep it where I opened it" means.
--
-- Apps from the shell's launcher do not travel this path at all: open.sh starts
-- them itself so it can watch them, so it has no token from the compositor.
-- Those are handled by the launcher registry and the sweep in this file, which
-- records the desktop at launch time and moves the window there.
hl.config({
    misc = {
        initial_workspace_tracking = 1,
    },
})

-- Stay on the desktop when its last window closes (requested 2026-12-28).
-- Hyprland removes the active workspace when its last window closes and jumps
-- to another desktop. Keep the empty desktop open until a swipe or focus
-- change from the user.
local stayClosing = {}
hl.on("window.close", function(w)
    if not w or not w.workspace or not w.address then return end
    local id = w.workspace.id
    if not id or id < 1 or id > 100 then return end
    local act = hl.get_active_workspace()
    if not act or act.id ~= id then return end
    local rest = 0
    for _, o in ipairs(hl.get_windows() or {}) do
        if o and o.address ~= w.address and o.workspace and o.workspace.id == id then
            rest = rest + 1
        end
    end
    if rest > 0 then return end
    stayClosing[w.address] = id
end)
hl.on("window.destroy", function(w)
    if not w or not w.address then return end
    local id = stayClosing[w.address]
    stayClosing[w.address] = nil
    if not id then return end
    local function refocus(n)
        local a = hl.get_active_workspace()
        if a and a.id ~= id then
            local any = 0
            for _, o in ipairs(hl.get_windows() or {}) do
                if o and o.workspace and o.workspace.id == id then any = any + 1 end
            end
            if any == 0 then
                hl.dispatch(hl.dsp.focus({ workspace = id }))
            end
        end
        if n > 0 then
            hl.timer(function() refocus(n - 1) end, { timeout = 100, type = "oneshot" })
        end
    end
    hl.timer(function() refocus(25) end, { timeout = 120, type = "oneshot" })
end)
