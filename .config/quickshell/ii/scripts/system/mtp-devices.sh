#!/usr/bin/env bash
# What is connected over MTP right now, and which of those things are mounted.
#
# WHY THIS EXISTS AT ALL. A phone in "File transfer" mode is NOT a disk: it has
# no /dev node, so it never appears in lsblk, and a drive list built on lsblk
# can only ever answer "nothing is plugged in" about it. Which is exactly the
# report this script was written for -- a Samsung on the end of a USB cable,
# invisible to the file manager, because the file manager was asking the kernel
# about block devices and a phone is not one.
#
# So the question is asked where the answer actually lives: sysfs. The one
# thing the kernel does expose about an MTP device is the interface class the
# protocol borrows from the camera world -- 06, Still Imaging. That is what
# `lsusb -t` shows for a Samsung in file-transfer mode, and a PTP camera shows
# the same thing, which is right: a camera's photos are readable through the
# same FUSE mounter.
#
# OUTPUT (one record per line, pipe separated):
#
#   dev|<usb name>|<vendor id>|<product id>|<manufacturer>|<product>
#   mounts|<mount point>|<entries>|<fstype>   one line per mounted mounter
#
# EITHER MOUNTER COUNTS, and both exist for a reason: a phone is read through
# libmtp (aft-mtp-mount) and a camera through libgphoto2 (gphotofs), because
# libmtp's device table has no cameras in it. See scripts/system/mtp-mount.sh --
# that script chooses, this one only reports what is mounted.
#
# ENTRIES IS THE POINT, and it is not decoration: "mounted" and "readable" are
# two different questions for MTP, and an AFT session that was refused storages
# (the phone was locked, or its "allow access to phone data" prompt had not been
# answered yet) mounts a real, perfectly empty directory and answers "nothing"
# for the rest of that session's life -- even after the phone is unlocked. A
# caller that reads a live mount as "the phone is open" shows an empty folder
# about a phone that is full, and never asks again. So the count is reported:
# 0 means the phone is refusing (a fresh session is needed), -1 means the mount
# did not answer at all (a dead FUSE session), and anything above 0 is a phone
# whose contents can be listed.
#
# Nothing here opens the device. That is deliberate and load-bearing: MTP is a
# single-session protocol, so a probe that claimed the device would knock the
# mount that is reading it offline. This reads descriptors only -- and lists a
# directory that some other process is already serving.
#
# Exit status: 0 when at least one device was found, 1 when none was -- so a
# caller (and the check suite) can ask "is anything on MTP right now?" without
# parsing anything.
set -u

found=0

# The mounts first: a caller learns which of the devices below is already open
# before it decides anything about them.
while read -r mtp_mnt mtp_fs; do
    [ -n "$mtp_mnt" ] || continue
    # A DEAD session first, because listing cannot tell it apart from a live
    # one. Measured on this machine with the phone long unplugged: the mount
    # was still in /proc/self/mounts, `ls -A` printed the two storages it
    # remembered ("Internal storage", "Internal storage (Dual Messenger)") and
    # exited 0, while every stat on them failed with "Transport endpoint is not
    # connected". Reported as a live, answering session, that is a phone the
    # caller offers to open -- and the mount still owning the directory is what
    # makes the next aft-mtp-mount on that path fail, so the phone never comes
    # back after it is plugged in again. Which is the report this check is for.
    # The mount point's own root is the cheapest question a live session must
    # answer and a dead one cannot.
    if ! timeout 5 stat -L "$mtp_mnt" >/dev/null 2>&1; then
        printf 'mounts|%s|-1|%s\n' "$mtp_mnt" "$mtp_fs"
        continue
    fi
    # ...and for a session that is still alive: `ls -A` distinguishes a live
    # but refused session (lists nothing, succeeds) from a wedged one (blocks
    # instead of failing, so it is bounded -- this script is on the hotplug
    # path).
    if mtp_out="$(timeout 5 ls -A "$mtp_mnt" 2>/dev/null)"; then
        mtp_n="$(printf '%s\n' "$mtp_out" | grep -c '[^[:space:]]')"
    else
        mtp_n=-1
    fi
    # THE FSTYPE IS CARRIED because the two mounters differ in what they can
    # do, not only in which device they read: libgphoto2's gphotofs serves a
    # camera as a READ-ONLY library of files (verified on a Nikon D7000: `touch`
    # inside the mount answers ENOENT and `cp` "cannot create regular file"),
    # while android-file-transfer's aft-mtp-mount can upload. The caller uses
    # this to say "a camera takes no files" instead of letting a copy fail on a
    # temp file it could never create.
    printf 'mounts|%s|%s|%s\n' "$mtp_mnt" "$mtp_n" "$mtp_fs"
done < <(awk '$3 == "fuse.aft-mtp-mount" || $3 == "fuse.gphotofs" { print $2, $3 }' /proc/self/mounts 2>/dev/null)

for dir in /sys/bus/usb/devices/*; do
    [ -r "$dir/idVendor" ] || continue
    name="${dir##*/}"
    # Interface directories are named "<device>:<config>.<interface>" and only
    # the colon-less ones describe a whole device.
    case "$name" in
        *:*) continue ;;
    esac

    speaks_mtp=""
    for iface in "$dir/$name":*; do
        [ -r "$iface/bInterfaceClass" ] || continue
        [ "$(cat "$iface/bInterfaceClass" 2>/dev/null)" = "06" ] && speaks_mtp=1
    done
    [ -n "$speaks_mtp" ] || continue

    printf 'dev|%s|%s|%s|%s|%s\n' \
        "$name" \
        "$(cat "$dir/idVendor" 2>/dev/null)" \
        "$(cat "$dir/idProduct" 2>/dev/null)" \
        "$(cat "$dir/manufacturer" 2>/dev/null)" \
        "$(cat "$dir/product" 2>/dev/null)"
    found=1
done

[ "$found" = 1 ] || exit 1
exit 0
