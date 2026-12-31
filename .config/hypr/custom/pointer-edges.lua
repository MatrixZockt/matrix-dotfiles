-- ── Extra pointer room at the left and right edges ──────────────────────
--
-- Requested 2026-12-14: the pointer must be able to go past the left and
-- right edge of the panel, "as if there is a second screen next to it". Only
-- the left and right edges -- the top and bottom stay as they are.
--
-- Later, same day: the pointer must NOT go fully away. When it hides behind
-- the right edge, one physical pixel of it must still show. So the travel is
-- measured, not guessed: the strips are as wide as the pointer's own picture
-- needs, and one pixel of that picture stays on the screen.
--
-- This may happen ONLY when a window is fullscreen (an app, or a video). On
-- the normal desktop the pointer must stop at the edge, because the edge is a
-- control there: resting on it opens the side bars, and a pointer that slides
-- off the screen to a place with no side bar and no click takes that control
-- away. So the strips are WIDE in fullscreen and 1 px outside it; with 1 px
-- the pointer stops on the last column of the panel, as it did before.
--
-- Hyprland clamps the pointer to the box that holds all monitors: there is no
-- option that gives one monitor extra travel, and the clamping is done inside
-- the compositor. So the only real way to make room is to make the layout
-- bigger: two very thin, headless outputs, one at each side.
--
--     HEADLESS-L   19 x 1600   at x = -19     (left of the panel)
--     eDP-1      1706.67 wide  at x = 0
--     HEADLESS-R    6 x 1600   at x = 1707    (right of the panel)
--
-- They are never shown. The pointer enters one of them and is drawn outside
-- the panel -- not hidden by a flag, just outside the visible area.
--
-- ── Why the two widths differ: the pointer is not centred ────────────────
-- The pointer image is 24 logical px with its hot spot at (5, 1): the picture
-- starts 5 px LEFT of the hot spot and ends 19 px right of it. Hyprland keeps
-- the hot spot inside the layout, so the picture always hangs off one side:
--   Right: hot spot max = strip end - 2. With a 6 px strip the hot spot stops
--          at 1711, the picture starts at 1706 -- 0.67 logical px (1 physical
--          px at scale 1.5) still lies on the panel. Measured: 5 px strip ->
--          max 1710, 6 -> 1711, 7 -> 1712 (picture fully gone).
--   Left:  hot spot min = strip start + 1. The picture ends 19 px right of
--          the hot spot, so the strip needs 19 px of room: start -19 gives
--          hot spot -18 and the picture ends at +1, still 1 px on the panel.
--          A narrower left strip pushes the picture further onto the panel.
--
-- ── The part that needs care: focus ──────────────────────────────────────
-- In Hyprland the monitor under the pointer becomes the FOCUSED monitor. Left
-- alone, that would (a) open new windows on the invisible strip and (b) send
-- workspace keybinds to the invisible strip, so the screen would look frozen.
-- The `monitor.focused` handler below puts focus straight back on the real
-- panel. Measured: the pointer does not warp back, and the panel's active
-- workspace does not change.
--
-- The strips are created on every config load, because a headless output only
-- lives for one Hyprland session. `hyprctl output create` on an output that
-- already exists prints an error and changes nothing, so a reload is safe.
-- The size/position rules are stored by Hyprland and applied to the output
-- whenever it appears.

