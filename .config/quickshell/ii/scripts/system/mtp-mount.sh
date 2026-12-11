#!/usr/bin/env bash
# Reading a phone OR a camera as a folder. One implementation, for both halves
# of the shell that mount one: the file manager's Mount button and the shell's
# auto-mount at plug time (services/Volumes.qml).
#
# WHY THIS IS NOT ONE LINE ANY MORE.
#
# It used to be `aft-mtp-mount <mount point>` and nothing else, and that one
# line got two things wrong at once.
#
#   1. IT MOUNTED A DEVICE NOBODY ASKED FOR. aft-mtp-mount takes no device
#      argument: it connects to the first device *libmtp* knows about. libmtp is
#      a table of media players and Android phones -- its own udev rule file has
#      no Nikon entry at all -- so a camera is invisible to it, and with a phone
#      also on the cable the camera's mount point was filled with the PHONE's
#      storages ("Internal storage", "Internal storage (Dual Messenger)") and
#      every read under it failed with EIO. Measured on this machine: the
#      D7000's directory listed the Samsung's storage and `stock` on any child
#      said "Input/output error". The camera's files were never readable, and
#      what the person saw was a camera folder full of phone folders that broke
#      when opened.
#
#   2. IT HAD NO SECOND MOUNTER. A PTP camera is not MTP. libmtp cannot read one
#      at all, no matter how it is named, so no flag on aft-mtp-mount could ever
#      have fixed (1) for this device. The library that CAN read it is
#      libgphoto2 -- gphotofs below -- and until now this machine had no path
#      through it.
#
# So a mount is now: ASK WHICH KIND OF DEVICE THIS IS, then use that kind's
# library, named to exactly one device:
#
#   * a CAMERA -- `gphotofs --port=usb:<bus>,<dev>`. The PORT, not the model:
#     gphotofs with no argument also takes the first camera it finds (it mounted
#     the Samsung from the camera's own test mount), while a port is exactly one
#     device. Verified here: --port=usb:001,083 mounts the D7000 and lists
#     DCIM/174D7000, DCIM/175D7000.
#
#   * anything else -- `aft-mtp-mount -D <name>`. -D is the fix for (1): a filter
#     that matches nothing mounts nothing and says "no MTP device found", so a
#     camera can no longer be answered with somebody else's storage. The name
#     comes from sysfs (`manufacturer`, then `product`), which is what aft's
#     filter is matched against -- verified here: -D SAMSUNG mounts the phone,
#     -D NIKON_DSC_D7000 reports no device instead of mounting anything.
#
# ASKED OF WHOM, AND WHY IT MATTERS MORE THAN IT SOUNDS: libgphoto2's own
# `--auto-detect`, which names each device by PORT and says what it thinks it is
# -- "... (MTP)" for an Android phone, "... (PTP mode)" for a camera. It costs a
# fraction of a second and touches nothing. That answer is not a nicety: running
# aft-mtp-mount against a PTP camera does not merely fail, it HANGS for its whole
# timeout and leaves the camera wedged -- measured on the D7000, which then
# refused every session with "PTP I/O Error" until its port was reset. So a
# device libgphoto2 calls a PTP camera never sees aft at all.
#
#   * a PORT RESET when a camera answers nothing. A PTP session that was left
#     open -- another program on the device, a mount killed mid-read -- makes the
#     camera ignore Open Session until its USB port is reset, and the symptom is
#     not "no camera" but "PTP I/O Error". That is what `gphoto2 --reset` clears
#     (measured: it is what turned the D7000 from a permanent I/O error into a
#     browsable card), so it is tried once, on this device's port, and only after
#     the plain attempt failed.
#
# WHAT THIS DOES NOT DO: `-D` filters within libmtp's table, so two phones of the
# same manufacturer on one cable can still be swapped between each other by the
# aft attempt. That is a phone-vs-phone mix-up, both of which are readable by the
# same library -- and a camera, the case that was actually broken, cannot be on
# either side of it.
#
# OUTPUT: nothing when it worked. On failure, ONE LINE saying what happened --
# the caller puts it under a notification, and the shell's auto-mount logs it.
# Exit status: 0 mounted, 2 the device is gone, 3 no mounter installed, 1 the
# device did not answer.
set -u

action=${1:-}
dir=${2:-}
sysname=${3:-}

usage() {
    echo "usage: mtp-mount.sh mount <mount-point> <usb-name>" >&2
    echo "       mtp-mount.sh unmount <mount-point>" >&2
    exit 64
}

[ -n "$dir" ] || usage
case "$action" in
    mount) [ -n "$sysname" ] || usage ;;
    unmount) ;;
    *) usage ;;
esac

sysdir=/sys/bus/usb/devices
attr() { cat "$sysdir/$sysname/$1" 2>/dev/null; }

mounted() {
    if command -v mountpoint >/dev/null 2>&1; then
        mountpoint -q "$dir"
    else
        grep -qs " $dir fuse\." /proc/self/mounts
    fi
}

