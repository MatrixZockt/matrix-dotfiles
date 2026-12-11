#!/usr/bin/env bash
# Fetch a Google Doc as a real office file, through the rclone remote behind its
# mount.
#
#   gdoc-export.sh <path inside the mount> <out file>
#
# ── Why this is a separate step ────────────────────────────────────────────
# A Google Doc is not a file in the cloud: it is an editable object, and its
# size is UNKNOWN until Google converts it. rclone therefore shows it in a
# mount under a file name with the size -1, which a FUSE mount can only report
# as 0 -- so reading the mounted path gives an empty file, every time. That is
# documented rclone behaviour, not a broken mount:
#   https://rclone.org/drive/#limitations-of-google-docs
#
# The content exists only as an EXPORT, and rclone performs one when it COPIES
# the object (the mount is not involved at all). That costs a server-side
# conversion per document: measured here at 8-24 s for a 10 KB report, on
# rclone's shared OAuth project, where bursts are also rate limited. So the
# result is KEPT: the converted file is cached under
# $XDG_CACHE_HOME/quickshell/gdoc and reused until the document changes, which
# turns the second look (and every other tile size) into a local copy.
#
# Two callers can want the same document at the same moment -- the tile on the
# wall and the pane beside it -- and each one starting its own conversion is
# two conversions of one document. `flock` on the per-document lock makes the
# second WAIT and then take the file the first one wrote, so a document is
# converted at most once per session per edit.
#
# The remote and the path inside it are derived from the mount that actually
# contains the file (from /proc/mounts), not from a hard-coded "gdrive:" or
# "$HOME/Google Drive": another machine, a second mount of the same remote
# ("gdrive{lRN-c}:"), or a phone's MTP mount all resolve to whatever is mounted
# there.
#
# Exit 0 only when <out> exists and is not empty.
set -u
path=${1:-}
out=${2:-}
[ -n "$path" ] && [ -n "$out" ] || exit 2

# The containing rclone mount, as "device<TAB>mountpoint". Spaces in
# /proc/mounts are written as \040, and a mountpoint can contain one.
info=$(python3 - "$path" <<'PY'
import sys
target = sys.argv[1]
best = None
for line in open("/proc/mounts"):
    parts = line.split()
    if len(parts) < 3 or not parts[2].startswith("fuse.rclone"):
        continue
    mnt = parts[1].replace("\\040", " ")
    if target == mnt or target.startswith(mnt.rstrip("/") + "/"):
        if best is None or len(mnt) > len(best[1]):
            best = (parts[0].replace("\\040", " "), mnt)
if best:
    print(best[0] + "\t" + best[1])
PY
) || exit 3
[ -n "$info" ] || exit 3
remote_dev=${info%%$'\t'*}
mount_point=${info#*$'\t'}

# The device is the remote as rclone names it, possibly with the instance
# suffix a second mount of the same remote gets: "gdrive{lRN-c}:" -> "gdrive:".
remote=$(printf '%s' "$remote_dev" | sed 's/{[^}]*}//')
case "$remote" in
    *:) ;;
    *) exit 3 ;;
esac
rel=${path#"$mount_point"}
rel=${rel#/}

conf=${RCLONE_CONFIG:-$HOME/.config/rclone/rclone.conf}
[ -r "$conf" ] || exit 4

# ── What the export is called ──────────────────────────────────────────────
# rclone picks the export FORMAT from the destination's extension, and the
# extractor downstream picks its reader from the same suffix -- so the cache
# keeps the name the mount gave the document ("Report.docx" -> .docx). A
# Google Sheet mounted as .xlsx therefore exports as a spreadsheet, not as a
# Word file with a spreadsheet's bytes.
suffix=$(printf '%s' "${path##*.}" | tr '[:upper:]' '[:lower:]')
case "$suffix" in
    docx|docm|odt|ott|rtf|epub|xlsx|xlsm|ods|ots|pptx|odp|doc|xls|ppt) ;;
    *) suffix=docx ;;   # an extensionless object: a document is the safe guess
esac

cache_root=${XDG_CACHE_HOME:-$HOME/.cache}
cache_dir=$cache_root/quickshell/gdoc
mkdir -p "$cache_dir" 2>/dev/null || exit 5

# mtime is part of the key: a Google Doc's mounted mtime is its Drive
# modifiedTime, so editing the document in the browser gives a different key
# and the next look converts again. Otherwise the cached export would be shown
# for ever, however much the document had changed.
stamp=$(stat -c %Y -- "$path" 2>/dev/null || printf '0')
key=$(printf '%s' "$remote$rel|$stamp" | md5sum | cut -d' ' -f1)
doc="$cache_dir/$key.$suffix"

# ── Already converted: it is a copy, not a download ───────────────────────
if [ -s "$doc" ]; then
    cp -f -- "$doc" "$out" 2>/dev/null && exit 0
    exit 6
fi

# One conversion per document at a time (see the header). `-w 150` is the same
# ceiling as the conversion itself: past it the tile keeps its icon rather
# than waiting on a lock that is not going to be released.
lock="$cache_dir/$key.lock"
exec 9>"$lock" 2>/dev/null || exit 5
command -v flock >/dev/null 2>&1 && flock -w 150 9
# The holder may have finished while this call waited: take its file rather
# than converting the same document a second time.
if [ -s "$doc" ]; then
    cp -f -- "$doc" "$out" 2>/dev/null && exit 0
    exit 6
fi

tmp="$doc.part.$$"
rm -f -- "$tmp"
# 150 s: this is a conversion on Google's side, not a download of a file that
# already exists. Past that the tile keeps its icon instead of waiting for a
# result that is not coming. `nice` keeps the shell and the mount ahead of it,
# the same way every other remote thumbnail behaves.
timeout 150 nice -n 19 rclone copyto "$remote$rel" "$tmp" \
    --config "$conf" --stats 0 --quiet >/dev/null 2>&1
# Renamed into the cache only when it is a complete file, so no half-converted
# document is ever served as though it were the document.
[ -s "$tmp" ] || { rm -f -- "$tmp"; exit 7; }
mv -f -- "$tmp" "$doc" 2>/dev/null || { rm -f -- "$tmp"; exit 7; }
cp -f -- "$doc" "$out" 2>/dev/null || exit 6
[ -s "$out" ]
