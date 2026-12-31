#!/usr/bin/env bash
# Check that this repo is fully installed on this machine.
# Prints one line per check and exits 1 if anything failed.
#   ./scripts/verify-install.sh

set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAIL=0

ok()   { printf '  ok    %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAIL=1; }
skip() { printf '  skip  %s\n' "$1"; }

echo "== repo"
if [[ "$REPO" == "$HOME/hyprland" ]]; then
    ok "repo is at ~/hyprland"
else
    fail "repo is at $REPO (expected ~/hyprland)"
fi

echo "== config symlinks"
for name in hypr quickshell illogical-impulse wireplumber; do
    target="$HOME/.config/$name"
    if [[ -L "$target" ]] && [[ "$(readlink -f "$target")" == "$(readlink -f "$REPO/.config/$name")" ]]; then
        ok "~/.config/$name -> repo"
    else
        fail "~/.config/$name is not linked to the repo"
    fi
done
for name in hypr/hypridle.conf ii-dictate.conf; do
    if [[ -L "$HOME/.config/$name" ]] || [[ -f "$HOME/.config/$name" ]]; then
        ok "~/.config/$name present"
    else
        fail "~/.config/$name missing"
    fi
done

echo "== binaries"
for bin in qs hyprctl Hyprland cliphist matugen cava fuzzel playerctl swappy hyprsunset yq bc; do
    if command -v "$bin" >/dev/null 2>&1; then
        ok "$bin"
    else
        fail "$bin not found"
    fi
done

echo "== fonts"
for font in "JetBrainsMono Nerd Font" "Material Symbols Rounded" "Google Sans Flex" "Readex Pro" "Space Grotesk"; do
    if fc-list 2>/dev/null | grep -qi "$font"; then
        ok "$font"
    else
        fail "font missing: $font"
    fi
done

echo "== helper scripts"
for f in extras/bin/*; do
    name="$(basename "$f")"
    [[ "$name" == "__pycache__" ]] && continue
    if [[ -x "$HOME/.local/bin/$name" ]]; then
        ok "~/.local/bin/$name"
    else
        fail "~/.local/bin/$name missing or not executable"
    fi
done

echo "== user units"
if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
    for unit in extras/systemd/user/*.service extras/systemd/user/*.timer; do
        [[ -e "$unit" ]] || continue
        name="$(basename "$unit")"
        # Dictation is optional (units live in extras/optional too); its idle
        # timer stays disabled on machines that do not run the daemon.
        if [[ "$name" == "ii-dictate-idle.timer" ]]; then
            skip "$name (optional dictation)"
            continue
        fi
        if systemctl --user is-enabled "$name" >/dev/null 2>&1; then
            ok "$name enabled"
        else
            fail "$name not enabled"
        fi
    done
else
    skip "systemd --user not reachable"
fi

echo "== hyprland"
if command -v hyprctl >/dev/null 2>&1 && hyprctl version >/dev/null 2>&1; then
    err="$(hyprctl configerrors 2>&1)"
    if [[ -z "$err" ]]; then
        ok "no config errors"
    else
        fail "config errors: $err"
    fi
else
    skip "no running Hyprland session"
fi

echo
if [[ $FAIL -eq 0 ]]; then
    echo "all checks passed"
else
    echo "some checks failed (see FAIL lines above)"
fi
exit "$FAIL"
