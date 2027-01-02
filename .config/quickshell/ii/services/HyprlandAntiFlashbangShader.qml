pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import qs.services
import qs.modules.common

/**
 * The anti-flashbang screen shader, driven as a Hyprland runtime option.
 *
 * The effect lives in `services/hyprlandAntiFlashbangShader/`: a compositor
 * shader that runs every frame. It counts how much of the frame is blank white
 * and how bright the frame is on average, and only when both say "this screen has
 * gone white" does it lay black over the frame -- uniformly, so whatever is on
 * screen keeps its contrast and colours. A window carrying content, a lighter
 * page, a photo, a terminal: the gate stays shut and they are drawn untouched.
 * Because it runs inside the compositor, on the frame being drawn, it cannot be
 * flashed through the way a layer-shell sheet can: there is no frame in which the
 * white is shown undimmed, and no timer between the flash and the dimming.
 *
 * LEVELS. Three of them, kept from upstream: off, weak, strong. The sidebar
 * button is a three-way switch -- one left click per step, weak -> strong ->
 * off -> weak (`toggle()` walks them, so there is no "right click to reach the
 * other strength" to remember). Weak takes a visible step off a blank-white frame
 * (1.00 -> 0.85); strong is the deeper step (1.00 -> 0.75) and is still a dim,
 * never a wash that turns white content grey. Both are reachable from a script
 * too (`set("strong")`, `cycle()`).
 *
 * Turning it off and on again starts at weak, so the switch never hands back a
 * level nobody asked for on that click.
 *
 * WHY THE LEVEL IS HELD IN THIS FILE, NOT READ BACK PER CLICK. Hyprland keeps
 * the option; asking it is an async `hyprctl` round trip, so a state derived
 * only from the readback is stale for the tens of milliseconds after a click.
 * Two quick clicks then both decided from the same stale state -- the second one
 * asked for the level the first had already set, and the switch looked stuck.
 * So `intent` is the answer to "which level", updated synchronously by the click
 * and persisted; the readback is what keeps the COMPOSITOR honest (see
 * reconcile), and is not consulted to decide what the next click should do. Writes
 * are queued rather than fired at a Process that may still be running, for the
 * same reason: a click that arrives mid-write used to be dropped.
 *
 * WHY THIS FILE IS NOT VERBATIM UPSTREAM. Upstream writes the option with
 * `HyprlandConfig.setMany`, i.e. `hyprctl keyword`, and reads it with
 * `HyprlandConfigOption`. Neither works on this fork:
 *
 *   * this Hyprland parses a Lua config, so `hyprctl keyword` answers
 *     "keyword can't work with non-legacy parsers. Use eval." and does nothing;
 *   * `HyprlandConfig` (the singleton `HyprlandConfigOption` calls into) is not
 *     in this tree at all -- only the option reader is, and it throws on every
 *     set.
 *
 * So the two ends of upstream's design are replaced by the equivalents that do
 * work here: writes go through `hyprctl eval 'hl.config({...})'`, reads through
 * `hyprctl getoption -j`. The public surface upstream's toggle expects --
 * enabled / weak / cycle() -- is kept exactly.
 *
 * `debug:damage_tracking = 1` comes with the shader on purpose: with full damage
 * tracking the compositor can redraw a region from a stale buffer and the patch
 * of screen keeps the previous frame's brightness for a moment, which reads as
 * exactly the flicker the shader is meant to remove. It is set alongside the
 * shader and put back to 2 (the default) when the shader comes off.
 */
