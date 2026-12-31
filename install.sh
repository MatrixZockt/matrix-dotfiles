#!/usr/bin/env bash
# Link this repo's .config/* into ~/.config, so the repo IS the live config.
# Anything already there gets backed up (never deleted).
#
#   ./install.sh            link everything
#   ./install.sh --dry-run  show what would happen, change nothing

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${XDG_CONFIG_HOME:-$HOME/.config}"
STAMP="$(date +%Y%m%d-%H%M%S)"
DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

echo "repo: $REPO"
echo "dest: $DEST"
echo

if [[ ! -d "$REPO/.config" ]]; then
    echo "error: $REPO/.config not found" >&2
    exit 1
fi

for src in "$REPO"/.config/*; do
    name="$(basename "$src")"
    target="$DEST/$name"
    rel="$(realpath --relative-to="$DEST" "$src")"

    if [[ -L "$target" ]]; then
        if [[ "$(readlink -f "$target")" == "$(readlink -f "$src")" ]]; then
            echo "  ok      $name (already linked)"
            continue
        fi
        echo "  relink  $name"
        [[ $DRY_RUN -eq 0 ]] && ln -sfn "$rel" "$target"
    elif [[ -e "$target" ]]; then
        echo "  backup  $name -> $name.$STAMP (backup kept)"
        if [[ $DRY_RUN -eq 0 ]]; then
            mv "$target" "$target.$STAMP"
            ln -s "$rel" "$target"
        fi
    else
        echo "  link    $name"
        [[ $DRY_RUN -eq 0 ]] && ln -s "$rel" "$target"
    fi
done

# Extras: desktop entries and icons for apps that do not ship them (see extras/).
# Without these, apps like AppImages fall back to a broken-image placeholder in
# the bar instead of showing their real logo.
for pair in "applications:$HOME/.local/share/applications" \
            "icons/hicolor/512x512/apps:$HOME/.local/share/icons/hicolor/512x512/apps" \
            "bin:$HOME/.local/bin"; do
    src="$REPO/extras/${pair%%:*}"
    dest="${pair##*:}"
    [[ -d "$src" ]] || continue
    mkdir -p "$dest"
    for f in "$src"/*; do
        # Skip directories (e.g. __pycache__): `install` aborts the whole
        # script when handed one, which used to cut the bin copy short.
        [[ -f "$f" ]] || continue
        echo "  copy    $(basename "$f") -> $dest"
        # bin/ holds executables (appimage-run, the double-click handler):
        # install with the exec bit. Everything else is plain data.
        if [[ "${pair%%:*}" == "bin" ]]; then
            [[ $DRY_RUN -eq 0 ]] && install -m 0755 "$f" "$dest/"
        else
            [[ $DRY_RUN -eq 0 ]] && cp -f "$f" "$dest/"
        fi
    done
done
if [[ $DRY_RUN -eq 0 ]]; then
    command -v gtk-update-icon-cache >/dev/null && \
        gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1
    # ...and the MIME cache, which is the other half of the same job. It is what
    # file managers and gio read to answer "what opens this type": an entry that
    # was just copied in is not offered as a handler for the types it claims
    # until this runs. The visible symptom is the AppImage double-click doing
    # nothing on a fresh install -- the entry exists, the helper exists, and the
    # mimeinfo.cache still lists the old answer.
    command -v update-desktop-database >/dev/null && \
        update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1
fi

# systemd USER units from extras/systemd. These are what make a helper survive
# logout/login; without this block the units in the repo are never deployed and
# the features they back silently do nothing on a fresh machine. Only user
# units are handled here -- anything needing root lives in extras/etc and is
# installed by the elevated KEYBOARD step below.
if [[ -d "$REPO/extras/systemd/user" ]]; then
    mkdir -p "$HOME/.config/systemd/user"
    for f in "$REPO/extras/systemd/user"/*.service; do
        [[ -e "$f" ]] || continue
        name="$(basename "$f")"
        echo "  unit    $name"
        if [[ $DRY_RUN -eq 0 ]]; then
            install -m 0644 "$f" "$HOME/.config/systemd/user/$name"
            # Enable without --now: starting a unit during install would race
            # the session that is still coming up, and every unit here is
            # WantedBy=default.target, so the next login starts it anyway. The
            # daemon-reload is needed for an already-running session to notice.
            systemctl --user daemon-reload >/dev/null 2>&1
            systemctl --user enable "$name" >/dev/null 2>&1 || \
                echo "  (could not enable $name -- enable it by hand)"
        fi
    done
    # TIMERS get the same treatment, and need it more: a timer that is installed
    # but not enabled does absolutely nothing, and `*.service` never matched one
    # Slices too: heavy.slice is the memory/CPU budget for renders and agents
    # (see extras/bin/heavy-run). Installing the wrapper without its slice would
    # run every "capped" command in a limit-less implicit slice.
    for f in "$REPO/extras/systemd/user"/*.slice; do
        [[ -e "$f" ]] || continue
        name=$(basename "$f")
        echo "  slice   $name"
        if [[ $DRY_RUN -eq 0 ]]; then
            install -m 0644 "$f" "$HOME/.config/systemd/user/$name"
        fi
    done
    # -- so a scheduled unit would have sat in the repo looking deployed. The
    # service it triggers is installed by the loop above; enabling the timer is
    # what puts it on the clock.
    for f in "$REPO/extras/systemd/user"/*.timer; do
        [[ -e "$f" ]] || continue
        name="$(basename "$f")"
        echo "  timer   $name"
        if [[ $DRY_RUN -eq 0 ]]; then
            install -m 0644 "$f" "$HOME/.config/systemd/user/$name"
            systemctl --user daemon-reload >/dev/null 2>&1
            systemctl --user enable "$name" >/dev/null 2>&1 || \
                echo "  (could not enable $name -- enable it by hand)"
        fi
    done
fi


# Removable media: the rule that lets the session user mount a stick, a card or
# a phone without the admin password. Same shape of elevated step as the
# Command Center's above -- and the same file the file manager's own note names
# (modules/filemanager/FileManagerContent.qml, mountVolume). Silent-sudo only:
# an install that is already running unattended must not stop to ask, and the
# file can always be deployed by hand from extras/etc/polkit-1/rules.d/.
REMOVABLE_POLKIT=0
if [[ -f "$REPO/extras/etc/polkit-1/rules.d/10-ii-removable-mount.rules" && $DRY_RUN -eq 0 ]]; then
    if [ "$(id -u)" -eq 0 ]; then
        REMOVABLE_POLKIT=1
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        REMOVABLE_POLKIT=1
    else
        echo "  (skipped: run 'sudo bash install.sh' or copy extras/etc/polkit-1/rules.d/10-ii-removable-mount.rules to /etc/polkit-1/rules.d/)"
    fi
fi
if [[ $REMOVABLE_POLKIT -eq 1 ]]; then
    sudo_or=""
    [ "$(id -u)" -ne 0 ] && sudo_or="sudo"
    $sudo_or install -Dm 0644 "$REPO/extras/etc/polkit-1/rules.d/10-ii-removable-mount.rules" \
        /etc/polkit-1/rules.d/10-ii-removable-mount.rules
    $sudo_or systemctl restart polkit 2>/dev/null || true
    echo "  polkit  removable-media rule installed (mount / umount / blockdev, no password)"
fi

# Touchpad quirks: the internal pad registers clicks with nothing on it, and
# the click arrives as a real BTN_LEFT from the pad's own button, so no
# compositor setting can drop it. libinput's ModelTouchpadPhantomClicks quirk
# is the documented fix. Same silent-sudo shape as the rule above: an install
# that is already unattended must not stop to ask, and the file can always be
# deployed by hand from extras/etc/libinput/. A reboot is needed because
# libinput reads quirks only when it initialises a device.
TOUCHPAD_QUIRK=0
if [[ -f "$REPO/extras/etc/libinput/local-overrides.quirks" && $DRY_RUN -eq 0 ]]; then
    if [ "$(id -u)" -eq 0 ]; then
        TOUCHPAD_QUIRK=1
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        TOUCHPAD_QUIRK=1
    else
        echo "  (skipped: run 'sudo bash install.sh' or copy extras/etc/libinput/local-overrides.quirks to /etc/libinput/)"
    fi
fi
if [[ $TOUCHPAD_QUIRK -eq 1 ]]; then
    sudo_or=""
    [ "$(id -u)" -ne 0 ] && sudo_or="sudo"
    $sudo_or install -Dm 0644 "$REPO/extras/etc/libinput/local-overrides.quirks" \
        /etc/libinput/local-overrides.quirks
    echo "  libinput touchpad phantom-click quirk installed (reboot to apply)"
fi

# Account recovery: ii-recover goes to /usr/local/sbin, root-owned, and its store
# directory /var/lib/ii-recovery is created root-owned too. Both are the security
# property, not housekeeping: the helper is run as root (pkexec from the settings
# app's Account page, or directly from a console when the password is gone), and a
# helper or a recovery record the session user could rewrite would be a way to
# reset the password with a code of one's own choosing. The settings page reads
# this file (0644, salt+hash only) so it can show whether a code is set -- the
# code itself is 100 random bits behind scrypt and is never stored.
#
# Changing a password needs none of this: /usr/bin/passwd is setuid and does that
# on its own (see extras/bin/ii-passwd).
RECOVER_SYSTEM=0
if [[ -f "$REPO/extras/sbin/ii-recover" && $DRY_RUN -eq 0 ]]; then
    if [ "$(id -u)" -eq 0 ]; then
        RECOVER_SYSTEM=1
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        RECOVER_SYSTEM=1
    else
        echo "  (skipped: run 'sudo bash install.sh' or copy extras/sbin/ii-recover to /usr/local/sbin/)"
    fi
fi
if [[ $RECOVER_SYSTEM -eq 1 ]]; then
    sudo_or=""
    [ "$(id -u)" -ne 0 ] && sudo_or="sudo"
    $sudo_or install -Dm 0755 "$REPO/extras/sbin/ii-recover" /usr/local/sbin/ii-recover
    $sudo_or install -d -m 0755 -o root -g root /var/lib/ii-recovery
    echo "  recover ii-recover installed (root-owned); /var/lib/ii-recovery ready"
    echo "          generate a code from Settings > Account, or: sudo ii-recover --setup"
fi

# Speaker amplifier at resume: the ALC298's speaker amp is powered only by
# vendor/coefficient registers written as root, and a suspend resets them. The
# registers are runtime state, so they have to be re-applied on every wake; with
# nothing doing it, sound works after a boot and is gone after the first sleep,
# while every mixer still reads "unmuted at 100%". This laptop's helper and its
# oneshot unit are installed outside this repo (it is machine-specific), so the
# hook proves the helper is there before installing itself.
if [[ -x /usr/local/sbin/razer-blade-speakers && $DRY_RUN -eq 0 ]]; then
    if [ "$(id -u)" -eq 0 ]; then
        SPEAKER_HOOK=1
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        SPEAKER_HOOK=1
    else
        echo "  (skipped: run install.sh as root, or copy extras/lib/systemd/system-sleep/50-razer-speakers to /usr/lib/systemd/system-sleep/)"
    fi
    if [[ "${SPEAKER_HOOK:-0}" -eq 1 ]]; then
        sudo_or=""
        [ "$(id -u)" -ne 0 ] && sudo_or="sudo"
        $sudo_or install -Dm 0755 "$REPO/extras/lib/systemd/system-sleep/50-razer-speakers" \
            /usr/lib/systemd/system-sleep/50-razer-speakers
        echo "  speaker amp resume hook installed"
    fi
fi

# HDA codec guard: the ALC298 can come back from a suspend SILENT rather than
# dead -- answering 0x0 to every verb -- and nothing in userspace notices until
# `pipewire` blocks inside the kernel behind it. By then no restart, no SIGKILL
# and no userspace reset reaches the card, and only a reboot brings sound back
# (measured 2026-12-10). The helper asks the codec a question at resume and, when
# it does not answer, resets the HDA controller's PCI function -- which works
# only in that first window, before anything blocks on the bus.
#
# Root-owned for the same reason as ii-recover: it writes /sys/bus/pci and the
# codec's hwdep node, neither of which the session can reach, and a helper the
# session user could rewrite would be a way to unbind the audio device. It is
# driven by a system-sleep hook rather than a unit, because system-sleep is the
# only path that runs as root on every resume with no polkit prompt; the hook
# sorts before 50-razer-speakers so a reset lands before the amp registers are
# re-written. It has no boot-time role: a reboot is the one case a reset cannot
# help with.
CODEC_GUARD=0
if [[ -f "$REPO/extras/sbin/hda-codec-guard" && $DRY_RUN -eq 0 ]]; then
    if [ "$(id -u)" -eq 0 ]; then
        CODEC_GUARD=1
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        CODEC_GUARD=1
    else
        echo "  (skipped: run 'sudo bash install.sh', or copy extras/sbin/hda-codec-guard to"
        echo "   /usr/local/sbin/ and extras/lib/systemd/system-sleep/50-hda-codec-guard to /usr/lib/systemd/system-sleep/)"
    fi
fi
if [[ $CODEC_GUARD -eq 1 ]]; then
    sudo_or=""
    [ "$(id -u)" -ne 0 ] && sudo_or="sudo"
    $sudo_or install -Dm 0755 "$REPO/extras/sbin/hda-codec-guard" \
        /usr/local/sbin/hda-codec-guard
    $sudo_or install -Dm 0755 "$REPO/extras/lib/systemd/system-sleep/50-hda-codec-guard" \
        /usr/lib/systemd/system-sleep/50-hda-codec-guard
    echo "  codec guard installed (resume hook)"

    # ...and the boot-time half. The codec also fails to enumerate on a cold
    # boot (2026-12-11: "hda codecs found, mask 4", only auto_null, "Dummy
    # Output"): the sleep hook never runs for that, and nothing else at boot
    # touches the PCI function, so the boot unit is what makes the repair
    # automatic instead of a reboot. Enabled here because an installed unit that
    # is not enabled does nothing at all -- the unit is oneshot and exits in
    # milliseconds when the codec is healthy.
    $sudo_or install -Dm 0644 "$REPO/extras/lib/systemd/system/hda-codec-boot-guard.service" \
        /etc/systemd/system/hda-codec-boot-guard.service
    $sudo_or systemctl daemon-reload
    $sudo_or systemctl enable hda-codec-boot-guard.service >/dev/null 2>&1 \
        && echo "  codec guard enabled at boot (hda-codec-boot-guard.service)" \
        || echo "  (could not enable hda-codec-boot-guard.service -- enable it by hand)"
fi

# Lid state at resume: this laptop's firmware never reports the lid as open
# after a resume and _LID keeps answering "closed", so the driver, the input
# switch, the proc file and logind all agree on a wrong value -- and on
# 2026-10-16 the post-resume lid watcher slept a machine whose lid was open.
# The kernel's own quirk table answers exactly this firmware for sibling KEYBOARD
# models, but not for this one, and `button` is built into the kernel (no
# button.ko) so the parameter has to be set at boot from userspace. The unit's
# header carries the measurement and the revert recipe; a failure here is
# visible in `systemctl --failed` and named by lid-guard.sh in the journal.

# Remaining system-wide files in extras/etc and extras/lib (sysctl, udev and
# modprobe rules, hda-codec watch units, sleep hooks). The blocks above cover
# the files with special setup; this loop makes sure a fresh machine also gets
# the rest, and enables the timer that goes with them. Same silent-sudo rule:
# without root these are skipped with a note, never a password prompt.
ROOT_EXTRAS=0
if [[ $DRY_RUN -eq 0 ]]; then
    if [ "$(id -u)" -eq 0 ]; then
        ROOT_EXTRAS=1
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        ROOT_EXTRAS=1
    else
        echo "  (skipped: run 'sudo bash install.sh' to deploy extras/etc and extras/lib)"
    fi
fi
if [[ $ROOT_EXTRAS -eq 1 ]]; then
    sudo_or=""
    [ "$(id -u)" -ne 0 ] && sudo_or="sudo"
    if [[ -d "$REPO/extras/etc" ]]; then
        while IFS= read -r -d '' f; do
            rel="${f#$REPO/extras/}"
            $sudo_or install -Dm 0644 "$f" "/$rel"
            echo "  system  /$rel"
        done < <(find "$REPO/extras/etc" -type f -print0 | sort -z)
    fi
    if [[ -d "$REPO/extras/lib/systemd/system" ]]; then
        for f in "$REPO/extras/lib/systemd/system"/*; do
            [[ -e "$f" ]] || continue
            $sudo_or install -Dm 0644 "$f" "/etc/systemd/system/$(basename "$f")"
            echo "  system  /etc/systemd/system/$(basename "$f")"
        done
    fi
    if [[ -d "$REPO/extras/lib/systemd/system-sleep" ]]; then
        for f in "$REPO/extras/lib/systemd/system-sleep"/*; do
            [[ -e "$f" ]] || continue
            $sudo_or install -Dm 0755 "$f" "/usr/lib/systemd/system-sleep/$(basename "$f")"
            echo "  sleep   $(basename "$f")"
        done
    fi
    $sudo_or systemctl daemon-reload >/dev/null 2>&1 || true
    $sudo_or systemctl enable hda-codec-boot-guard.service hda-codec-watch.timer >/dev/null 2>&1 || true
    $sudo_or sysctl --system >/dev/null 2>&1 || true
    $sudo_or udevadm control --reload >/dev/null 2>&1 || true
fi

# Make AppImages and loose executables launch on double-click, permanently:
# register appimage-run as the default handler for their mime types. This
# writes [Default Applications] entries into ~/.config/mimeapps.list, which
# gio and every xdg-compliant file manager re-read on each login -- nothing
# else to do after install. Only claimed when a type has NO handler yet, so
# a choice the user (or another tool) makes later always wins.
if [[ $DRY_RUN -eq 0 ]]; then
    for mime in application/vnd.appimage \
                application/x-executable \
                application/x-pie-executable; do
        if [[ -n "$(XDG_DATA_DIRS=/usr/share xdg-mime query default "$mime" 2>/dev/null)" ]]; then
            echo "  mime    $mime (already has a handler, left alone)"
        else
            XDG_DATA_DIRS=/usr/share xdg-mime default appimage-run.desktop "$mime" && \
                echo "  mime    $mime -> appimage-run.desktop"
        fi
    done
else
    echo "  mime    (dry run) appimage-run would become the double-click handler for AppImages/executables"
fi

# Pictures open through ii-open-image, which is Loupe with one repair in front
# of it: a file that arrived cut short (Slack hands over a PNG whose tail was
# never received, and Loupe answers with "unexpected end of file") is rebuilt
# from the rows that did arrive instead of being refused. Claimed for every
# type the entry lists, because a truncated file is only discovered at open
# time -- unlike the AppImage block above, which defers to an existing choice.
# Every file that is already whole passes through untouched, so the only thing
# a plain viewer would do differently is fail.
if [[ $DRY_RUN -eq 0 ]]; then
    for mime in image/png image/jpeg image/webp image/gif \
                image/avif image/heif image/bmp image/tiff; do
        xdg-mime default ii-open-image.desktop "$mime" && \
            echo "  mime    $mime -> ii-open-image.desktop"
    done
else
    echo "  mime    (dry run) ii-open-image would become the handler for image files"
fi

echo
if [[ $DRY_RUN -eq 1 ]]; then
    echo "dry run: nothing was changed."
    exit 0
fi

cat <<'EOF'
Done. Next steps on a fresh machine:

  1. Make sure the desktop stack is installed (Hyprland 0.56+, Quickshell, the
     illogical-impulse packages). The easy path is end-4's installer:
       git clone https://github.com/end-4/dots-hyprland ~/dots-hyprland
       cd ~/dots-hyprland && ./setup install
     ...then re-run this script so YOUR config wins over theirs again.

  2. Reload Hyprland:   make reload
  3. See what broke:    make check
  4. Optional: extras/optional/ is NOT installed (local llama-server unit and scripts).
     Copy it by hand if you want it; see the README.
EOF