-- The strips are WIDE always, on the desktop too (requested 2026-12-15: "the
-- cursor goes FURTHER than the edge of the screen so hovering doesnt work if
-- moving the cursor all the way to the border ... make the hover infinite to
-- the right side for the side bar hitbox and left infinite for the left side
-- hit box"). The edge hitbox now reaches to the very end of the pointer's
-- travel on both sides: wherever the pointer can go past the edge, the edge's
-- strip is there and hover still counts.
--   Right: 6 px  -- the most the pointer image can go past before vanishing
--   Left:  19 px -- the picture ends 19 px right of the hot spot
local REACH_L = 19
local REACH_R = 6
local STRIP_H = 1600           -- tall enough to cover the panel at any scale
-- 5 Hz, not 60. A headless output renders at its own refresh rate, and the
-- two strips at 60 Hz were the only real cost of this change. Nothing is ever
-- read from these strips, so a slow redraw is free. (CPU measurements on this
-- machine are too noisy to put a number on it: 47-76 ticks per 3 s with the
-- strips at 5 Hz against 49-50 without them.)
local STRIP_HZ = 5
local LEFT_NAME, RIGHT_NAME = "HEADLESS-L", "HEADLESS-R"
local PANEL_LOGICAL_W = 1707   -- eDP-1: 2560 physical / 1.5 scale, rounded up
local PANEL_NAME = "eDP-1"
-- Keep the strips' own workspaces out of the real desktop range 1..100.
-- Hyprland's automatic allocation gave HEADLESS-L 5 and HEADLESS-R 6 on this
-- machine, which are ordinary desktop numbers: creating the next desktop or
-- moving a window by workspace number then collided with these invisible
-- outputs. Renaming them to 101/102 leaves 1..100 entirely to real desktops.
local STRIP_WS = { [LEFT_NAME] = 101, [RIGHT_NAME] = 102 }

local function parkStripWorkspaces()
    local okm, mons = pcall(hl.get_monitors)
    if not okm or type(mons) ~= "table" then return end
    for _, m in ipairs(mons) do
        local name = nil
        pcall(function() name = m.name end)
        local want = type(name) == "string" and STRIP_WS[name] or nil
        if want then
            local id = nil
            pcall(function()
                if m.active_workspace then id = m.active_workspace.id end
            end)
            if id and id >= 1 and id <= 100 and id ~= want then
                hl.dispatch(hl.dsp.workspace.change_id({ workspace = id, id = want }))
            end
        end
    end
end

-- The real panel: the first monitor that is not one of our strips. A
-- function, not a constant, so a renamed panel (eDP-1 -> eDP-2 on different
-- hardware) cannot leave the guard pointing at nothing.
local function realMonitorName()
    local mons = hl.get_monitors()
    if mons then
        for _, m in ipairs(mons) do
            if m.name and not m.name:match("^HEADLESS%-") then return m.name end
        end
    end
    return PANEL_NAME
end

-- Written as width + position, because the position has to change with the
-- width: the left strip's right edge must stay on the panel's left edge
-- (x = 0) at every width, and the right strip's left edge on the panel's
-- right edge. Hyprland stores a rule for an output that does not exist yet
-- and applies it when that output appears.
local function setStripWidths(wl, wr)
    hl.monitor({ output = LEFT_NAME, mode = wl .. "x" .. STRIP_H .. "@" .. STRIP_HZ,
        position = tostring(-wl) .. "x0", scale = 1 })
    hl.monitor({ output = RIGHT_NAME, mode = wr .. "x" .. STRIP_H .. "@" .. STRIP_HZ,
        position = tostring(PANEL_LOGICAL_W) .. "x0", scale = 1 })
end

-- Create them. `hl.exec_cmd` spawns the child from Hyprland, which is how the
-- `hyprctl setcursor` line in custom/execs.lua already reaches the running
-- compositor at login. A retry loop covers the first seconds of a session,
-- when the socket may not answer yet.
hl.exec_cmd([[bash -c 'for i in 1 2 3 4 5; do hyprctl monitors >/dev/null 2>&1 && break; sleep 1; done; ]]
    .. [[hyprctl output create headless ]] .. LEFT_NAME .. [[; ]]
    .. [[hyprctl output create headless ]] .. RIGHT_NAME .. [[' &]])

-- ── Wide only while the screen is taken by one window ────────────────────
-- The test is the same one the shell's edge reveal uses: a window on the
-- panel's ACTIVE workspace whose fullscreen is not 0 (custom EdgeReveal.qml,
-- `monitorScope.fullscreenClient`). In that state the shell's edge strips are
-- suppressed already, so nothing there would open a side bar, and the pointer
-- is free to leave. Anywhere else the side bars live on the edge and the
-- pointer must stay on it.
--
-- It reads the workspace's own `has_fullscreen` (a compositor fact, no process
-- and no socket), so it also stays right while a popup or a notification has
-- the focus, which the active window alone would miss.
--
-- A 250 ms timer instead of the fullscreen events: the events miss the cases
-- that matter here (a fullscreen window closing, a workspace switch, a popup
-- taking focus). The mode is written only when the answer changes.
local stripWidths = nil
-- True while the shell's screen-snip selector (namespace
-- quickshell:regionSelector) is mapped. Set from layer.opened/layer.closed
-- events, so no polling is needed. While it is open the pointer must not rest
-- in a strip: the selector has no surface there, so motion events would stop.
local snipOpen = false
local snipSurfaceCount = 0

local function isFullscreen()
    local mons = hl.get_monitors()
    if not mons then return false end
    for _, m in ipairs(mons) do
        if m.name and not m.name:match("^HEADLESS%-") then
            local ok, ws = pcall(function() return m.active_workspace end)
            if not ok or ws == nil then return false end
            local ok2, fs = pcall(function() return ws.has_fullscreen end)
            return ok2 and fs == true
        end
    end
    return false
end

-- A shell popup is open (the snip, the colour picker, the launcher, ...).
-- The shell publishes that in its own runtime file, refreshed on every change
-- and kept alive while a popup is up (GlobalStates.qml, publishPopupState).
-- A missing or stale file reads as CLOSED, same 10 s window as the shell's
-- own readers.
local function popupOpen()
    local dir = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
    local f = io.open(dir .. "/ii-popup-open.json", "r")
    if not f then return false end
    local text = f:read("*a") or ""
    f:close()
    if not text:match('"open"%s*:%s*true') then return false end
    local ts = tonumber(text:match('"ts"%s*:%s*([%d%.]+)') or "")
    if ts == nil then return true end
    return (os.time() - ts) < 10
end

-- Put the pointer back on the real panel's edge when it is parked in a strip.
-- Only called while a shell popup is open: the popup's surface lives on the
-- real monitor only, so a pointer in a strip is outside it and the snip
-- crosshair stops following -- a fast move into a corner looked frozen.
-- Returns true when it moved the pointer.
local function clampCursorToPanel(real)
    local okp, cur = pcall(hl.get_cursor_pos)
    if not okp or not cur then return false end
    local cx, cy = tonumber(cur.x), tonumber(cur.y)
    if cx == nil or cy == nil then return false end
    local mons = hl.get_monitors()
    local mn = nil
    if mons then
        for _, m in ipairs(mons) do
            if m.name == real then mn = m break end
        end
    end
    if mn == nil then return false end
    local scale = tonumber(mn.scale) or 1
    if scale <= 0 then scale = 1 end
    local lw = (tonumber(mn.width) or 0) / scale
    local lh = (tonumber(mn.height) or 0) / scale
    local mx = tonumber(mn.x) or 0
    local my = tonumber(mn.y) or 0
    if lw <= 1 or lh <= 1 then return false end
    -- Clamp to the very border of the panel (not 1 px inside), so a resize
    -- box can reach the screen edge and keeps following the pointer while the
    -- button/finger is still moving along it.
    local tx = math.min(math.max(cx, mx), mx + lw - 0.05)
    local ty = math.min(math.max(cy, my), my + lh - 0.05)
    if math.abs(tx - cx) < 0.01 and math.abs(ty - cy) < 0.01 then return false end
    hl.dispatch(hl.dsp.cursor.move({ x = tostring(tx), y = tostring(ty) }))
    return true
end

local function pointerInStrip(real)
    local okp, cur = pcall(hl.get_cursor_pos)
    if not okp or not cur then return false end
    local cx = tonumber(cur.x)
    if cx == nil then return false end
    local mons = hl.get_monitors()
    if not mons then return false end
    local mn = nil
    for _, m in ipairs(mons) do
        if m.name == real then mn = m break end
    end
    if mn == nil then return false end
    local scale = tonumber(mn.scale) or 1
    if scale <= 0 then scale = 1 end
    local mx = tonumber(mn.x) or 0
    local lw = (tonumber(mn.width) or 0) / scale
    if lw <= 1 then return false end
    return cx < mx or cx >= mx + lw
end

local function syncStripWidths()
    -- One width, always: the strips are the edge hitbox extended outward, so
    -- they cover every pixel the pointer can reach past the panel.
    local wl, wr = REACH_L, REACH_R
    local key = wl .. "/" .. wr
    if key ~= stripWidths then
        stripWidths = key
        setStripWidths(wl, wr)
    end
    -- While a popup is open the pointer must stay on the panel. Only read the
    -- shell's popup file when the pointer is actually parked outside it, so
    -- the idle case is a cheap position check.
    local real = realMonitorName()
    if pointerInStrip(real) and (snipOpen or popupOpen()) then
        clampCursorToPanel(real)
    end
end

-- Fast popup guard: while a shell popup (the snip selector) is up, put the
-- pointer back on the panel within a few ms of it touching a strip. At 500 ms
-- a snip resize lost the pointer (and its hover resize updates) at the left
-- and right border for up to half a second, and a held drag could be
-- cancelled by Qt before the pointer came back. The popup file is sampled a
-- few times a second here (not every tick) to keep this cheap.
local popupCached = false
local popupTick = 0
local function guardPopupEdge()
    if snipOpen then
        -- Snip is open: no file read and no cache delay.
        popupCached = true
    else
        popupTick = (popupTick + 1) % 8
        if popupTick == 0 then popupCached = popupOpen() end
        if not popupCached then return end
    end
    local okp, cur = pcall(hl.get_cursor_pos)
    if not okp or not cur then return end
    local cx = tonumber(cur.x)
    if cx == nil then return end
    local real = realMonitorName()
    if not real then return end
    local mons = hl.get_monitors()
    local mn = nil
    if mons then
        for _, m in ipairs(mons) do
            if m.name == real then mn = m break end
        end
    end
    if mn == nil then return end
    local scale = tonumber(mn.scale) or 1
    if scale <= 0 then scale = 1 end
    local lw = (tonumber(mn.width) or 0) / scale
    local mx = tonumber(mn.x) or 0
    if lw <= 1 then return end
    if cx < mx or cx >= mx + lw then
        clampCursorToPanel(real)
    end
end

syncStripWidths()
parkStripWorkspaces()
-- The strips are created asynchronously at load, so park their workspaces
-- twice after creation instead of on every 250 ms tick.
hl.timer(function() parkStripWorkspaces() end, { timeout = 1000, type = "oneshot" })
hl.timer(function() parkStripWorkspaces() end, { timeout = 3000, type = "oneshot" })
hl.timer(syncStripWidths, { timeout = 500, type = "repeat" })
-- A reload can land while a strip still holds focus (e.g. right after a
-- programmatic pointer move under the old config): start with the panel.
hl.timer(function()
    local real = realMonitorName()
    if real then hl.dispatch(hl.dsp.focus({ monitor = real })) end
end, { timeout = 100, type = "oneshot" })

-- ── Keep the real panel focused ──────────────────────────────────────────
-- Fires when the monitor under the pointer changes. If that monitor is one of
-- the strips, focus goes back to the panel. The dispatch is in the
-- compositor (no process spawn), and the event only fires when the value
-- changes, so a parked pointer costs nothing.
-- The callback receives an HL.Monitor (a userdata in this build, not a
-- table), so read `.name` without a type test: indexing it works, and a
-- `type(mon) == "table"` guard silently skipped every event (measured).
--
-- Two different things move monitor focus onto a strip:
--   1. A programmatic pointer move (hl.dsp.cursor.move: the gestures'
--      cursorHold restore, the sidebar's pin dodge). Then the next 4-finger
--      swipe must act on the desktop, not on the strip's own workspace
--      101/102, so focus goes back at once (1 ms, after FocusState stores
--      the new monitor; a dispatch sent straight from this callback is
--      dropped).
--   2. A CLICK on a strip's layer surface. This also focuses the strip, and
--      an immediate refocus cancels that very click (Qt receives a cancel,
--      not a press), so the edge's double click over fullscreen never
--      reached EdgeReveal.qml. Only the click sequence needs focus to stay
--      on the strip; a click does not move the pointer, while a pointer
--      move does. So compare the cursor position with the last sample: if
--      it did not move, this is a click and the return waits 550 ms (just
--      past the 450 ms double-click window), then focus goes back.
local lastCursor = nil
local PENDING_TICKS = 22          -- 22 x 25 ms = 550 ms
local pendingTicks = 0
local CURSOR_EPS = 8.0         -- touchpad taps jitter the pointer a few px: still a click

local function readCursor()
    local ok, cur = pcall(hl.get_cursor_pos)
    if not ok or not cur then return nil end
    local x, y = tonumber(cur.x), tonumber(cur.y)
    if x == nil or y == nil then return nil end
    return { x = x, y = y }
end

local function cursorMoved(cur)
    if cur == nil then return false end
    if lastCursor == nil then
        lastCursor = { x = cur.x, y = cur.y }
        return true
    end
    local moved = math.abs(cur.x - lastCursor.x) > CURSOR_EPS
        or math.abs(cur.y - lastCursor.y) > CURSOR_EPS
    lastCursor.x, lastCursor.y = cur.x, cur.y
    return moved
end

local function refocusReal(real)
    if not real then return end
    hl.dispatch(hl.dsp.focus({ monitor = real }))
    -- While a shell popup is open (the snip, the colour picker, ...) the
    -- pointer must stay on the panel; put it back on the panel's edge.
    if snipOpen or popupOpen() then clampCursorToPanel(real) end
end

hl.on("monitor.focused", function(mon)
    local name = nil
    if mon ~= nil then
        local ok, n = pcall(function() return mon.name end)
        if ok and type(n) == "string" then name = n end
    end
    if type(name) ~= "string" then return end
    if not name:match("^HEADLESS%-") then return end
    local real = realMonitorName()
    if not real or real == name then return end
    local cur = readCursor()
    local moved = cursorMoved(cur)
    if moved or snipOpen then
        -- Pointer travel (or the first event after load), or any entry while
        -- the snip selector is open (the selector has no strip surface, so
        -- even a slow 1 px creep to the edge must return to the panel at
        -- once): return at once.
        pendingTicks = 0
        hl.timer(function()
            refocusReal(realMonitorName())
        end, { timeout = 1, type = "oneshot" })
    else
        -- A click on the strip: let the click/double-click complete first.
        pendingTicks = PENDING_TICKS
    end
end)

-- Sample the pointer while a click-focused strip may be waiting, and return
-- focus to the panel when the click window has passed. Also keeps the cursor
-- baseline fresh so the next monitor.focused can tell a move from a click.
hl.timer(function()
    guardPopupEdge()
    local cur = readCursor()
    if cur ~= nil then
        if lastCursor == nil then
            lastCursor = { x = cur.x, y = cur.y }
        else
            local moved = math.abs(cur.x - lastCursor.x) > CURSOR_EPS
                or math.abs(cur.y - lastCursor.y) > CURSOR_EPS
            lastCursor.x, lastCursor.y = cur.x, cur.y
            -- Pointer moved well onto the desktop (not the few px warp a
            -- strip click can leave behind): no click is landing here
            -- anymore, so do not hold focus on the invisible output.
            if pendingTicks > 0 and cur.x > 10 and cur.x < PANEL_LOGICAL_W - 10 then
                local real = realMonitorName()
                if real then
                    pendingTicks = 0
                    refocusReal(real)
                end
            end
        end
    end
    if pendingTicks > 0 then
        pendingTicks = pendingTicks - 1
        if pendingTicks == 0 then
            local real = realMonitorName()
            if real then
                local ok, am = pcall(hl.get_active_monitor)
                local focused = nil
                if ok and am ~= nil then
                    pcall(function() focused = am.name end)
                end
                if type(focused) == "string" and focused:match("^HEADLESS%-") then
                    refocusReal(real)
                end
            end
        end
    end
end, { timeout = 25, type = "repeat" })

-- While the snip selector is up, let the pointer crossing into a strip move
-- monitor focus: that fires monitor.focused at once, and the handler above
-- warps the pointer straight back onto the panel edge (1 ms, event-driven --
-- no 25 ms polling delay and no lost motion events while hovering at the
-- edge). When the selector closes, restore the normal fixed focus.
local function setSnipOpen(open)
    if snipOpen == open then return end
    snipOpen = open
    hl.config({ misc = { mouse_move_focuses_monitor = open } })
    if open then
        local real = realMonitorName()
        if real and pointerInStrip(real) then clampCursorToPanel(real) end
    end
end

local function snipLayer(ls)
    if ls == nil then return false end
    local ok, ns = pcall(function() return ls.namespace end)
    return ok and ns == "quickshell:regionSelector"
end

hl.on("layer.opened", function(ls)
    if snipLayer(ls) then
        snipSurfaceCount = snipSurfaceCount + 1
        setSnipOpen(true)
    end
end)

hl.on("layer.closed", function(ls)
    if snipLayer(ls) then
        snipSurfaceCount = math.max(0, snipSurfaceCount - 1)
        if snipSurfaceCount == 0 then setSnipOpen(false) end
    end
end)

-- Moving the pointer onto a strip must not move monitor focus with it:
-- focus stays on the real panel while the pointer is past the edge, so
-- workspace keys and new windows keep going to the panel.
hl.config({ misc = { mouse_move_focuses_monitor = false } })