Singleton {
    id: root

    readonly property string shaderPath: Quickshell.shellPath("services/hyprlandAntiFlashbangShader/anti-flashbang.glsl")
    readonly property string weakShaderPath: Quickshell.shellPath("services/hyprlandAntiFlashbangShader/anti-flashbang-weak.glsl")

    // The level that was asked for. Everything the UI shows comes from this, so a
    // click is reflected in the icon at the same instant it is made.
    property string intent: "off"

    // What the COMPOSITOR holds, as last read back. Only used to notice drift --
    // a config reload resetting the option, or a restart dropping it.
    property string activePath: ""

    readonly property bool enabled: intent !== "off"
    readonly property bool weak: intent === "weak"

    // ── The video hold ───────────────────────────────────────────────────
    //
    // The shader's gate asks "has this frame gone blank white", and a VIDEO is
    // the one thing that answers that constantly: a cut to a white slide, a
    // bright sky, an explosion, a title card blinking on and off. Each of those
    // is a legitimate white frame and each one gets dimmed, so watching a film
    // turns into a fight with the effect that is meant to protect you.
    //
    // So while media is PLAYING, the level is held at off. `intent` is left
    // untouched -- it is the user's setting, it is what the sidebar and the
    // persistence file keep, and it must survive the film ending -- and only
    // what is written to the compositor changes. Playback stopping puts the
    // remembered level straight back.
    //
    // Which players count. MPRIS cannot tell a video from an audio stream: a
    // browser publishes the same one title for a YouTube video and for a web
    // radio station. So the list is by APP, in two tiers:
    //
    //   videoApps    dedicated players. Playing means video, so they suspend
    //                the shader outright (Spotify, iiMusic, mpd and cmus are
    //                absent on purpose: they never put white frames on screen).
    //
    //   browserApps  everything that can play both. A browser suspends the
    //                shader only while a visible window is in real fullscreen
    //                or shows the tab that has the media (see below).
    //
    // WHY BROWSERS NEED THAT SECOND TEST (2026-11-21). Keying a browser off the
    // app name alone meant that music playing in a tab -- and every pause and
    // play in it -- wrote the shader off and back on: the screen brightened on
    // pause (no more white-patch dim) and dimmed on play, with the anti-flash
    // switch flipping under it. Reported as "pausing or playing the music
    // changes the screen brightness or removes the anti-flash". A background
    // tab is not a video, and a fullscreen value below 2 is not fullscreen
    // (1 is maximized, which a music tab can also be), so neither holds now.
    //
    // VIDEO IN A NORMAL WINDOW (2027-01-02). A browser also holds while the
    // title of a visible window contains the title its player publishes: that
    // tab is then the one in front. Music in a background tab does not match. A
    // paused video still counts, so pause and play do not change the brightness.
    readonly property var videoApps: [
        "mpv", "vlc", "celluloid", "haruna", "totem", "smplayer",
        "kodi", "freetube", "qutebrowser", "epiphany"
    ]
    readonly property var browserApps: [
        "brave", "chromium", "chrome", "vivaldi", "opera", "edge",
        "firefox", "zen", "librewolf", "waterfox"
    ]

    function matchesApp(player, names) {
        const identity = String(player?.identity ?? "").toLowerCase();
        // The bus name carries an instance suffix (…MediaPlayer2.brave.instance2189035),
        // so it is matched from the start rather than by containment.
        const marker = "org.mpris.mediaplayer2.";
        const bus = String(player?.dbusName ?? "").toLowerCase();
        const tail = bus.indexOf(marker) >= 0
            ? bus.slice(bus.indexOf(marker) + marker.length).split(".")[0]
            : "";
        for (const name of names) {
            if (identity.includes(name))
                return true;
            if (tail !== "" && tail.startsWith(name))
                return true;
        }
        return false;
    }

    // Read from the MPRIS map itself, not from MprisController's filtered array.
    //
    // That array is a `var` rebuilt by a filter, and it was measured here
    // arriving late at its first read: after a shell reload the shader stayed on
    // for the whole first video even though the bus said "Playing", while every
    // pause/play transition after that landed correctly. A hold that arrives
    // late is the glitch this exists to prevent, so the answer is recomputed
    // BOTH ways -- event-driven when the controller's array changes (the common
    // case, immediate) and on a slow poll (the arrival, and any signal a given
    // Quickshell build does not emit).
    property bool dedicatedPlaying: false
    property bool browserPlaying: false
    property bool browserFullscreen: false
    property bool browserTabInFront: false
    property var browserTitles: []
    property bool videoPlaying: false
    property string videoName: ""

    function refreshVideoHold() {
        const playing = (Mpris.players.values ?? []).filter(p => p?.isPlaying === true);
        const dedicated = playing.filter(p => root.matchesApp(p, root.videoApps));
        const browsers = playing.filter(p => root.matchesApp(p, root.browserApps));
        root.dedicatedPlaying = dedicated.length > 0;
        root.browserPlaying = browsers.length > 0;
        root.browserTitles = (Mpris.players.values ?? [])
            .filter(p => root.matchesApp(p, root.browserApps)
                && p.playbackState !== MprisPlaybackState.Stopped)
            .map(p => root.plainTitle(p.trackTitle))
            .filter(t => t.length >= 3);
        root.videoName = String((dedicated[0] ?? browsers[0])?.identity ?? "");
        if (root.browserPlaying || root.browserTitles.length > 0) {
            root.refreshBrowserWindow();
        } else {
            root.browserFullscreen = false;
            root.browserTabInFront = false;
            root.updateVideoPlaying();
        }
    }

    Timer {
        id: releaseTimer
        interval: 1200
        onTriggered: root.videoPlaying = false
    }

    // React to the window change itself; the poll below is only the fallback.
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (["fullscreen", "activewindowv2", "windowtitlev2",
                    "workspacev2", "closewindow"].includes(event.name))
                root.refreshVideoHold();
        }
    }

    function plainTitle(title) {
        return String(title ?? "").toLowerCase().replace(/\s+/g, " ").trim();
    }

    function updateVideoPlaying() {
        // Hold at once, let go late: a track change or a buffering gap must not
        // flip the shader on and off over a running video.
        const video = root.dedicatedPlaying || root.browserFullscreen
            || root.browserTabInFront;
        if (video) {
            releaseTimer.stop();
            root.videoPlaying = true;
        } else if (root.videoPlaying && !releaseTimer.running) {
            releaseTimer.start();
        }
    }

    // Is a visible browser window in REAL fullscreen, or showing the tab that
    // plays? Visible, not focused: clicking the window beside a video must not
    // bring the shader back. Only asked while a browser has media, and one readback is
    // queued rather than stacked.
    property bool pendingWindowRead: false

    function refreshBrowserWindow() {
        if (activeWindowProc.running) {
            root.pendingWindowRead = true;
            return;
        }
        activeWindowProc.running = true;
    }

    Process {
        id: activeWindowProc
        command: ["sh", "-c", "hyprctl -j monitors; echo '@@'; hyprctl -j clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                let full = false;
                let inFront = false;
                try {
                    const parts = text.split("\n@@\n");
                    // No flatMap in this QML engine.
                    const shown = [];
                    for (const m of JSON.parse(parts[0]))
                        shown.push(m.activeWorkspace?.id, m.specialWorkspace?.id || undefined);
                    const wins = JSON.parse(parts[1]).filter(w =>
                        w.mapped && !w.hidden && shown.includes(w.workspace?.id));
                    for (const win of wins) {
                        const cls = String(win.class ?? "").toLowerCase();
                        if (!root.browserApps.some(n => cls.includes(n)))
                            continue;
                        // 2 is fullscreen; 1 is only maximized.
                        if (Number(win.fullscreen ?? 0) >= 2) {
                            full = true;
                            continue;
                        }
                        // Covered by another window's fullscreen: not visible.
                        if (wins.some(o => o.workspace.id === win.workspace.id
                                && Number(o.fullscreen ?? 0) >= 2))
                            continue;
                        const title = root.plainTitle(win.title);
                        if (root.browserTitles.some(t => title.includes(t)))
                            inFront = true;
                    }
                } catch (e) {
                    full = false;
                    inFront = false;
                    console.log(`[HyprlandAntiFlashbangShader] Could not read windows: ${e}`);
                }
                root.browserFullscreen = full;
                root.browserTabInFront = inFront;
            }
        }
        onExited: {
            root.updateVideoPlaying();
            if (root.pendingWindowRead) {
                root.pendingWindowRead = false;
                root.refreshBrowserWindow();
            }
        }
    }

    Timer {
        interval: 1500
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.refreshVideoHold()
    }

    Connections {
        target: MprisController
        function onPlayingPlayersChanged() { root.refreshVideoHold(); }
    }

    // Always held while a video is up. The button still changes the remembered
    // level then; it takes effect when the video is gone. (Until 2027-01-02 a
    // click during playback cancelled the hold, which left the shader running
    // over the rest of the video.)
    readonly property bool heldByVideo: root.videoPlaying
    onHeldByVideoChanged: root.apply()

    // What the compositor should hold: the user's level, or nothing while a
    // video is up. Every write and every reconcile reads THIS, never `intent`
    // directly, so the two can never disagree.
    readonly property string effectivePath:
        root.heldByVideo ? "" : root.pathFor(root.intent)

    readonly property var levels: ({ "off": "", "weak": weakShaderPath, "strong": shaderPath })

    Component.onCompleted: {
        if (Persistent.ready)
            root.intent = Persistent.states?.antiFlashbang ?? "strong";
        root.refreshVideoHold();
        root.refresh();
    }

    // Persistent.states loads from disk asynchronously, so on a fresh shell
    // start it may not be ready yet when Component.onCompleted runs. Follow it
    // when it finishes loading instead of silently falling back to "strong"
    // and turning the full-screen shader back on after a restart.
    Connections {
        target: Persistent
        function onReadyChanged() {
            if (!Persistent.ready) return;
            root.intent = Persistent.states?.antiFlashbang ?? "strong";
            root.refreshVideoHold();
            root.apply();
        }
    }

    function pathFor(level) {
        return root.levels[level] ?? "";
    }

    // The switch: a three-way cycle, weak -> strong -> off -> weak. The sidebar
    // button calls this, so one button walks the whole range instead of needing
    // a second gesture for the second strength.
    function toggle() { root.cycle(); }

    // The levels themselves, for scripts.
    function enable() { root.setLevel("weak"); }
    function enableWeak() { root.setLevel("weak"); }
    function disable() { root.setLevel("off"); }

    // Off -> weak -> strong -> off, upstream's cycle. This is the button.
    function cycle() {
        root.setLevel(root.intent === "off" ? "weak" : (root.intent === "weak" ? "strong" : "off"));
    }

    // Left/right of a pair, for scripts and the IPC: jump between the two
    // strengths without going through off. The button itself is the three-way
    // switch above.
    function alternate() {
        root.setLevel(root.intent === "weak" ? "strong" : "weak");
    }

    function setLevel(level) {
        // Only the three levels this shader has. A typo from a script used to
        // fall through `pathFor()` to "" and turn the effect off in silence.
        if (!(level in root.levels))
            return;
        root.intent = level;
        // THE SCREEN FIRST, THE STATE FILE SECOND. This order is the fix for the
        // switch and the compositor disagreeing: a click that wrote Persistent
        // first threw `Cannot assign to non-existent property "antiFlashbang"`
        // -- the key was not declared -- and the exception ended the click
        // BEFORE apply(), so the icon went to "off" and the dimmed screen stayed
        // exactly as it was. What the screen does must never depend on whether a
        // file could be written.
        root.apply();
        // Persisting is best-effort and cannot abort the click either: `intent`
        // is the truth, so the worst a failed save costs is that the next launch
        // starts from the previous level.
        try {
            if (Persistent.states)
                Persistent.states.antiFlashbang = level;
        } catch (e) {
            console.log(`[HyprlandAntiFlashbangShader] Could not persist level "${level}": ${e}`);
        }
    }

    // ── Writing: queued, one process at a time ───────────────────────────
    // A Process cannot have its command changed while it runs, so a second click
    // during the first click's `hyprctl` used to be swallowed. The newest wanted
    // path is held here and written as soon as the running one exits; only the
    // last one matters, the ones in between are already superseded.
    property bool hasQueued: false

    // No path argument, deliberately: the path is read from `effectivePath` when
    // the queued write actually runs, so a video starting or stopping between
    // the click and the write cannot be undone by the click's older answer.
    function apply() {
        root.hasQueued = true;
        root.drainWrites();
    }

    // ── The write, as an explicit sequence ───────────────────────────────
    //
    // Two things this order exists to prevent:
    //
    // 1. PUT FULL DAMAGE TRACKING BACK BEFORE THE SHADER COMES OFF. While the
    //    shader is on, `debug:damage_tracking` is 1 so a region cannot be
    //    redrawn from a buffer that still carries the previous gate state. That
    //    is the right setting while the shader runs and the WRONG one at the
    //    moment it is removed: with per-monitor damage the output only repaints
    //    the regions it considers damaged, so the screen keeps whatever the
    //    last frame left there -- stale dimmed patches, half-repainted frames,
    //    flicker -- and it stays that way until some input (a click, a focus
    //    change) forces a full repaint. That was the "glitches a lot until
    //    clicking something" report. Both were being written in ONE
    //    `hl.config()` call, where the order within the table is not something
    //    we get to decide, so the shader could come off under damage tracking 1.
    //    Now damage tracking is restored in its own call, first.
    //
    // 2. A FORCED FULL REPAINT AFTERWARDS, in both directions. The shader being
    //    swapped is a change to how the WHOLE output is drawn, and the only
    //    thing that guarantees every pixel is drawn with the new state -- not
    //    eventually when something else happens to damage that area -- is
    //    `force_renderer_reload`, which damages the whole output. It is one
    //    extra frame, not a visible reset.
    //
    // `hyprctl eval` (this Lua parser) and `hyprctl dispatch 'hl.dsp.…'` are the
    // only two route that exist on this fork -- see the note at the top.
    function drainWrites() {
        if (writeProc.running || !root.hasQueued)
            return;
        const path = root.effectivePath;
        root.hasQueued = false;
        const shader = JSON.stringify(path); // a Lua string literal
        let steps;
        if (path === "") {
            steps = [
                "eval 'hl.config({ debug = { damage_tracking = 2 } })'",
                `eval 'hl.config({ decoration = { screen_shader = ${shader} } })'`,
                "dispatch 'hl.dsp.force_renderer_reload()'",
            ];
        } else {
            steps = [
                `eval 'hl.config({ decoration = { screen_shader = ${shader} }, debug = { damage_tracking = 1 } })'`,
                "dispatch 'hl.dsp.force_renderer_reload()'",
            ];
        }
        // One Process, three commands: `sh -c` chains them so the shader change
        // cannot run ahead of the setting it depends on, and the whole chain is
        // one process for the queue above to wait on.
        writeProc.command = ["sh", "-c",
            steps.map(step => `hyprctl ${step}`).join(" >/dev/null && ") + " >/dev/null"];
        writeProc.running = true;
    }

    // ── Reading: queued too ──────────────────────────────────────────────
    // `running = false` immediately followed by `running = true` is a restart
    // that Qt is free to coalesce; the read then simply never happens and the
    // readback stays stale forever. One flag, one restart, from onExited.
    property bool hasQueuedRead: false

    function refresh() {
        root.hasQueuedRead = true;
        root.drainReads();
    }

    function drainReads() {
        if (readProc.running || !root.hasQueuedRead)
            return;
        root.hasQueuedRead = false;
        readProc.running = true;
    }

    // The compositor does not always hold what was asked for: a config reload
    // resets options to the config's own values, and a Hyprland restart takes a
    // runtime option with it. Whenever the shader has been expected and has gone
    // missing it is put back. A shader that is someone else's is left alone for
    // as long as we are off, so this never stomps another program's effect.
    function reconcile() {
        const want = root.effectivePath;
        if (want === root.activePath)
            return;
        const foreign = root.activePath !== "" && root.activePath !== root.shaderPath
            && root.activePath !== root.weakShaderPath;
        if (foreign && want === "")
            return;
        root.apply();
    }

    Process {
        id: readProc
        command: ["hyprctl", "getoption", "-j", "decoration:screen_shader"]
        onExited: root.drainReads() // a refresh asked for while this ran
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const option = JSON.parse(text);
                    const raw = (option.str ?? "").trim();
                    // `hyprctl getoption -j` spells an unset string as the
                    // literal "[[EMPTY]]", not as "". Left as-is it reads as
                    // some OTHER program's shader, which made reconcile() stand
                    // down after a config reload and leave the screen undimmed
                    // while the toggle said "on".
                    root.activePath = raw === "[[EMPTY]]" ? "" : raw;
                    root.reconcile();
                } catch (e) {
                    console.log(`[HyprlandAntiFlashbangShader] Could not read decoration:screen_shader: ${e}\n  ${text.trim()}`);
                }
            }
        }
    }

    Process {
        id: writeProc
        // Read back rather than trust the exit code: `hyprctl eval` answers "ok"
        // for a call that changed nothing, and it is the option that decides
        // whether the screen is dimmed.
        onExited: {
            if (root.hasQueued)
                root.drainWrites();
            else
                root.refresh();
        }
    }

    // Cheap drift check: one getoption every few seconds, ALWAYS.
    //
    // It used to run only while the shader was supposed to be on, on the
    // argument that "off" has nothing to chase. That argument had a hole:
    // something else that writes `decoration:screen_shader` -- the anamorphic
    // pass, the idle veil putting a captured path back on wake, a config reload
    // -- could leave OUR shader armed while the switch said off, and with the
    // timer stopped nothing ever looked, so the dimming stayed for the rest of
    // the session. Off is the state most worth checking, because it is the one
    // where a stray shader is invisible in the UI. The read costs a `hyprctl`
    // every five seconds and writes nothing when the compositor already agrees;
    // reconcile() still refuses to touch a foreign shader, so another program's
    // effect is never stomped.
    Timer {
        interval: 5000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    IpcHandler {
        target: "antiflashbang"

        function cycle(): void { root.cycle(); }
        function toggle(): void { root.toggle(); }
        function alternate(): void { root.alternate(); }
        function set(level: string): void { root.setLevel(level); }
        function status(): string {
            return `${root.intent} (compositor holds "${root.activePath}")`
                + (root.heldByVideo ? ` | held off for ${root.videoName || "video"}` : "");
        }
    }
}
