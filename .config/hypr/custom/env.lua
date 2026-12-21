-- Your own environment variables.
-- Loaded AFTER the base env (hyprland/env.lua), so anything you set here wins.
--
-- Example:
-- hl.env("EDITOR", "nvim")
-- hl.env("BROWSER", "firefox")

-- Display scaling switches.
--
-- These two switches are what make an arbitrary fractional scale safe on this
-- machine, and they are why the "the scale must divide the panel into whole
-- logical pixels" rule that used to live in general.lua and apply-display.sh
-- was never true rather than merely cautious: `disable_scale_checks` turns OFF
-- Hyprland's own scale check -- the one that warns about (and can snap) a
-- scale which does not land on whole pixels. With it off, 1.5 is an ordinary
-- value, which is what the default is now.
--
-- They also keep Hyprland from popping up the "scale adjusted" notification on
-- every login.
--
-- They live here (not in general.lua) because this file is evaluated before the
-- monitor rules, so the checks are disabled before the scale is applied.
hl.config({
    debug = {
        -- Accept the configured fractional scale instead of snapping it.
        disable_scale_checks = true,
    },
    misc = {
        -- Never show the "scale adjusted" popup on login.
        disable_scale_notification = true,
    },
})

-- GPU selection: left to Hyprland's own detection. Do NOT set AQ_DRM_DEVICES
-- here to pin the Intel iGPU.
--
-- TWO reasons, both learned the hard way on 2026-09-28:
--
-- 1. IT DOES NOT WORK FROM HERE. AQ_DRM_DEVICES is read by Aquamarine when
--    the DRM backend initialises, which happens BEFORE this config is
--    evaluated. hl.env() therefore arrives too late: verified by
--    restarting Hyprland with a correct, colon-free value set below, and
--    the compositor still opened /dev/nvidia0 and held all 5 NVIDIA fds
--    exactly as before. An earlier attempt to do this (with a /dev/dri/
--    by-path value) crashed Hyprland 7 times and was rolled back.
--
-- 2. IF IT EVER IS SET HERE IT MUST NOT CONTAIN A COLON. AQ_DRM_DEVICES is
--    a COLON-separated list, and every /dev/dri/by-path symlink is named
--    after a PCI address, which itself contains colons. A by-path value is
--    split mid-path, every fragment fails to resolve, Aquamarine reports
--    "Found no gpus to use", and the compositor aborts into safe mode.
--
-- To actually let the dGPU idle, a variable has to be in the environment
-- BEFORE Hyprland is exec'd -- i.e. in the login environment
-- (~/.config/environment.d/ or "systemctl --user import-environment"), not
-- in this file. That needs a logout/login to take effect.
--
-- SO THE LOGIN ENVIRONMENT CARRIES IT, 2026-12-10: the SIBLING file
-- ~/.config/environment.d/95-nvidia-sleep.conf pins EGL, Vulkan and GLX to
-- the Intel iGPU for the whole session. That file is not in this repo (it is
-- written per machine and environment.d also holds runtime-written files such
-- as the theme toggle's), so it is not linked here -- read it for the
-- measurements. The short version: EGL enumerates NVIDIA FIRST on this
-- machine (`eglinfo -B`), so any consumer that does not name a vendor loads
-- libEGL_nvidia.so and opens /dev/nvidia*; with the EGL vendor pinned to
-- Mesa, LD_DEBUG shows libEGL_nvidia.so is not loaded at all, which is what
-- lets RTD3 (already enabled via /etc/modprobe.d/60-nvidia-pm.conf) engage.
-- AQ_DRM_DEVICES on its own was measured NOT to be enough -- see point 1
-- above -- which is why the pin is on the GL stack and not just the DRM node.

-- ── X11 (XWayland) app scale ──────────────────────────────────────────────
--
-- The companion to custom/general.lua's xwayland:force_zero_scaling = true
-- and custom/scripts/x11-dpi.sh's Xft.dpi. Those two give X11 apps a native
-- 2560x1600 canvas to draw into (crisp) and a DPI to size themselves with;
-- this block covers the two X11 apps that ignore Xft.dpi and have their own
-- knob instead.
--
-- Why so little is set here, and why nothing toolkit-wide is:
--
--   * GDK_SCALE and QT_SCALE_FACTOR MULTIPLY into whatever the compositor
--     already gives a Wayland app (they are read by the toolkit, not by the
--     X server). A global 1.5 would draw every Wayland GTK/Qt app at 2.25x;
--     a global 2 would draw them at 3x. So they are never set globally --
--     the file used to export GDK_SCALE from the fish login env whenever the
--     scale's integer part reached 2, which is exactly that bug waiting for
--     someone to pick 200%. A single X11-locked app that needs one gets it on
--     its own launcher line instead:  QT_QPA_PLATFORM=xcb QT_SCALE_FACTOR=$s.
--
--   * Xft.dpi (x11-dpi.sh) is the safe global one precisely because it is an
--     X server property: Wayland clients never read it.
--
-- QT_SCALE_FACTOR_ROUNDING_POLICY=PassThrough is the one Qt-wide exception,
-- and it is safe for the same reason: it changes only how Qt ROUNDS a scale
-- factor, never what the factor is. On Wayland the factor is the integer the
-- compositor reports (2 here), so passing it through is a no-op. On X11 Qt
-- derives its factor from Xft.dpi -- 144dpi -> 1.5 -- and without this it
-- rounds that to 2, drawing a 150%-size UI on a 150% desktop. Verified with a
-- Qt window on :1: devicePixelRatio 1.5 with this set (2 without it).
--
-- Steam's desktop UI is its own thing: STEAM_FORCE_DESKTOPUI_SCALING is
-- fractional and applies only to Steam, so it gets the exact scale and stays
-- crisp inside the native canvas. (Steam used to be served by
-- ~/.config/fish/conf.d/app-scale.fish, which only ever ran for fish logins;
-- it did not run for a Hyprland-launched Steam at all.)
--
-- Not covered on purpose: Java/Swing IDEs (Android Studio) size themselves
-- from the X11 DPI, which x11-dpi.sh now provides. If one ever comes up at
-- the wrong size, its own knob is -Dsun.java2d.uiScale=<scale> on that app's
-- launcher line, not a global JAVA_TOOL_OPTIONS.
local function displayScale()
    local f = io.open((os.getenv("HOME") or "") .. "/.cache/display/scale", "r")
    if not f then return 1.5 end
    local v = tonumber(f:read("*l"))
    f:close()
    if v and v >= 1 and v <= 2.5 then return v end
    return 1.5
end
local xScale = displayScale()
hl.env("QT_SCALE_FACTOR_ROUNDING_POLICY", "PassThrough")
hl.env("STEAM_FORCE_DESKTOPUI_SCALING", tostring(xScale))

-- Video decode: follow the GPU that actually drives the panel.
--
-- Optimus mode: pin to the Intel iGPU's iHD (the render node order varies by
-- boot, and the NVDEC shim hands Chromium frames it cannot composite on the
-- Intel GL stack). BIOS Dedicated GPU only (NVIDIA eDP-2 connected): Intel
-- is gone, so use the NVIDIA VA-API driver instead. Read once at Hyprland
-- start -- lands on next login.
local function nvidiaPanelConnected()
    local ok, p = pcall(io.popen, "grep -l '^connected' /sys/class/drm/card*-eDP-2/status 2>/dev/null")
    if not ok or not p then return false end
    local out = p:read("*a") or ""
    p:close()
    return out ~= ""
