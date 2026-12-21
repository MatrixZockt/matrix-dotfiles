#!/usr/bin/env bash
# Which graphics card does the heavy drawing.
#
# Requested 2026-12-15: "add a switch in the settings where i can change this
# mode so that the GPU is actually being used for rendering".
#
# ── What this machine can and cannot do ──────────────────────────────────
# Two cards: the Intel iGPU (00:02.0) has eDP-1 and the RTX 4070 (01:00.0)
# has eDP-2. This Razer Blade 16 supports BIOS Chipset > GPU MODE.
#   * Default / Optimus: eDP-1 is connected on Intel, eDP-2 on NVIDIA is
#     disconnected. The NVIDIA card is render-offload and frames are copied
#     to Intel.
#   * Dedicated GPU only: the MUX routes the panel to NVIDIA eDP-2. Then
#     Hyprland can drive the screen directly on the NVIDIA card (the login
#     script detects the connected eDP and sets AQ_DRM_DEVICES to it).
# The mode is a BIOS setting and needs a reboot; Linux cannot switch the mux.
#
# What IS real, and is what this script switches, is which card draws the
# CONTENT: which GPU an app's OpenGL, Vulkan and video work run on. That is
# where the frames cost anything.
#
#   integrated  Everything on the Intel iGPU (today's setting). Least power,
#               least heat, and the NVIDIA card stays in runtime suspend.
#   nvidia      Apps get the NVIDIA card for their own drawing (PRIME
#               offload); the result is copied to the Intel card for the
#               screen. More heat and more battery, much more 3D speed.
#
# ── Why a file and not a live variable ───────────────────────────────────
# EGL, Vulkan and GLX choose their card when a program STARTS, and the
# compositor chooses its own at login. A running program cannot be moved from
# one card to the other. So the choice is written where the session reads it
# at login -- ~/.config/environment.d -- and it applies the next time you log
# out and back in. Apps started after that log-in get the new card.
#
# ── Why 99- and not 95- ──────────────────────────────────────────────────
# ~/.config/environment.d/95-nvidia-sleep.conf pins everything to Intel so the
# NVIDIA card can sleep. environment.d is read in name order and the LAST
# value of a variable wins, so this file (99-) must sort after it to be able to
# override it. In `integrated` mode this file is removed, and the 95- pins
# apply exactly as they did before this script existed -- one owner, no copy.
#
# Usage:
#   gpu-mode.sh integrated|nvidia   write the mode
#   gpu-mode.sh status              print the mode in effect at the next login
#   gpu-mode.sh current             print what the session is drawing on now
set -u

CONF="${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/99-gpu-mode.conf"
EGL_DIR=/usr/share/glvnd/egl_vendor.d
VK_DIR=/usr/share/vulkan/icd.d

nvidia_panel() {
    for s in /sys/class/drm/card*-eDP-*/status; do
        [ "$(cat "$s" 2>/dev/null)" = connected ] || continue
        card=${s#/sys/class/drm/}; card=${card%%-eDP-*}
        drv=$(basename "$(readlink -f "/sys/class/drm/$card/device/driver" 2>/dev/null)")
        [ "$drv" = nvidia ] && return 0
    done
    return 1
}

status() {
    if nvidia_panel || { [ -f "$CONF" ] && grep -q '^__NV_PRIME_RENDER_OFFLOAD=1' "$CONF"; }; then
        echo nvidia
    else
        echo integrated
    fi
}

# Where the session actually is right now -- not where it will be. Read from
# the running GL stack, so "I flipped the switch and nothing changed" is a
# question with an answer.
current() {
    if command -v glxinfo >/dev/null 2>&1; then
        glxinfo -B 2>/dev/null | sed -n 's/^OpenGL renderer string: //p' | head -1
    elif command -v eglinfo >/dev/null 2>&1; then
        eglinfo -B 2>/dev/null | sed -n 's/^ *OpenGL renderer string: //p' | head -1
    else
        echo "unknown"
    fi
}

write_nvidia() {
    local egl="$EGL_DIR/50_mesa.json"
    local vk="$VK_DIR/intel_icd.json"
    [ -f "$EGL_DIR/10_nvidia.json" ] && egl="$EGL_DIR/10_nvidia.json:$egl"
    [ -f "$VK_DIR/nvidia_icd.json" ] && vk="$VK_DIR/nvidia_icd.json:$vk"
    mkdir -p "$(dirname "$CONF")"
    cat > "$CONF" <<EOF
# Written by hypr/custom/scripts/gpu-mode.sh -- do not edit by hand.
# Mode: nvidia (Settings > Display > Graphics card).
#
# Overrides 95-nvidia-sleep.conf, which pins the same variables to Intel so the
# NVIDIA card can stay asleep. Last value in name order wins, and 99 sorts
# after 95.
#
# Both cards are named, in the order we want them tried: the NVIDIA card first
# for the work, the Intel vendor kept in the list because the panel is wired to
# it and the compositor still has to draw something there.
__EGL_VENDOR_LIBRARY_FILENAMES=$egl
VK_ICD_FILENAMES=$vk
# PRIME render offload: the three variables the NVIDIA driver documents for
# "draw on the dGPU, present on the card that owns the screen".
__NV_PRIME_RENDER_OFFLOAD=1
__NV_PRIME_RENDER_OFFLOAD_PROVIDER=NVIDIA-G0
__GLX_VENDOR_LIBRARY_NAME=nvidia
__VK_LAYER_NV_optimus=NVIDIA_only
EOF
}

case "${1:-}" in
    integrated)
        # The internal panel is on NVIDIA eDP-2 (BIOS dedicated GPU mode):
        # "integrated" cannot drive it, so keep the NVIDIA session env.
        if nvidia_panel; then
            write_nvidia
            echo "nvidia"
        else
            rm -f "$CONF"
            echo "integrated"
        fi
        ;;
    nvidia)
        write_nvidia
        echo "nvidia"
        ;;
    status)
        status
        ;;
    current)
        current
        ;;
    *)
        echo "usage: $(basename "$0") integrated|nvidia|status|current" >&2
        exit 2
        ;;
esac
