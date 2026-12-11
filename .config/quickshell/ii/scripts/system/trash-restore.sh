#!/usr/bin/env bash
# Pull files back out of the trash -- the undo behind Files' "Rewind".
#
#   trash-restore.sh < original paths, one per line, on stdin
#
# Prints one line per path, and the caller reads these:
#   RESTORED <p>   moved back to where it was, trash entry removed
#   TAKEN <p>      something else has that name now; nothing was overwritten
#   MISSING <p>    no trashed copy of it -- the trash was emptied, or it never
#                  went to the trash at all
#   FAILED <p>     the move itself failed
#
# `gio trash --restore` is the documented way and it does not work in this
# session: it resolves trash:/// through GVfs, and nothing here runs gvfsd-trash
# (verified on glib 2.90.1 -- every restore answers "Operation not supported",
# and `gio trash --list` prints nothing at all). What the freedesktop trash spec
# defines is a directory pair under $XDG_DATA_HOME, and that is enough to write
# the restore with:
#
#   Trash/info/<name>.trashinfo   ->  Path=<original location>
#   Trash/files/<name>            ->  the data itself
#
# Two details that are each a bug if missed:
#
#   * Path= is PERCENT-ENCODED. "with space & ü.txt" is written as
#     "with%20space%20%26%20%C3%BC.txt", so a raw string compare never matches a
#     name with a space in it -- and that is most names. The decoding is done by
#     Python's urllib rather than by a bash escape trick, because the trick also
#     eats literal backslashes.
#   * a name that is already in the trash gets a counter INSERTED before the
#     extension ("f.txt" -> "f.2.txt", info file "f.2.txt.trashinfo"). So the
#     data entry is looked up by the INFO file's name, never by the name being
#     restored: guessing the basename finds the wrong copy, or none at all.
#
# A path trashed more than once: the NEWEST entry wins. That is the delete the
# person just made, which is the one they are asking to take back.
set -u

data=${XDG_DATA_HOME:-$HOME/.local/share}
info=$data/Trash/info
files=$data/Trash/files

# No trash at all is not an error: every path is simply MISSING, which is the
# honest answer, and the caller says it once.
map=""
if [ -d "$info" ]; then
    map=$(python3 - "$info" <<'PY'
import os, sys, urllib.parse

info = sys.argv[1]
rows = []
for name in os.listdir(info):
    if not name.endswith(".trashinfo"):
        continue
    full = os.path.join(info, name)
    try:
        with open(full, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if line.startswith("Path="):
                    rows.append((os.stat(full).st_mtime,
                                 urllib.parse.unquote(line[5:].rstrip("\n")),
                                 name[:-len(".trashinfo")]))
                    break
    except OSError:
        pass

# Oldest first, so a later line for the same path overwrites an earlier one and
# the newest trashed copy is the one that survives into the map.
for _, path, entry in sorted(rows):
    sys.stdout.write(path + "\t" + entry + "\n")
PY
)
fi

while IFS= read -r p; do
    [ -z "$p" ] && continue
    # The LAST name for this path -- see the sort above.
    entry=$(printf '%s\n' "$map" \
        | awk -F'\t' -v want="$p" '$1 == want { keep = $2 } END { if (keep != "") print keep }')
    if [ -z "$entry" ]; then
        printf 'MISSING %s\n' "$p"
        continue
    fi
    src="$files/$entry"
    if [ ! -e "$src" ] && [ ! -L "$src" ]; then
        printf 'MISSING %s\n' "$p"
        continue
    fi
    # Never overwrite. A rewind puts something back; it must not destroy
    # whatever took the name while the file was gone.
    if [ -e "$p" ] || [ -L "$p" ]; then
        printf 'TAKEN %s\n' "$p"
        continue
    fi
    # The folder it came out of can be gone too. Recreating it is what Explorer
    # does, and failing here would strand the file in the trash.
    mkdir -p -- "$(dirname "$p")" 2>/dev/null
    if mv -- "$src" "$p" 2>/dev/null; then
        rm -f -- "$info/$entry.trashinfo"
        printf 'RESTORED %s\n' "$p"
    else
        printf 'FAILED %s\n' "$p"
    fi
done
