pragma Singleton

// ── How many thumbnails may be decoded at once from a NETWORK folder ────
//
// A thumbnail on local disk is a fork of magick over a few megabytes that are
// already there. A thumbnail on a network mount is a DOWNLOAD: the decoder
// reads the original through rclone (or MTP), so every tile in a folder of
// photos is one file pulled off Google Drive, and the mount has a shared,
// easily-tripped quota behind it. Firing every visible tile at once is exactly
// the burst that used to make a Drive folder freeze the whole desktop.
//
// So network generation is metered here, in ONE place, instead of being
// switched off. A widget asks for a slot before it forks (acquire), gives it
// back when the decoder exits (release), and every release announces
// `slotFreed` so the widgets that were told "no" can ask again. Two at a time:
// one keeps the mount answering for listings and scrolling, two keeps a grid
// of pictures filling at a rate a person can see.
//
// ── Two lanes, because two kinds of work ───────────────────────────────
//
// A photo or a video frame gives up its bytes at the start of the file and is
// done. A PDF preview is a PAGE RENDER (Poppler seeking through the document),
// and an office document is a ZIP EXTRACTION (the whole container read for its
// text) -- each one is a much bigger read than a thumbnail. Running one of
// those beside the pictures at two-a-time is what would make a folder of
// reports feel like a folder of nothing: the queue would be full of long jobs
// and the grid would fill at a crawl. So "heavy" jobs get their own lane of
// ONE, in addition to the two picture slots: at worst three decoders are alive,
// and at most one of them is dragging a document across the network.
//
// Neither lane is a promise about total bandwidth -- two photos and one PDF is
// still three downloads. It is the bound that keeps the mount answering; the
// mount itself runs with `--vfs-cache-mode full`, which is what makes each file
// a one-time cost rather than a cost per look.
//
// The queue holds NO references to the widgets. That is deliberate: a slot is
// released by the widget itself (on exit, or on destruction when a tile is
// scrolled away), so the singleton never names an object that may have been
// deleted -- the class of crash this shell has been bitten by before.
//
// See ThumbnailImage.remoteSource, which is the only caller today.

import QtQuick
import Quickshell

Singleton {
    id: root

    // Pictures and clip frames.
    property int maxConcurrent: 2
    property int running: 0
    // Page renders and document extractions -- their own lane of one.
    property int maxHeavy: 1
    property int heavy: 0
    // Emitted AFTER a slot is free, so a listener's acquire() can succeed.
    signal slotFreed()

    // ── Announced on the next event-loop turn, never inside release() ──────
    // A release runs inside a widget's onExited or onDestruction, and every
    // waiting tile answers by calling acquire() again. Firing the signal
    // synchronously made "give this slot back" and "take it again" the same
    // call stack, so a widget could re-take a slot while the code that released
    // it was still unwinding -- and the caller's own bookkeeping overwrote the
    // new ownership. Deferring one turn keeps acquire() out of release(), which
    // is the property this queue actually needs: a slot changes hands between
    // finished calls, not in the middle of one.
    function announceFreed() {
        Qt.callLater(() => root.slotFreed());
    }

    function acquire(heavyJob) {
        if (heavyJob === true) {
            if (root.heavy >= root.maxHeavy)
                return false;
            root.heavy += 1;
            return true;
        }
        if (root.running >= root.maxConcurrent)
            return false;
        root.running += 1;
        return true;
    }

    function release(heavyJob) {
        if (heavyJob === true) {
            if (root.heavy <= 0) {
                root.heavy = 0;
                return;
            }
            root.heavy -= 1;
        } else {
            if (root.running <= 0) {
                root.running = 0;
                return;
            }
            root.running -= 1;
        }
        root.announceFreed();
    }
}