# A mounter that survived its own unmount keeps the device claimed, and the next
# mount then comes up as another empty directory -- measured as
# libusb_claim_interface() reporting "device is busy" while the mounter still
# exited 0. So the process goes with the mount, whichever of the two it is. The
# patterns are anchored full command lines, not name fragments: `pkill -f
# gphotofs` would also kill a mounter serving a different device.
kill_mounters() {
    local at=$1 pid
    for pid in $(pgrep -f -- "^aft-mtp-mount $at\$" 2>/dev/null) \
               $(pgrep -f -- "^gphotofs( .*)? $at\$" 2>/dev/null); do
        [ "$pid" = "$$" ] && continue
        kill "$pid" 2>/dev/null
    done
}

take_down() {
    local at=$1
    fusermount3 -u "$at" >/dev/null 2>&1 \
        || fusermount -u "$at" >/dev/null 2>&1 \
        || umount "$at" >/dev/null 2>&1
    kill_mounters "$at"
    sleep 0.3
    return 0
}

# "usb:001,083" -- the form gphoto2 and gphotofs both print and both accept.
# Re-read after a port reset, because a reset re-enumerates the device and its
# device number changes while its sysfs name does not.
port_of() {
    local bus dev
    bus=$(attr busnum)
    dev=$(attr devnum)
    [ -n "$bus" ] && [ -n "$dev" ] || return 1
    printf 'usb:%03d,%03d' "$bus" "$dev"
}

if [ "$action" = "unmount" ]; then
    take_down "$dir"
    exit 0
fi

mkdir -p "$dir" 2>/dev/null

# An unplugged device leaves its session behind -- a FUSE mount nobody is
# serving, which owns the directory and makes the next plug fail on a mount
# point that is still in use. It is taken down either way.
if ! [ -r "$sysdir/$sysname/idVendor" ]; then
    take_down "$dir"
    echo "the device is not plugged in"
    exit 2
fi

manufacturer=$(attr manufacturer)
product=$(attr product)
port=$(port_of)

# What libgphoto2 thinks this port is, in its own words -- "Samsung Galaxy
# models (MTP)" / "Nikon DSC D7000 (PTP mode)". Empty when it does not know the
# device (a phone libmtp knows and libgphoto2 does not, say), which is the case
# that falls through to aft.
model_at() {
    local p=$1 line
    [ -n "$p" ] || return 1
    command -v gphoto2 >/dev/null 2>&1 || return 1
    line=$(timeout 15 gphoto2 --auto-detect 2>/dev/null | grep -F " $p" | head -n 1)
    [ -n "$line" ] || return 1
    printf '%s' "$line"
}

# One session per device at a time is MTP's own rule, so the miss that follows a
# failed attempt is taken down before the next attempt names the same device.
reset_port() {
    command -v gphoto2 >/dev/null 2>&1 || return 1
    [ -n "$1" ] || return 1
    timeout 20 gphoto2 --port="$1" --reset >/dev/null 2>&1
    sleep 0.5
}

# Mounted is NOT enough for a camera, and this is the difference that matters:
# a session against a wedged camera mounts perfectly and then lists nothing at
# all -- measured here, an empty directory with a live gphotofs on it and no
# error anywhere. That is the same lie as the old wrong-device mount, one layer
# down, so the attempt only counts when the card answers with something.
try_gphoto() {
    command -v gphotofs >/dev/null 2>&1 || return 1
    local p
    p=$(port_of) || return 1
    timeout 60 gphotofs --port="$p" "$dir" >/dev/null 2>&1
    mounted || return 1
    [ -n "$(timeout 25 ls -A "$dir" 2>/dev/null)" ] && return 0
    take_down "$dir"
    return 1
}

try_aft() {
    command -v aft-mtp-mount >/dev/null 2>&1 || return 1
    local filter
    for filter in "$manufacturer" "$product"; do
        [ -n "$filter" ] || continue
        # Bounded, because this is the mounter that hangs on a device it cannot
        # read -- and a hang here would hold the mount point for as long as the
        # process lives.
        timeout 25 aft-mtp-mount -D "$filter" "$dir" >/dev/null 2>&1
        mounted && return 0
    done
    return 1
}

take_down "$dir"

model=$(model_at "$port")
kind=other
case "$model" in
    *"(MTP)"*)         kind=mtp ;;
    *"(PTP"*)          kind=camera ;;
esac

if [ "$kind" = "camera" ]; then
    if try_gphoto; then exit 0; fi
    # The session that was left open: the camera answers nothing until its port
    # is reset, and a reset re-enumerates it, so the port is read again.
    reset_port "$(port_of)"
    if try_gphoto; then exit 0; fi
    take_down "$dir"
    echo "the camera did not answer — replug it if this keeps happening"
    exit 1
else
    # libmtp first -- it is the library with write support and the one the
    # phone half of the shell was built and measured against.
    if try_aft; then exit 0; fi
    if try_gphoto; then exit 0; fi
    reset_port "$(port_of)"
    if try_gphoto; then exit 0; fi
fi

if ! command -v aft-mtp-mount >/dev/null 2>&1 && ! command -v gphotofs >/dev/null 2>&1; then
    echo "no mounter installed (pacman -S android-file-transfer gphotofs)"
    exit 3
fi

echo "the device did not answer — it may be held by another program"
exit 1
