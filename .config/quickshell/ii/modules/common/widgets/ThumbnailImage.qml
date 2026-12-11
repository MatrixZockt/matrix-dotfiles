import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

/**
 * Thumbnail image. Generates to the right place at the right size, and
 * KEEPS it generated: the cache is watched, so a missing thumbnail is
 * created on demand and a newly created one appears without a reload.
 * See Freedesktop's spec: https://specifications.freedesktop.org/thumbnail-spec/thumbnail-spec-latest.html
 *
 * WHY NOT onSourceSizeChanged: generation used to trigger only when
 * `sourceSize` changed -- but sourceSize only changes when an image has
 * LOADED, and with the thumbnail missing nothing ever loads. A deadlock:
 * no thumbnail -> no load -> no trigger -> no thumbnail, forever. That is
 * why the whole ~/.cache/thumbnails tree was empty and every wallpaper
 * card showed its fallback instead of a preview. The trigger is now the
 * FILE's existence (a watched FileView), which cannot deadlock: missing
 * file -> generate -> watcher sees it appear -> image reloads.
 */
StyledImage {
    id: root

    property bool generateThumbnail: true
    // ── A file on a network mount ────────────────────────────────────────
    //
    // Generation is a DOWNLOAD here: the decoder reads the original through
    // rclone (Drive) or MTP (a phone), not a block that is already on disk.
    // So a remote thumbnail costs a slot in ThumbnailQueue before it forks,
    // which is what keeps a folder of 40 photos from firing 40 downloads at
    // the mount and freezing the listing behind them. Everything downstream --
    // the cache, the size buckets, the watcher, the latch -- is unchanged: a
    // picture fetched once is served from ~/.cache/thumbnails for ever after.
    property bool remoteSource: false
    // Whether this render is the EXPENSIVE kind: a PDF page (Poppler seeking
    // through the document) or an office document (a zip read for its text),
    // as opposed to a picture or a couple of KB of plain text. The caller has
    // the row and therefore the format, so it says which; this only decides
    // which of ThumbnailQueue's lanes the job waits in. Heavy jobs run one at
    // a time, beside -- not instead of -- the two picture slots.
    property bool remoteHeavy: false
    // ...but a selected file is not one of forty: the pane is a direct request
    // (the person is looking at THAT file right now), so it skips the queue
    // rather than waiting behind a wall of tiles. Still niced, still cached.
    property bool remoteImmediate: false
    // A video is not decoded, it is SAMPLED: one still pulled out of the clip
    // one second in, which is what a film-strip icon was standing in for. A
    // flag rather than an extension list in here -- the caller already has the
    // model row and knows what it is looking at, and a second copy of the list
    // is a second place to forget a format.
    property bool videoFrame: false
    // ── First PAGE instead of pixels ─────────────────────────────────────
    //
    // A PDF and a document have no decoder that yields pixels here: Poppler
    // reads a PDF, and a .docx has to be drawn from its text (there is no
    // LibreOffice on this machine). Both go through
    // scripts/system/file-thumbnail.sh, which writes the same PNG into the same
    // cache, so everything downstream -- the size buckets, the watcher, the
    // failure latch, the fallback -- behaves exactly as it does for a photo.
    //
    // Two flags rather than one because the two are different questions: a PDF's
    // page is rendered as it looks, a document's is laid out from what it says.
    property bool pdfPage: false
    property bool docPage: false
    // A Google Doc: a document that has NO bytes on the mount (rclone reports
    // its size as -1, which a FUSE mount shows as 0, so the mounted path reads
    // empty). Its page has to be fetched as an export first -- tens of seconds
    // of server-side conversion -- so the caller only turns it on for the file
    // the person picked, and the rendered page is then cached like any other.
    property bool cloudDoc: false
    // Public state for a host that wants to keep its own icon on screen while
    // the picture is on its way (a cloud export can take a while).
    readonly property bool busy: root._generating
    readonly property bool hasPicture: root._everDecoded || status === Image.Ready
    required property string sourcePath
    property string thumbnailSizeName: Images.thumbnailSizeNameForDimensions(sourceSize.width, sourceSize.height)
    property string thumbnailPath: {
        // A string property must never be handed `undefined`: an empty source
        // (a placeholder tile, a not-yet-set path) would otherwise log a
        // binding warning on every instantiation.
        if (sourcePath.length == 0) return "";
        const resolvedUrlWithoutFileProtocol = FileUtils.trimFileProtocol(`${Qt.resolvedUrl(sourcePath)}`);
        const encodedUrlWithoutFileProtocol = resolvedUrlWithoutFileProtocol.split("/").map(part => encodeURIComponent(part)).join("/");
        const md5Hash = Qt.md5(`file://${encodedUrlWithoutFileProtocol}`);
        return `${Directories.genericCache}/thumbnails/${thumbnailSizeName}/${md5Hash}.png`;
    }
    source: root._effectivePath

    // ── Deferred source: the binding-loop breaker ────────────────────────
    // `source` must not depend on `thumbnailPath` in the SAME evaluation:
    // thumbnailSizeName reads sourceSize, which comes from the LOADED image,
    // which comes from source -- a cycle Qt warns about on every load. The
    // one-frame bounce turns the cycle into a converging sequence (each hop
    // a fresh event): name → path → load → size → (maybe) a bigger name →
    // settle. Same final behaviour, no warnings.
    property string _effectivePath: ""
    Timer {
        id: sourceBounce
        interval: 10
        onTriggered: {
            // Once generation has given up, the thumbnail is a dead end --
            // point at the original instead of re-requesting a file that is
            // never going to appear.
            if (root._failed) root.fallBackToSource();
            else root._effectivePath = root.thumbnailPath;
        }
    }
    // Second bounce so the fallback happens AFTER the bounce above cleared
    // _effectivePath, rather than being immediately overwritten by it.
    Timer {
        id: sourceFallback
        interval: 30
        onTriggered: root.fallBackToSource()
    }
    Component.onCompleted: root._effectivePath = root.thumbnailPath

    asynchronous: true
    smooth: true
    mipmap: false

    // Visible once EITHER the thumbnail or the original has decoded. The old
    // `status === Image.Ready` check was already true for the fallback, so
    // the only change is that an image which can never decode now resolves to
    // Error rather than spinning -- and the host can use `undecodable`.
    //
    // LATCHED, and that is the fix for "the wallpapers go invisible when I
    // rotate the carousel".
    //
    // `status` is not monotonic. Every re-point of `source` in this file --
    // the generator's `_effectivePath = ""` bounce, the watcher's
    // `onFileChanged` bounce, `onThumbnailPathChanged` -- drives it straight
    // back through Null/Loading, so a raw `status === Ready` test drops the
    // opacity to 0 in the middle of a refresh that was always going to
    // succeed. In the carousel that is the visible symptom: rotating brings
    // a card into `loadSides`, its Loader builds a fresh ThumbnailImage, and
    // while that one re-decodes the card is fully transparent. On a fast
    // rotation the decode never finishes before the next card is asked for,
    // so the cards read as blank or vanishing rather than as loading.
    //
    // Once this widget HAS decoded, it stays visible: a re-decode of the
    // same widget is a refresh of an image the user is already looking at,
    // and Qt keeps painting the previous frame until the new one is ready.
    // Fading out on every refresh is what made it read as "disappearing".
    // The gate still holds for the case it exists for -- an image that has
    // NEVER decoded stays hidden instead of flashing an empty box.
    opacity: (status === Image.Ready || _everDecoded) ? 1 : 0
    property bool _everDecoded: false
    Behavior on opacity {
        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
    }

    // ── Existence watch: the generation trigger that cannot deadlock ──────
    // `path` is "" while sourcePath is empty; the handlers no-op then.
    FileView {
        id: thumbWatch
        path: root.thumbnailPath
        watchChanges: true
        onLoaded: root.ensureThumbnail()
        onLoadFailed: root.ensureThumbnail()   // the interesting case: absent
        onFileChanged: {
            // The generator finished: blank the source and bounce so the
            // Image re-reads the now-existing file and fades in.
            root._effectivePath = "";
            sourceBounce.restart();
        }
    }

    property bool _generating: false
    // True while this widget owns one of ThumbnailQueue's slots, and which
    // lane it took -- a heavy job must not give back a picture slot.
    property bool _remoteSlot: false
    property bool _remoteSlotHeavy: false
    // A tile scrolled out of view is destroyed mid-generation: the process
    // goes with it, so onExited may never run and the slot would leak until
    // the mount had no slots left. Destruction is the one guarantee.
    //
    // `_destructing` is not tidiness. A slot hand-back is announced, and the
    // announcement can reach this widget while it is being torn down -- still
    // connected to its watcher and to ThumbnailQueue for the rest of the turn.
    // Without the flag it answered its own release by taking the slot straight
    // back and starting a process on an object about to stop existing: one
    // leaked picture slot per rebuilt row, and (worse) the heavy lane -- a
    // single slot -- held for ever by a dead tile, which is why a folder of
    // PDFs rendered none of them.
    property bool _destructing: false
    function releaseRemoteSlot() {
        if (!root._remoteSlot) return;
        // THE LANE IS CAPTURED AND THE FLAGS ARE CLEARED *BEFORE* THE RELEASE.
        //
        // Two reasons, and the first one is a real bug that was measured.
        //
        // 1. Clearing afterwards let a re-take be clobbered. release() used to
        //    emit slotFreed synchronously, and a widget that was told "not yet"
        //    answers that in the same call stack -- including this one, whose
        //    watcher may not have seen the new thumbnail yet. It would take the
        //    slot back inside release(), and the line below would then wipe the
        //    lane it had just recorded: a HEAVY slot held while marked as a
        //    picture one. Its next exit gave back a picture slot it never took,
        //    leaking the heavy lane (of one) for the rest of the session -- the
        //    "folder of PDFs renders one page and stops" symptom. The queue now
        //    announces on the next turn (ThumbnailQueue.announceFreed), which
        //    removes that re-entry as well; this order is what makes the
        //    hand-back describe the slot that actually exists either way.
        //
        // 2. release() reads the lane BEFORE it emits, so it can only be told
        //    which lane to free while that lane is still the one we hold.
        const wasHeavy = root._remoteSlotHeavy;
        root._remoteSlot = false;
        root._remoteSlotHeavy = false;
        ThumbnailQueue.release(wasHeavy);
    }
    Component.onDestruction: {
        root._destructing = true;
        root.releaseRemoteSlot();
    }
    // Told when some other widget finished, so a remote thumbnail that was
    // refused a slot gets its next chance without a polling timer.
    Connections {
        target: ThumbnailQueue
        enabled: root.remoteSource && !root._destructing
        function onSlotFreed() { root.ensureThumbnail(); }
    }
    // ── The failure latch ──────────────────────────────────────────────
    // WHY THIS EXISTS
    //
    // Every trigger below re-arms on "the image failed to load": onStatusChanged
    // sees Error -> ensureThumbnail(); the process finishes -> onExited re-points
    // the source; the image fails again -> onStatusChanged fires again. With a
    // file magick CANNOT decode that loop never terminates.
    //
    // It is not hypothetical. ~/Pictures/Wallpapers/
    // dabi-digital-render-3840x2160-16702.png is 1.4 GB of gzip data that
    // merely has a .png name (magic 1f8b), so magick fails with "improper
    // image header" every single time. Measured with the shell running: 2-3
    // magick processes alive at all times, permanently, from a file that can
    // never succeed. Every tile and every carousel card showing that one file
    // kept a decoder churning on a gigabyte-scale blob forever.
    //
    // So the loop now has a counter AND a latch:
    //   * `_attempts` bounds the retries -- two tries is enough to cover a
    //     transient failure (thumbnails dir removed mid-run, disk full at the
    //     wrong moment) without ever reaching "forever".
    //   * `_failed` latches once the generator has run and still produced
    //     nothing, which is the answer for "this file is not a readable image".
    //     After that the widget stops spawning processes and stops asking.
    property int _attempts: 0
    property bool _failed: false
    // Public: a host can show its own icon when no preview is possible,
    // rather than leaving the user looking at an empty tile.
    readonly property bool undecodable: root._failed && status === Image.Error

    function ensureThumbnail() {
        if (root._destructing) return;   // its slot was just handed back
        if (!root.generateThumbnail) return;
        if (root.thumbnailPath.length === 0 || root.sourcePath.length === 0) return;
        if (root._generating) return;
        if (root._failed) return;                       // the latch: no more
        if (root._attempts >= 2) return;                // the bound
        // Only generate when actually absent: a load failure of an EXISTING
        // thumbnail (corrupt file) should also regenerate, which the
        // watcher's loadFailed covers -- so no size/mtime subtleties here.
        if (thumbWatch.loaded && thumbWatch.text().length > 0) return;
        // A remote file also costs a slot: refused here means "wait", and
        // ThumbnailQueue.slotFreed calls this function again.
        if (root.remoteSource && !root.remoteImmediate && !root._remoteSlot) {
            if (!ThumbnailQueue.acquire(root.remoteHeavy))
                return;
            root._remoteSlot = true;
            root._remoteSlotHeavy = root.remoteHeavy === true;
        }
        root._attempts += 1;
        root._generating = true;
        thumbnailGeneration.running = true;
    }

    // Point at the original file instead of the thumbnail. magick lacking a
    // decoder does NOT mean Qt lacks one: Qt's own image plugins cover
    // formats (and policy-blocked cases) that ImageMagick refuses, so the
    // full-size original is a genuinely better second chance than a blank.
    function fallBackToSource() {
        // NOT on a network file: the "second chance" here is Qt decoding the
        // ORIGINAL, which on rclone means pulling the whole file -- a 40 MP
        // photo downloaded in full to fill 300 px. No thumbnail there is the
        // honest answer, and the host already draws its icon for it.
        if (root.remoteSource) return;
        const direct = FileUtils.trimFileProtocol(root.sourcePath);
        if (direct.length === 0) return;
        root._effectivePath = direct;
    }

    // ONE handler for the path change: the watcher reloads, and the source
    // bounce schedules the re-point. (Two separate onThumbnailPathChanged
    // blocks are a "property value set multiple times" parse error -- the
    // crash-loop class.)
    //
    // THE SIZE CORRECTION. `thumbnailSizeName` is derived from `sourceSize`,
    // which StyledImage computes from `width`/`height`. A Loader sizes the item
    // it builds, but that size lands AFTER Component.onCompleted has already
    // read `thumbnailPath` -- so a card constructed at 0x0 asks magick for a
    // 0x0 bucket ("normal"), spends its whole attempt budget there, and never
    // corrects itself, because nothing was watching width/height. That is a
    // second way a rotated-to card could end up with no visible picture.
    //
    // Re-asking on a size change closes it: when the real size arrives the
    // bucket name changes, this fires, the watcher reloads, and the image
    // points at the correctly-sized thumbnail. Guarded on the latch and the
    // budget exactly like every other trigger, so a file that can never be
    // decoded still stops asking.
    function correctSizeAndRetry() {
        // Only while still hunting: once something is showing, or once the
        // file has been given up on, a size change is not worth another fork.
        if (root._failed || root._everDecoded || root._generating)
            return;
        if (root.width <= 0 || root.height <= 0)
            return;
        thumbWatch.reload();
        sourceBounce.restart();
    }
    // A deferred request: a cloud document's page is only asked for when the
    // person selects that file, which the host signals by turning generation on.
    onGenerateThumbnailChanged: {
        if (root.generateThumbnail)
            root.ensureThumbnail();
    }
    onWidthChanged: root.correctSizeAndRetry()
    onHeightChanged: root.correctSizeAndRetry()
    onThumbnailPathChanged: {
        thumbWatch.reload();
        sourceBounce.restart();
    }
    onStatusChanged: {
        // Latch the visibility on the FIRST successful decode; see `opacity`.
        if (status === Image.Ready)
            root._everDecoded = true;
        // A failed load with a supposedly-present thumbnail means the cache
        // file is stale/corrupt: regenerate once. Guarded on the latch, or a
        // file that can never be decoded regenerates forever.
        if (status === Image.Error && thumbnailPath.length > 0
            && !root._failed)
            root.ensureThumbnail();
    }

    // A different FILE is a different question: clear the latch so it gets
    // its own budget. Without this, one undecodable image in a folder would
    // stop every later image in the same view from generating.
    onSourcePathChanged: {
        root._attempts = 0;
        root._failed = false;
    }

    // Single-quote a path for bash. The old interpolation used none, so a file
    // called "mom's clip.mp4" closed the quote and the fork died on bash's
    // syntax error -- and an apostrophe is exactly the kind of name a video
    // gets. `'\''` is the standard way to put a quote inside quotes.
    function _shq(p) {
        return "'" + String(p).replace(/'/g, "'\\''") + "'";
    }

    Process {
        id: thumbnailGeneration
        command: {
            const maxSize = Images.thumbnailSizes[root.thumbnailSizeName];
            const outFile = FileUtils.trimFileProtocol(root.thumbnailPath);
            const out = root._shq(outFile);
            // Written BESIDE the cache entry and renamed into place. A decoder
            // that is killed mid-write -- the tile scrolled away, the selection
            // moved on -- used to leave a truncated PNG at the cache path, which
            // then decodes as "Unable to read image data" for ever, because the
            // file exists and nothing asks for it again. Through a rename, a
            // cache path holds a COMPLETE picture or nothing. `$$` (not inside
            // _shq's single quotes) is this bash's own pid, so two widgets
            // writing the same bucket cannot share a scratch file. The scratch
            // name KEEPS the .png ending -- ffmpeg picks its muxer from the
            // extension, and "foo.png.part.1234" is a format it cannot write.
            const part = root._shq(outFile.replace(/\.png$/, "") + ".part.")
                + "$$" + root._shq(".png");
            const dir = root._shq(outFile.split("/").slice(0, -1).join("/"));
            const src = root._shq(FileUtils.trimFileProtocol(root.sourcePath));
            // A remote decode waits behind two others; when it does run, it
            // runs at the bottom of the scheduler so the shell and the rclone
            // mount stay ahead of it. `nice` is coreutils, so it is always
            // there (no `ionice`-style presence check needed).
            const nice = root.remoteSource ? "nice -n 19 " : "";
            // A network read can HANG (rclone asking Google about a file that
            // is not really a file, a mount that stopped answering). The shell
            // has fetch timeouts of its own, but a decoder that never exits
            // holds its ThumbnailQueue slot -- and the heavy lane has exactly
            // one, so a single stuck document would stop every other page in
            // the folder from being drawn. 60 s is far past any real page
            // render here, and past it the tile simply keeps its icon.
            const guard = root.remoteSource ? (root.cloudDoc ? "timeout 180 " : "timeout 60 ") : "";
            // Already there and NOT EMPTY: nothing to do. `-s` rather than
            // `-f` because a failed run can leave a 0-byte file behind, and
            // that would read as "a thumbnail exists" for ever.
            const have = `mkdir -p ${dir} && [ -s ${out} ] && exit 0; rm -f ${part}; `;
            if (root.pdfPage || root.docPage) {
                // First page, by the helper that knows how to make one. Its exit
                // status is the answer (0 = a non-empty PNG was written), so
                // there is no second test bolted on here.
                const kind = root.pdfPage ? "pdf" : (root.cloudDoc ? "gdoc" : "document");
                const helper = root._shq(Quickshell.shellPath("scripts/system/file-thumbnail.sh"));
                return ["bash", "-c", have
                    + `${guard}bash ${helper} ${kind} ${src} ${part} ${maxSize}`
                    + ` && [ -s ${part} ] && mv -f ${part} ${out}`];
            }
            if (root.videoFrame) {
                // One frame, one second in: far enough to be past a fade-in or
                // a black leader, short enough to exist in a clip of any real
                // length. A clip SHORTER than a second has no frame there --
                // and ffmpeg exits 0 having written an empty file, which is why
                // each attempt is followed by a size test rather than chained
                // on the exit code alone. The second attempt starts at the very
                // beginning, so a one-second clip still gets its picture.
                const grab = at => `${nice}${guard}ffmpeg -nostdin -y -loglevel error -ss ${at} -i ${src}`
                    + ` -frames:v 1 -vf "scale=${maxSize}:${maxSize}:force_original_aspect_ratio=decrease" `
                    + part
                    + ` && [ -s ${part} ]`;
                return ["bash", "-c", have
                    + "command -v ffmpeg >/dev/null 2>&1 || exit 1; "
                    + `{ ( ${grab(1)} ) || ( ${grab(0)} ); }`
                    + ` && mv -f ${part} ${out}`
                ];
            }
            // Same ending as the video branch: the ANSWER is whether a
            // non-empty file is there, not whether magick felt good about it.
            return ["bash", "-c", have
                + `${nice}${guard}magick ${src} -resize ${maxSize}x${maxSize} ${part}; `
                + `[ -s ${part} ] && mv -f ${part} ${out}`];
        }
        onExited: (exitCode, exitStatus) => {
            root._generating = false;
            root.releaseRemoteSlot();
            // Did it actually produce anything? The command's own last step is
            // `[ -s out ]`, so its EXIT CODE is the answer -- and the watcher's
            // text is deliberately not consulted here. It is a separate event
            // source that may still hold the old answer at this instant, and
            // deciding from it is how a successful grab of a large clip got
            // recorded as a failure: the latch set, the widget fallen back to
            // pointing Qt at a .mp4, and "Unsupported image format" in the log
            // about a frame that had just been written.
            if (exitCode !== 0)
                root._failed = true;
            // Whatever happened, re-point the image at the (now hopefully
            // existing) thumbnail. Through the bounce, NOT a direct source
            // write: `source` is bound to _effectivePath now.
            root._effectivePath = "";
            sourceBounce.restart();
            thumbWatch.reload();
            // No thumbnail and generation gave up: try the original file with
            // Qt's own decoders before settling for nothing.
            if (root._failed) {
                sourceFallback.restart();
            }
        }
    }
}
