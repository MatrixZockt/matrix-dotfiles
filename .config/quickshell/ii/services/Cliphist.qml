pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    // property string cliphistBinary: FileUtils.trimFileProtocol(`${Directories.home}/.cargo/bin/stash`)
    property string cliphistBinary: "cliphist"
    property real pasteDelay: 0.05
    // The paste keystroke, for superpaste() -- which fires several in a row and
    // has no popup to wait for. A single paste goes through
    // pasteKeystrokeScript below instead; see paste().
    property string pressPasteCommand: "ydotool key -d 1 29:1 47:1 47:0 29:0"
    // The Ctrl+V that lands one entry, as a SCRIPT. It waits for the clipboard
    // popup's layer surface to be gone before sending the key: the popup holds
    // the keyboard exclusively while it is up, so a paste sent any earlier
    // lands in the popup's own search field instead of the window underneath.
    // See the script for the measurements behind the wait.
    readonly property string pasteKeystrokeScript: Quickshell.shellPath("scripts/clipboard/paste-keystroke.sh")
    property bool sloppySearch: Config.options?.search.sloppy ?? false
    property real scoreThreshold: 0.2
    property list<string> entries: []

    // ── One row per VALUE, however many times it was copied ─────────────
    // REQUESTED (2026-12-06): "the clipboard shows the same copied value when
    // copying multiple times but ... only shows the copied value once and
    // simply shows it at the top if it's just been recopied again." This
    // reverses the 2026-11-16 request that expanded a repeat into one row per
    // copy: three copies of a line filled the top of the list with three
    // identical rows and pushed everything else out of view.
    //
    // cliphist refuses to store a value that equals the newest entry, and a
    // repeat of the newest value is stored under a NEW id with the row it
    // replaces dropped (verified on this machine: three copies of one value,
    // ids 5950/5951/5952, one row left). So a recopy already arrives at the top
    // of the listing -- it just needs to be shown once, which is what the
    // dedupe below does.
    //
    // The count is still kept -- it is what the `rows` diagnostic reports, so a
    // "this value came back but the list says once" question can be answered
    // without guessing.
    //
    // Only the newest entry is counted: copy A, then B, then A again and A is a
    // fresh top entry at 1, which is right -- the store has one row of it.
    property string repeatText: ""
    property int repeatTimes: 1
    property string lastTopId: ""
    readonly property int repeatCap: 99

    // The list, with each VALUE appearing once, newest first.
    //
    // Dedupe is by the value, not by the row: every stored row is
    // `id<TAB>value`, so the same text copied twice is two DIFFERENT strings
    // and comparing whole entries would keep both. First occurrence wins, and
    // the listing is newest-first, so that is the copy that just went to the
    // top. `entries` stays the raw listing -- other code reads `entries[0]` as
    // "what is on the clipboard now".
    readonly property list<string> shownEntries: {
        const out = [];
        const seen = new Set();
        for (const e of root.entries) {
            const value = String(e).replace(/^\d+\t/, "");
            if (seen.has(value))
                continue;
            seen.add(value);
            out.push(e);
        }
        return out;
    }

    readonly property var preparedEntries: shownEntries.map(a => ({
        name: Fuzzy.prepare(`${a.replace(/^\s*\S+\s+/, "")}`),
        entry: a
    }))
    function fuzzyQuery(search: string): var {
        if (search.trim() === "") {
            return root.shownEntries;
        }
        if (root.sloppySearch) {
            // The deduped list for the same reason as the main view: scanning the
            // RAW store here would bring the repeated copies straight back as
            // search hits.
            const results = root.shownEntries.slice(0, 100).map(str => ({
                entry: str,
                score: Levendist.computeTextMatchScore(str.toLowerCase(), search.toLowerCase())
            })).filter(item => item.score > root.scoreThreshold)
                .sort((a, b) => b.score - a.score)
            return results
                .map(item => item.entry)
        }

        return Fuzzy.go(search, preparedEntries, {
            all: true,
            key: "name"
        }).map(r => {
            return r.obj.entry
        });
    }

    function entryIsImage(entry) {
        return !!(/^\d+\t\[\[.*binary data.*\d+x\d+.*\]\]$/.test(entry))
    }

    // cliphist stores whatever MIME the selection carried, and a FILE copied
    // with `wl-copy --type text/uri-list` arrives as a plain line starting
    // `file://`. That is not a text the popup offers to paste back, and the
    // thing that put it there (the recorder, after a stop) already says what
    // it saved -- its card is worth more than a second "Copied" flashing over
    // it half a second later (measured 2026-10-22: the save card was replaced
    // by this one before it could be read).
    function entryIsFileUri(entry) {
        return /^file:\/\//.test(String(entry ?? "").replace(/^\d+\t/, ""))
    }

    readonly property int previousEntryCount: readProc.buffer.length

    // One listing at a time.
    //
    // `cliphist list` streams, and this used to clear the line buffer and start
    // a second process on top of the first. The head lines of the NEW listing
    // were fine, but the tail of the OLD one kept appending to the same now-empty
    // buffer -- so buffer[0] became a line from deep in the list, i.e. an old
    // clipboard entry, and the toast announced it as the newest copy. That is how
    // a card for a just-copied screenshot came to carry an unrelated picture
    // (measured: announced id 4054, position 552 of 2000, while the store head
    // was the entry that had just been copied).
    //
    // A refresh asked for while one is running is remembered and run once when
    // the current one exits: the retry and delayed timers keep their timing,
    // they just stop cutting a listing in half.
    property bool refreshQueued: false

    function refresh() {
        if (readProc.running) {
            root.refreshQueued = true
            return
        }
        readProc.buffer = []
        readProc.running = true
    }

    function copy(entry) {
        root.noteShellCopy();
        if (root.cliphistBinary.includes("cliphist")) // Classic cliphist
            Quickshell.execDetached(["bash", "-c", `printf '%s' '${StringUtils.shellSingleQuoteEscape(entry)}' | ${root.cliphistBinary} decode | wl-copy`]);
        else { // Stash
            const entryNumber = entry.split("\t")[0];
            Quickshell.execDetached(["bash", "-c", `${root.cliphistBinary} decode ${entryNumber} | wl-copy`]);
        }
    }

    // An entry that has been decoded onto the clipboard and is waiting for the
    // popup to get out of the keyboard's way so its paste keystroke can be sent.
    property bool pendingPaste: false

    // Put the chosen entry back on the clipboard.
    //
    // NOTHING IS PASTED HERE, on purpose. The popup takes the keyboard
    // EXCLUSIVELY while it is open -- that is what makes the arrows and RETURN
    // work without a click first -- so a Ctrl+V sent at this moment goes to the
    // POPUP, not to the window the user is pasting into. That is the whole
    // reported bug: the paste landed in the popup's own search field (which is
    // where the stray text in its query came from), and retrying after the
    // popup happened to have closed worked often enough to read as "it pastes
    // on the twentieth try".
    //
    // So this only decodes. The keystroke is sent by sendPendingPaste(), once
    // the popup's surface is actually gone -- or, when no popup was up at all
    // (a paste asked for over IPC), by the fallback timer below. The script
    // itself re-checks that the surface is gone, so neither caller has to be
    // exactly right about the timing.
    function paste(entry) {
        root.noteShellCopy();
        if (root.cliphistBinary.includes("cliphist")) { // Classic cliphist
            Quickshell.execDetached(["bash", "-c", `printf '%s' '${StringUtils.shellSingleQuoteEscape(entry)}' | ${root.cliphistBinary} decode | wl-copy`]);
        } else { // Stash
            const entryNumber = entry.split("\t")[0];
            Quickshell.execDetached(["bash", "-c", `${root.cliphistBinary} decode ${entryNumber} | wl-copy`]);
        }
        root.pendingPaste = true;
    }

    // Remember WHICH window the popup was opened from, while it is still the
    // focused one. `input:follow_mouse = 1` on this desktop means the keyboard
    // does not go back to the window the popup came from when it closes -- it
    // goes to whatever window the pointer is over, and the paste lands there.
    // The script records the address here and focuses it again before typing.
    function rememberPasteTarget() {
        Quickshell.execDetached(["bash", root.pasteKeystrokeScript, "remember"]);
    }

    // Send the Ctrl+V for a paste() that has already been decided. Idempotent:
    // the popup's unmap and the fallback timer both call it and only the first
    // one does anything.
    function sendPendingPaste() {
        if (!root.pendingPaste)
            return;
        root.pendingPaste = false;
        Quickshell.execDetached(["bash", root.pasteKeystrokeScript]);
    }

    // The no-popup fallback. A paste asked for over IPC, or one whose popup
    // never mapped, would otherwise sit in pendingPaste for ever; the normal
    // path (the popup unmapping) has already cleared the flag by this point, so
    // this is a no-op then. Its interval is not the paste timing -- the script
    // owns that -- it only decides how soon the script is started.
    Timer {
        id: pendingPasteFallback
        interval: 300
        repeat: false
        running: root.pendingPaste
        onTriggered: root.sendPendingPaste()
    }

    function superpaste(count, isImage = false) {
        root.noteShellCopy();
        // Find entries
        const targetEntries = entries.filter(entry => {
            if (!isImage) return true;
            return entryIsImage(entry);
        }).slice(0, count)
        const pasteCommands = [...targetEntries].reverse().map(entry => `printf '%s' '${StringUtils.shellSingleQuoteEscape(entry)}' | ${root.cliphistBinary} decode | wl-copy && sleep ${root.pasteDelay} && ${root.pressPasteCommand}`)
        // Act
        Quickshell.execDetached(["bash", "-c", pasteCommands.join(` && sleep ${root.pasteDelay} && `)]);
    }

    // Deleting a row deletes every STORED ROW of that value.
    //
    // The list shows one row per value (see shownEntries), but the store can
    // still hold an older row of the same text under a different id -- a value
    // copied again after something else was clipped. Deleting only the visible
    // row left that older copy behind, and it surfaced as the same entry coming
    // back: "I deleted it and it is still there". Either all of them go or none
    // does.
    Process {
        id: deleteProc
        property string script: ""
        command: ["bash", "-c", script]
        function deleteEntry(entry) {
            const value = String(entry).replace(/^\d+\t/, "");
            let lines = root.entries.filter(e => String(e).replace(/^\d+\t/, "") === value);
            if (lines.length === 0)
                lines = [String(entry)];
            deleteProc.script = lines.map(line =>
                `printf '%s' '${StringUtils.shellSingleQuoteEscape(line)}' | ${root.cliphistBinary} delete`
            ).join("; ");
            deleteProc.running = true;
        }
        onExited: (exitCode, exitStatus) => {
            root.refresh();
        }
    }

    function deleteEntry(entry) {
        deleteProc.deleteEntry(entry);
    }

    Process {
        id: wipeProc
        command: [root.cliphistBinary, "wipe"]
        onExited: (exitCode, exitStatus) => {
            root.refresh();
        }
    }

    function wipe() {
        wipeProc.running = true;
    }

    // While this is in the future, clipboard changes are NOT announced. Dictation
    // is the reason: it sets the selection to paste a sentence and puts the old
    // text back a moment later, and two "Copied" cards for a sentence the user
    // never copied is noise on their screen. See dictate.sh (paste_text), which
    // asks for the window over IPC before it touches anything.
    property double quietUntil: 0
    function quiet(ms) {
        root.quietUntil = Date.now() + Math.max(0, Number(ms ?? 0));
    }

    // ── Noticing that something was copied ──────────────────────────────
    // NOT `Quickshell.clipboardText`, which is what this used to listen to. Under
    // Wayland a client only learns about the clipboard from a selection OFFER, and
    // offers follow focus -- a layer-shell background process like this shell never
    // has it, so that property simply sat still on this desktop and the toast had
    // no reason to ever look. Measured before replacing it: a copy produced no
    // signal here at all. `wl-paste --watch` is the standard answer -- one
    // long-lived process, one line per clipboard change, no focus, no polling --
    // and it was confirmed to fire on this compositor.
    // `wl-paste --watch <cmd>` hands the clipboard data to the command on its
    // STDIN and does not read it itself. A command that never reads -- the old
    // `echo changed` -- leaves the pipe full at 64 KB, so the transfer for that
    // copy never finishes and the watcher cannot report the next change: on
    // 2026-12-13 a 166 KB image on the clipboard stopped the "Copied" toast
    // from firing. Draining costs the bytes of one copy per change, straight
    // into the null device.
    //
    // Measured while chasing that: a stalled watcher does NOT block the source
    // for anyone else -- wl-copy still served a 480 KB image to a fresh reader
    // with the old watcher running. So this is a fix for the watcher, not for a
    // paste freezing in another app.
    Process {
        id: clipboardWatch
        // `timeout` bounds the drain: wl-paste can wait forever for a child whose
        // stdin never gets EOF (seen 2026-12-15, the watcher sat 65 min and no
        // copy toast fired again). With the bound the child exits at worst after
        // 2 s, `echo changed` still reports the copy, and the watcher wakes up.
        command: ["wl-paste", "--watch", "bash", "-c", "timeout 2 cat >/dev/null; echo changed"]
        running: true
        stdout: SplitParser {
            onRead: line => {
                // A change we caused ourselves (see quietUntil): the clipboard did
                // change, but there is nothing to tell the user about.
                if (Date.now() < root.quietUntil)
                    return;
                root.pendingChange = true
                root.pendingOwnCopy = root.shellCopied()
                root.toastRetries = 0
                delayedUpdateTimer.restart()
            }
        }
        onExited: (code, status) => {
            // A watcher that is gone leaves the toast silently missing until the
            // next reload, which reads as "the feature is broken" rather than "the
            // watcher stopped". 127 is "no such command": reviving a machine that
            // has no wl-clipboard every second would be a spawn loop.
            if (code !== 127)
                clipboardWatchRevive.restart()
        }
    }

    Timer {
        id: clipboardWatchRevive
        interval: 1000
        repeat: false
        onTriggered: clipboardWatch.running = true
    }

    // cliphist writes the entry to its store ASYNCHRONOUSLY -- measured on this
    // machine from 60 ms on a good copy to past 700 ms on a bad one -- while the
    // refresh that follows a change ran ~20 ms later, so it usually listed the
    // PREVIOUS store and the new entry was simply not in it yet. That is the second
    // reason the toast never appeared. So: ask again, shortly, until the newest
    // entry is one we have not announced. Bounded, and only while a change is
    // actually pending.
    Timer {
        id: toastRetryTimer
        interval: 150
        repeat: false
        onTriggered: root.refresh()
    }

    Timer {
        id: delayedUpdateTimer
        interval: Config.options.hacks.arbitraryRaceConditionDelay
        repeat: false
        onTriggered: {
            root.refresh()
        }
    }

    Process {
        id: readProc
        property list<string> buffer: []

        command: [root.cliphistBinary, "list"]

        stdout: SplitParser {
            onRead: (line) => {
                readProc.buffer.push(line)
            }
        }

        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                const previous = root.entries
                root.entries = readProc.buffer

                // The newest entry, which cliphist prints FIRST -- verified against
                // a live store, where the highest id is the first line. This used to
                // take the LAST line, so the toast was tracking the OLDEST entry,
                // which only changes when that entry is eventually evicted: a third
                // reason it looked like it never worked at all.
                //
                // Announcing a change is for copies made OUT THERE -- Ctrl+C in an
                // app, a context menu, a screenshot -- and not for the shell putting
                // an entry back on the clipboard itself, which would flash a card at
                // someone who is already looking at the popup that did it. Nor does
                // it appear while work-safety mode is hiding the clipboard.
                //
                // The guard here used to read `root.workSafety.clipboard.enable`,
                // and `workSafety` is not a property of this service at all -- it
                // lives in the config as `workSafety.enable.clipboard`, so the
                // access threw and took the toast down with it before it could
                // ever be shown.
                // The entry with the highest id, not simply the first line:
                // cliphist prints newest-first, and trusting that order is what
                // made an out-of-order buffer announce an old entry. Two lists
                // cannot interleave any more (see refreshQueued), and this makes
                // the answer independent of the order anyway.
                let newest = ""
                let newestId = -1
                for (const line of readProc.buffer) {
                    const id = parseInt(String(line).split("\t")[0], 10)
                    if (!isNaN(id) && id > newestId) {
                        newestId = id
                        newest = line
                    }
                }
                // ── Another copy of the value that is already newest ─────────
                // Same TEXT as the previous top, different ROW: that is cliphist
                // replacing the row it just stored with an identical one, i.e.
                // a copy the user made. The text test alone is not enough --
                // clipboard-plain.sh fires a second change event for a rich copy
                // that it rewrites, and that one stores nothing (its marker
                // guard skips the store), so it arrives with an UNCHANGED id and
                // must not be counted as a copy.
                //
                // `pendingChange` keeps plain refreshes (an IPC ask, the pin
                // list, an eviction) out of the count; the shell's own copies
                // are excluded the way the toast excludes them.
                const topText = String(newest).replace(/^\d+\t/, "")
                const topId = String(newestId)
                if (root.pendingChange
                    && !root.pendingOwnCopy
                    && Date.now() >= root.quietUntil
                    && newest !== ""
                    && topText === root.repeatText
                    && topId !== root.lastTopId) {
                    root.repeatTimes = Math.min(root.repeatCap, root.repeatTimes + 1)
                } else if (topText !== root.repeatText) {
                    root.repeatTimes = 1
                }
                root.repeatText = topText
                root.lastTopId = topId
                if (newest !== root.announcedTail) {
                    root.pendingChange = false
                    root.toastRetries = 0
                    const own = root.pendingOwnCopy
                    root.pendingOwnCopy = false
                    if (!root.primedTail) {
                        // First read after a reload. Whatever is already on the
                        // clipboard was copied before this shell was listening, and
                        // announcing it would be a card for a copy nobody just made.
                        root.primedTail = true
                        root.announcedTail = newest
                    } else {
                        root.announcedTail = newest
                        // The quiet window is checked HERE as well as in the
                        // watch handler, and that is not belt-and-braces: the
                        // image watcher in execs.lua calls
                        // `cliphistService update` itself the moment it has
                        // stored a picture, so an image copy reaches this
                        // refresh without ever passing the handler (reported
                        // 2026-11-15: a dictation flashed "Image copied" for
                        // the picture it put back on the clipboard, which the
                        // user had not copied at all).
                        if (newest !== ""
                            && !own
                            && Date.now() >= root.quietUntil
                            && !root.entryIsFileUri(newest)
                            && Config.options?.workSafety?.enable?.clipboard !== true) {
                            const isImage = root.entryIsImage(newest)
                            root.showCopyToast(isImage
                                ? Translation.tr("Image copied")
                                : Translation.tr("Copied"), isImage, newest)
                        }
                    }
                } else if (root.pendingChange && root.toastRetries < 8) {
                    root.toastRetries++
                    toastRetryTimer.restart()
                }
            } else {
                console.error("[Cliphist] Failed to refresh with code", exitCode, "and status", exitStatus)
            }
            if (root.refreshQueued) {
                root.refreshQueued = false
                root.refresh()
            }
        }
    }

    // ---- Clipboard pinning (shell-side store, since cliphist has no pin subcommand) ----
    // The pins live in a small JSON file, read/written through a FileView + JsonAdapter
    // so there is no shelling out and no dependency on nonexistent helper functions.
    //
    // Pins are stored by CONTENT (the entry text without cliphist's leading
    // "<id>\t" prefix), not by the full entry string: cliphist reassigns ids on
    // every new copy, so an id-based pin silently stopped matching -- and the
    // pinned entry vanished from the pinned view -- after the next copy.
    readonly property string pinStorePath: Directories.cache + "/cliphist-pinned.json"
    property list<string> pinnedContents: []
    // The label the toast shows: one short word, not the copied text. The card is
    // feedback that the copy LANDED, and a dump of what was copied turns a glance
    // into a read. `copyToastSeq` is how the toast learns that a SECOND copy
    // arrived while it was still up -- the label may be identical, so the text
    // cannot carry that.
    property string lastCopiedText: ""
    property bool copyToastVisible: false
    property int copyToastSeq: 0
    // Set by every path where the SHELL puts something on the clipboard; see
    // shellCopied(). A window rather than a flag, because the refresh that notices
    // the change is asynchronous -- a flag would have to be cleared by the very
    // detection it exists to suppress.
    property real shellCopyUntil: 0
    // The newest entry the toast has already spoken for, and whether the first
    // read after a reload has happened yet. Compared as the WHOLE line, because
    // cliphist's id is part of it: copying the same text again gets a new id and
    // is still a copy worth a card. Declared here rather than inferred from the
    // list length, which cannot tell "one new entry" from "cliphist has not
    // written it yet" -- see the retry in readProc.onExited.
    property string announcedTail: ""
    property bool primedTail: false
    property bool pendingChange: false
    property int toastRetries: 0
    // Whether the change now being tracked is the shell's OWN copy (a paste from
    // the popup, a superpaste). Decided when the change is NOTICED, not when it is
    // announced: cliphist's write is asynchronous and the retry can push the
    // announcement past the suppression window, which would flash a "Copied" card
    // at someone who just pasted from the popup that did it.
    property bool pendingOwnCopy: false

    function noteShellCopy() {
        root.shellCopyUntil = Date.now() + 800
    }

    function shellCopied(): bool {
        return Date.now() < root.shellCopyUntil
    }

    // The entry text without the numeric id cliphist prefixes.
    function entryContent(entry) {
        return entry.replace(/^\d+\t/, "");
    }

    FileView {
        id: pinsFileView
        path: root.pinStorePath
        watchChanges: true
        onLoaded: root.pinnedContents = pinStoreAdapter.pinned ?? []
        onLoadFailed: error => {
            root.pinnedContents = [];
            // First run: create an empty store so writes have somewhere to go.
            if (error == FileViewError.FileNotFound) {
                pinStoreAdapter.pinned = [];
                pinsFileView.writeAdapter();
            }
        }
        adapter: JsonAdapter {
            id: pinStoreAdapter
            property list<string> pinned: []
        }
    }

    function loadPinned() {
        pinsFileView.reload();
    }
    function clearPinned() {
        root.pinnedContents = [];
        pinStoreAdapter.pinned = [];
        pinsFileView.writeAdapter();
    }
    function isPinned(entry) {
        return root.pinnedContents.indexOf(entryContent(entry)) !== -1;
    }
    function togglePin(entry) {
        const content = entryContent(entry);
        if (root.isPinned(entry)) {
            root.pinnedContents = root.pinnedContents.filter(c => c !== content);
        } else {
            root.pinnedContents = root.pinnedContents.concat([content]);
        }
        pinStoreAdapter.pinned = root.pinnedContents;
        pinsFileView.writeAdapter();
    }
    function pinnedEntriesWithPinnedFirst() {
        const pins = [];
        const rest = [];
        // shownEntries, not entries: the list is one row per COPY (see
        // repeatTimes), and pinning a row pins the value, so all of its
        // repeats follow it into the pinned section.
        for (let i = 0; i < root.shownEntries.length; i++) {
            if (root.isPinned(root.shownEntries[i])) pins.push(root.shownEntries[i]);
            else rest.push(root.shownEntries[i]);
        }
        return pins.concat(rest);
    }

    // Decode an image entry to a temp file and return its path (or null).
    function imagePreviewPath(entry) {
        if (!root.entryIsImage(entry)) return null;
        const entryNumber = entry.split("\t")[0];
        const out = Directories.cliphistDecode + "/" + entryNumber + ".png";
        Quickshell.execDetached(["bash", "-c", `${root.cliphistBinary} decode ${entryNumber} > '${out.replace(/'/g, "'\"'\"'")}`]);
        return out;
    }

    // ── Image previews for the popup (2026-10-28) ─────────────────────���────
    //
    // The popup shows a SNAPSHOT of a copied image instead of the word
    // "(image)", which means a PNG per entry on disk. Decoding is done in ONE
    // batch, once, when the popup opens:
    //
    //   * a decode per row per binding re-evaluation is what the old
    //     `imagePreviewPath` did -- it ran `cliphist decode` from inside a
    //     binding, so a re-render started the work again, and the Image had
    //     its source before the file existed and never retried.
    //   * `imageDecodeGeneration` is the signal that the batch has LANDED.
    //     Rows bind their Image source to it (see ClipboardListWindow), so the
    //     picture appears when the files exist instead of racing them.
    //
    // The files live in Directories.cliphistDecode, the same cache directory
    // the shell empties at start.
    property int imageDecodeGeneration: 0

    function imagePreviewFile(entry) {
        const id = String(entry ?? "").split("\t")[0];
        if (id.length === 0) return "";
        return Directories.cliphistDecode + "/" + id + ".png";
    }

    Process {
        id: imageDecodeProc
        property string script: ""
        command: ["bash", "-c", script]
        // The generation bump re-runs every row's Image binding: that is how a
        // preview shows up after the decode rather than staying on its
        // fallback. The queue is flushed here too, so a row that asked while a
        // batch was running is served next instead of waiting for another open.
        onExited: {
            root.imageDecodeGeneration += 1;
            Qt.callLater(root.flushImagePreviewQueue);
        }
    }

    // ── Previews for rows that scroll on screen ───────────────────────────
    //
    // The popup lists the WHOLE history now, and one batch over all of it would
    // decode every image ever copied. So a row asks for its own snapshot when
    // the list creates it, and this serves those requests a few at a time: one
    // cliphist process, small batches, and nothing is asked for twice.
    property var queuedImagePreviews: []

    function ensureImagePreview(entry) {
        if (!root.entryIsImage(entry))
            return;
        const file = root.imagePreviewFile(entry);
        if (file.length === 0)
            return;
        // No existence check here: the batch itself only decodes files that are
        // missing or empty (`[ -s … ] ||`), so asking twice costs one skipped
        // line and never a second decode.
        if (root.queuedImagePreviews.indexOf(entry) !== -1)
            return;
        root.queuedImagePreviews.push(entry);
        root.flushImagePreviewQueue();
    }

    function flushImagePreviewQueue() {
        if (imageDecodeProc.running || root.queuedImagePreviews.length === 0)
            return;
        const batch = root.queuedImagePreviews.slice(0, 12);
        root.queuedImagePreviews = root.queuedImagePreviews.slice(batch.length);
        root.decodeImagePreviews(batch);
    }

    function decodeImagePreviews(entries) {
        if (imageDecodeProc.running) return;
        const list = (entries ?? []).filter(e => root.entryIsImage(e));
        if (list.length === 0) return;
        const cmds = [`mkdir -p '${Directories.cliphistDecode}'`];
        for (let i = 0; i < list.length; i++) {
            const file = root.imagePreviewFile(list[i]);
            if (file.length === 0) continue;
            const id = String(list[i]).split("\t")[0];
            const quoted = file.replace(/'/g, "'\"'\"'");
            // Already decoded (a previous open of this shell session): leave
            // it alone. Only missing or empty files are decoded -- an empty one
            // is a decode that failed, and retrying it is the only way it can
            // ever recover.
            cmds.push(`[ -s '${quoted}' ] || ${root.cliphistBinary} decode ${id} > '${quoted}' 2>/dev/null`);
        }
        imageDecodeProc.script = cmds.join("; ");
        imageDecodeProc.running = true;
    }

    // Surface the brief "copied" feedback.
    //
    // It is the desktop's top-right signal card, and deliberately NOT a
    // notification: a bare glyph plus one word, sized to the word, with a
    // countdown hairline and nothing else. A copy is a one-word glance, not a
    // message to read, answer or keep -- so it never enters the notification
    // list, its history or its sound. GlobalStates.showSignalToast owns the
    // label, glyph and clock; SignalToast.qml draws it.
    //
    // 1200ms: the toast's tuned hold. Tightened from 1500 (2026-10-19, "it
    // should disappear slightly faster"): the card is a confirmation, not a
    // message, and 1.2s is long enough to see it land and read the one word
    // without it becoming something to wait out.
    //
    // `isImage` chooses the GLYPH, not a translated label: "Image copied" and
    // "Copied" are strings, and guessing the kind from them is how a localized
    // label ends up wearing the wrong icon.
    //
    // The direct call also removes the round trip through gdbus that the
    // notification version needed -- the card is feedback, and it should not
    // arrive a fifth of a second after the thing it confirms.
    // ── The picture on the copy card ─────────────────────────────────────
    // A copied image gets more than a word: the card shows the picture itself,
    // carries a download button, and holds long enough to be used. Decoding is a
    // separate, asynchronous `cliphist decode` — the card must point at a file
    // that exists, or the thumbnail would be a broken image and the save button
    // would have nothing to copy — so the label waits here for the decode to
    // land, then the card is raised once, complete.
    property string toastImageLabel: ""
    // Long enough to notice, aim at and click the download. Text copies keep
    // their 1.2 s glance.
    readonly property int copyToastImageMs: 4000

    Process {
        id: toastImageProc
        property string entry: ""
        property string dest: ""
        command: ["bash", "-c",
            `mkdir -p '${Directories.cliphistDecode}' && `
            + `${root.cliphistBinary} decode ${String(toastImageProc.entry ?? "").split("\t")[0]} > '${StringUtils.shellSingleQuoteEscape(toastImageProc.dest)}'`]
        onExited: (exitCode, exitStatus) => {
            const label = root.toastImageLabel;
            root.toastImageLabel = "";
            if (exitCode !== 0) {
                // Still confirm the copy: the picture is on the clipboard even if
                // the card could not draw it, and a silent copy reads as a broken
                // shortcut.
                console.warn("[Cliphist] image decode for the copy card failed:", exitCode, exitStatus);
                GlobalStates.showSignalToast(label, "image", 1200);
                return;
            }
            // The card is the WHOLE notice for a picture. It used to be copied
            // into the notification panel as well, so a missed save could be
            // recovered from there -- and that row then sat in the panel until
            // it expired, which read as a notification about copying at all
            // (asked for 2026-11-26: "when i copy an image i want it gone"). The
            // card already holds for four seconds and carries its own download
            // button, so nothing is lost by leaving the panel out of it; a
            // RECORDING still gets a notice there (see QuickRecord.qml).
            GlobalStates.showSignalToast(label, "image", root.copyToastImageMs, toastImageProc.dest);
        }
    }

    function showCopyToast(text, isImage, entry) {
        root.lastCopiedText = text;
        root.copyToastVisible = true;
        root.copyToastSeq++;
        const summary = (text ?? "").trim();
        if (isImage) {
            const id = String(entry ?? "").split("\t")[0];
            if (id.length > 0) {
                root.toastImageLabel = summary.length > 0 ? summary : Translation.tr("Image copied");
                toastImageProc.dest = `${Directories.cliphistDecode}/toast-${id}-${root.copyToastSeq}.png`;
                toastImageProc.entry = String(entry);
                toastImageProc.running = true;
                print(`[cliphist] copy toast: ${text} (seq ${root.copyToastSeq}, picture ${id})`);
                return;
            }
        }
        // Told straight to the top-right card instead of through the
        // notification daemon. The notification route cost a DBus round trip
        // and a GVariant quoted by hand in QML (which broke on this parser
        // once), only for the card to be stripped back down to a glyph and a
        // label -- and it could never be anything but the full notification
        // width. GlobalStates owns the label, the glyph and the clock;
        // SignalToast.qml draws it at the size the word needs.
        GlobalStates.showSignalToast(
            summary.length > 0 ? summary : Translation.tr("Copied"),
            isImage ? "image" : "content_copy",
            1200);
        // Printed because this is the one part of the feedback a terminal cannot see:
        // whether the copy was NOTICED at all is otherwise indistinguishable from a
        // card that was noticed and failed to draw.
        print(`[cliphist] copy toast: ${text} (seq ${root.copyToastSeq})`);
    }

    Component.onCompleted: {
        root.loadPinned();
        // Load the history NOW: without this the list fills only on the next
        // clipboard change, so the popup opened EMPTY after every shell restart
        // -- which read as "the clipboard is broken" when it just had not been
        // given a reason to read the store yet.
        root.refresh();
    }

    IpcHandler {
        target: "cliphistService"

        function update(): void {
            root.refresh()
        }
        // "a copy is happening, do not announce the next change(s)": called by
        // the dictation script around its own clipboard write.
        // How many rows the list is offering, and why: stored entries vs rows.
        // One line, for a "why is the same value listed once" question (and for
        // the check that it is).
        function rows(): string {
            return `entries=${root.entries.length} rows=${root.shownEntries.length} topCopies=${root.repeatTimes}`;
        }
        function quietFor(ms: string): void {
            root.quiet(ms)
        }
    }
}