end
local dedicatedNvidia = nvidiaPanelConnected() or os.getenv("LIBVA_DRIVER_NAME") == "nvidia"
hl.env("LIBVA_DRIVER_NAME", dedicatedNvidia and "nvidia" or "iHD")
if dedicatedNvidia then
    -- The panel and compositor are on NVIDIA only. Make sure apps get NVIDIA
    -- EGL/Vulkan even if 99-gpu-mode.conf was removed before the BIOS switch.
    hl.env("__EGL_VENDOR_LIBRARY_FILENAMES", "/usr/share/glvnd/egl_vendor.d/10_nvidia.json:/usr/share/glvnd/egl_vendor.d/50_mesa.json")
    hl.env("VK_ICD_FILENAMES", "/usr/share/vulkan/icd.d/nvidia_icd.json")
end

-- Cursor: the same Bibata pair every wrapper forces, set at the session root
-- so every child of the compositor carries it (Wayland clients, xwayland,
-- portals, and the X11 clients spawned from this session).
hl.env("XCURSOR_THEME", "Bibata-Modern-Ice")
hl.env("XCURSOR_SIZE", "24")
-- XCURSOR_PATH with a shim dir first. Claude (and Chromium generally)
-- hardcodes an "Adwaita" cursor-theme request internally -- proven with an
-- LD_PRELOAD probe of XcursorLibraryLoadCursor / XcursorSetTheme -- so it
-- renders its stock black arrow regardless of the environment. The shim
-- ~/.local/share/cursor-shims/Adwaita is a symlink to the real Bibata theme,
-- so the *name* "Adwaita" now resolves to the user's cursor everywhere.
-- Path is applied after theme state in libXcursor, so it covers every app.
hl.env("XCURSOR_PATH", (os.getenv("HOME") or "") .. "/.local/share/cursor-shims:~/.local/share/icons:~/.icons:/usr/share/icons:/usr/share/pixmaps")
hl.env("HYPRCURSOR_THEME", "Bibata-Modern-Ice")

-- Graphics card mode (Settings > Display > Graphics card, written by
-- custom/scripts/gpu-mode.sh to ~/.config/environment.d/99-gpu-mode.conf).
--
-- SDDM starts Hyprland as `fish --login -c exec ...`, and fish does NOT read
-- environment.d (that is a systemd user manager format). So the mode file
-- reached systemd user services only, and every app Hyprland spawns --
-- terminals, launcher entries, Steam and its games -- stayed on the Intel
-- default even after a re-login. Read the same file here and hand its
-- variables to hl.env: they land in the environment of every child the
-- compositor starts from the next reload/login on. Hyprland's own DRM/EGL
-- init has already happened by this point (AQ_DRM_DEVICES is chosen at login
-- by fish/conf.d/aq-drm-devices.fish: Intel in Optimus, NVIDIA when BIOS
-- Dedicated GPU only connects eDP-2), so this cannot move the compositor.
local gpuModeFile = (os.getenv("HOME") or "") .. "/.config/environment.d/99-gpu-mode.conf"
do
    local f = io.open(gpuModeFile, "r")
    if f then
        local vars, nvidia = {}, false
        for line in f:lines() do
            if not line:match("^%s*#") then
                local key, val = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
                if key and val ~= "" then
                    vars[#vars + 1] = { key, val }
                    if key == "__NV_PRIME_RENDER_OFFLOAD" and val == "1" then
                        nvidia = true
                    end
                end
            end
        end
        f:close()
        if nvidia then
            for _, kv in ipairs(vars) do
                hl.env(kv[1], kv[2])
            end
        end
    end
end
