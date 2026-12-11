pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick

/**
 * Live four-finger swipe tracking, for the popup apps.
 *
 * Hyprland's gesture binding fires once, when a swipe is already over, and it
 * carries no distance -- only a direction. That is why the settings and
 * task-manager popups could never follow your fingers the way a real window
 * does under the compositor's close-drag: by the time the app hears anything,
 * the fingers have left the pad.
 *
 * This reads the touchpad directly instead (see
 * scripts/input/touchpad-swipe.py: the session user is in the `input` group,
 * and reading an evdev node does not grab it, so Hyprland keeps receiving the
 * same events). It exposes the swipe as it happens:
 *
 *   active    fingers are on the pad right now and the count matches
 *   total     distance travelled since the swipe began, in fractions of the
 *             pad's height -- 1.0 is a full sweep of the pad
 *
 * On top of the raw stream it runs the *dismiss drag* the popups share: the
 * same gesture a real window gets from the compositor, but driven by us. The
 * consumer sets `travelScale` (pixels of movement per pad sweep), listens to
 *
 *   dragStarted()                  the fingers took the card
 *   dragMoved(offset)              offset in px, downward (never negative)
 *   dragEnded(offset, dismissed)   released: close, or spring back
 *   dragCancelled()                a palm joined / the pad vanished
 *
 * and decides nothing itself. The rules that decide "close or snap back" live
 * here, in one place, because both popups have to agree on them: carry the
 * card past DismissRatio of the screen, or flick it quickly enough, and it
 * closes -- exactly the feel of the compositor's own close threshold.
 *
 * `available` is the honest part: false while there is no tracker (no python,
 * no readable touchpad). The popup apps publish that in their presence file so
 * Hyprland's own gesture stays in charge as the fallback -- a popup must never
 * end up unclosable because a helper did not start.
 */
Singleton {
    id: root

    readonly property string script: Quickshell.shellPath("scripts/input/touchpad-swipe.py")

    /// The tracker is alive and found a device.
    property bool available: false
    /// Fingers are on the pad and the count matches the gesture.
    property bool active: false
    property int fingers: 0
    /// Fractions of the pad's height, since the swipe began / since last report.
    property real total: 0
    property real delta: 0
    /// Horizontal travel of the gesture, in fractions of the pad's WIDTH.
    /// Positive rightward. The four-finger horizontal swipe is the
    /// compositor's native workspace gesture (it drags the desktops live),
    /// so the shell never acts on it -- but it WATCHES it: when the gesture
    /// ends against a dead edge (no desktop that way), the shell shakes the
    /// whole screen as the "that direction does not work" feedback. This is
    /// the data that detection reads.
    property real htotal: 0
    /// Absolute lateral travel of this gesture (sum of |dx|, pad widths).
    ///
    /// `htotal` is SIGNED, and a soft swipe that wanders out and back lands it
    /// near zero -- which is how such a swipe kept being finished as a tap and
    /// ran showDesktop() in the middle of a sideways push. This one only ever
    /// grows, so it is the honest answer to "did this gesture go sideways?".
    /// The tracker refuses to call it a tap at all past the same ratio; this
    /// copy is for the shell's guard, which must also ignore a tap that
    /// arrives as the tail of such a gesture.
    property real hmoved: 0
    /// Where the fingers are ON THE PAD, 0..1, top-left origin. A touchpad is
    /// an absolute device, so this is how a gesture says WHERE it happened --
    /// which is the whole basis of the bar's two-finger brightness/volume
    /// swipe: the same two fingers mean different things over the left island
    /// and the right one, and only the position can tell them apart.
    /// -1 while no finger has reported a coordinate.
    property real xpos: -1
    property real ypos: -1
    /// Horizontal swipes under this much of a pad-width are jitter, not
    /// intent -- the same spirit as the vertical tracker's own thresholds.
    ///
    /// 0.05, not the 0.08 this used to be, and the log is why: real
    /// four-finger swipes were arriving at 0.075, 0.078 and 0.079 -- a
    /// deliberate swipe missing the gate by a hair, which is what made this
    /// gesture feel intermittent rather than broken. 0.05 still sits well
    /// clear of the drift a four-finger VERTICAL drag produces (measured at
    /// about 0.017 on this pad), so the dismiss drag cannot start flashing
    /// the pill by leaning slightly sideways.
    readonly property real horizontalSwipeRatio: 0.05
    /// Lateral travel that means "the user is swiping the desktops sideways",
    /// as opposed to a hand drifting while it taps. Deliberately far below
    /// `horizontalSwipeRatio`: that one decides whether a swipe was DELIVERED
    /// (and far below it is still a real push of the hand), this one only
    /// decides whether a four-finger tap that arrives now should be believed.
    ///
    /// The same 0.01 the tracker uses to refuse calling a sideways gesture a
    /// tap (TAP_MAX_H_TRAVEL there), so the two halves of the guard agree
    /// about what "went somewhere sideways" means.
    readonly property real horizontalTapGuardRatio: 0.01
    /// When the current/last gesture last carried real sideways travel, or 0.
    ///
    /// Stamped from the live `update` frames rather than from a phase, and
    /// that is the fix for the stray tap: a soft swipe whose fingers lift out
    /// of order finishes as a `tap` (or as a fresh, tiny gesture right after
    /// one), so no `end` is published and nothing else in the shell knows a
    /// swipe just happened -- which is how a four-finger tap fired in the
    /// middle of a sideways push and jumped to an empty desktop. The shell's
    /// tap guard reads this clock (see swipeTailAgeMs).
    property double lastHorizontalAt: 0
    /// Last line the tracker wrote to stderr, kept for diagnostics.
    property string note: ""
    /// True once the tracker has failed too many times in a row to keep
    /// retrying. Gestures are off in this state and the log says so; it is
    /// the one condition that must never be silent.
    property bool down: false
    /// Consecutive exits that happened faster than a real tracker run, used
    /// only to tell a crash loop from a one-off.
    property int fastExits: 0
    /// When the tracker's heartbeat last arrived, 0 if never. This is the
    /// ground truth for "is a finger event reader actually running", as
    /// opposed to `available` or `Process.running`, which both describe what
    /// the shell BELIEVES.
    property double lastBeat: 0
    /// When the liveness check may next act. Set when the tracker reports in
    /// and again after every restart, so a shell that is still starting up is
    /// never judged.
    property double settleUntil: 0
    /// When the current run of silence was first noticed, 0 if the last check
    /// saw a heartbeat. Silence must survive two checks to count as death.
    property double silentSince: 0
    /// Whether this tracker start has already said hello.
    property bool announced: false

    Timer {
        id: restartDelay
        interval: 700
        onTriggered: {
            if (!root.down)
                tracker.running = true;
        }
    }

    // ── The liveness check: the actual permanent fix ───────────────────
    // Three things were believed to be enough, and none of them were:
    //
    //   `Process.running`  -- it says what the shell BELIEVES. Quickshell
    //                         restarts a tracker that dies on its own (verified:
    //                         killed twice, a new one appeared both times), so
    //                         this reads true and is useless as a health check.
    //   `onExited`         -- it does not fire for those restarts. Observed
    //                         directly: two kills, two restarts, zero log lines.
    //   `available`        -- set from the tracker's own stderr and never
    //                         cleared by anything but an exit nobody sees.
    //
    // What is left is the only honest signal available: the tracker's own
    // heartbeat, which it writes every 2s precisely so a dead reader is
    // noticed. A still hand means no gesture lines at all, so the heartbeat is
    // the ONLY thing that distinguishes "idle" from "gone" -- which is why it
    // exists in the script in the first place.
    //
    // This is the state the taps were found broken in: a config that loaded
    // clean, a shell with no errors, `available` true, `running` true, and no
    // reader process at all -- while a hand-run copy of the same script
    // emitted flawless tap events to a file. Every signal the shell had said
    // everything was fine. The heartbeat is what said otherwise.
    Timer {
        interval: 3000
        repeat: true
        running: true
        onTriggered: {
            if (root.down)
                return;
            // Never heard one yet: the reader may simply not have started, so
            // there is nothing to compare against.
            if (root.lastBeat === 0)
                return;
            // The settle window. A QML timer measures WALL time, and this
            // shell's event loop is blocked for many seconds while it starts
            // (thumbnails, the bar, every panel). Heartbeats queue in the pipe
            // during that and are delivered late, so a check that fires early
            // in the life of a shell sees a long gap that means nothing --
            // the reader is fine, the shell just has not read its pipe yet.
            //
            // The first version of this check had no settle window and no
            // second sighting, so it fired ~8s into every startup, killed a
            // healthy tracker, and took the whole shell into a relaunch loop
            // with it: "tracker silent for 8s" every single time, forever.
            // Two independent guards now, because a watchdog that cries wolf
            // is worse than no watchdog: it restarts the thing it watches.
            if (Date.now() < root.settleUntil)
                return;
            const silentMs = Date.now() - root.lastBeat;
            if (silentMs <= 8000) {
                root.silentSince = 0;
                return;
            }
            // Silence has to persist across a SECOND check before it counts.
            // One window is an event loop hiccup; two is a dead reader.
            if (root.silentSince === 0) {
                root.silentSince = Date.now();
                return;
            }
            console.warn(`[touchpad] tracker silent for ${Math.round(silentMs / 1000)}s over two checks -- gestures were dead, restarting it`);
            // false then true, because assigning true to an already-true
            // `running` would not spawn anything.
            tracker.running = false;
            tracker.running = true;
            // Wait for a fresh heartbeat before judging again.
            root.lastBeat = 0;
            root.silentSince = 0;
            root.settleUntil = Date.now() + 20000;
        }
    }

    // A tracker that has been up for a moment is healthy again, so the
    // crash-loop counter resets. Anything that survives this long is not
    // crash-looping.
    Timer {
        interval: 15000
        running: tracker.running
        repeat: false
        onTriggered: root.fastExits = 0
    }

    // ── The dismiss drag ──────────────────────────────────────────────────
    /// Pixels of card movement per full sweep of the pad. Set by the consumer
    /// (a screen's worth, so dragging the pad's height drags the screen's).
    property real travelScale: 1000
    /// How far the card is dragged, in px, right now.
    property real dragOffset: 0
    /// True from the moment the fingers land until they lift.
    readonly property bool dragging: dragSession

    /// Progress past which letting go closes the app, as a fraction of a pad
    /// sweep. Roughly a fifth of the pad: the same "carried it far enough"
    /// feel as a window's own dismiss distance.
    readonly property real dismissRatio: 0.15
    /// ...or a short, sharp flick: this far past -- 3% of the pad, a couple of
    /// millimetres -- at this speed (pad sweeps per second), counts as "thrown
    /// away" even though it never travelled a fifth of the pad.
    ///
    /// WHY LOWER THAN 0.05 / 0.7 (2026-10-23). A deliberate four-finger flick
    /// is SHORT: measured gestures of this kind land around 0.05-0.09 of a pad
    /// over 120-180 ms, and the old gate compared that against 0.7 sweeps per
    /// second measured across the WHOLE contact -- including the moment the
    /// fingers land, when nothing has moved yet. A fast flick therefore arrived
    /// at roughly 0.4-0.5 and was refused, so the only way to dismiss a popup
    /// was to drag a fifth of the pad. That is the "only a long swipe works"
    /// report. 0.3 is comfortably under a real flick and still far above a slow
    /// accidental drag (a 0.05 drag over half a second is 0.1, a 0.08 drag over
    /// 400 ms is 0.2) -- a gesture that fails this gate had no throw in it.
    readonly property real flickRatio: 0.03
    readonly property real flickSpeed: 0.3

    /// The stretch of the gesture that decides whether it was a FLICK: the last
    /// 160 ms of samples, speed measured across those. Averaging over the whole
    /// contact instead punishes exactly the gesture people make -- slow to get
    /// going, fast at the end -- and rewards the one they do not (fast, then
    /// held still). 160 ms is long enough to smooth a single jittery evdev
    /// delta and short enough to still describe the release.
    readonly property int flickWindowMs: 160
    property var flickSamples: []

    // ── The pad's REAL finger count, published for the compositor ──────────
    //
    // The four-finger swipe DOWN is the compositor's close-window drag, and it
    // needs to know one thing this file is the only witness to: are there
    // actually four fingers on the pad? This touchpad reports four-finger
    // swipes with no four fingers on it (palm and grip noise under libinput's
    // gesture detection, measured: 100-272px at 900-3100px/s), and judging
    // those as intent closed windows at random. The evdev reader below sees the
    // real contacts, so the state is published where custom/general.lua's
    // gesture callbacks can read it -- the same runtime-file handshake the
    // desktop overview and the bar already use.
    //
    //   $XDG_RUNTIME_DIR/ii-touchpad-fingers.json
    //   {"fingers":4,"active":true,"ts":<epoch seconds>}
    //
    // Rewritten on every tracker report (throttled; the tracker stream is
    // ~100Hz) and by its 2s idle heartbeat, so a live shell keeps it fresh. A
    // missing or stale file reads as "no fingers" on the other side, which is
    // the safe direction: the conservative distance rule then decides.
    readonly property string fingersStatePath:
        `${Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"}/ii-touchpad-fingers.json`
    property double fingersPublishedAt: 0

    Process {
        id: fingersWriter
    }

    /// `force` is for transitions (landing, lifting): those must reach the file
    /// even if the throttle window has not passed yet.
    function publishFingers(force) {
        const now = Date.now();
        if (!force && now - root.fingersPublishedAt < 80)
            return;
        root.fingersPublishedAt = now;
        const on = root.active && root.fingers >= 4;
        const ts = (now / 1000).toFixed(3);
        fingersWriter.command = ["sh", "-c",
            `printf '{"fingers":${root.fingers},"active":${on},"ts":${ts}}' > '${root.fingersStatePath}'`];
        fingersWriter.running = false;
        fingersWriter.running = true;
    }

    signal dragStarted()
    // Every tracked gesture's motion, as it happens. The bar's two-finger
    // brightness/volume swipe rides this rather than polling `total` from a
    // timer: a poll quantises the gesture to whatever the timer's interval
    // is, which on a fast flick means the whole swipe lands in one step and
    // the backlight jumps. This is the tracker's own event rate.
    //
    //   dy   vertical travel this frame, in pad heights (positive = down)
    //   x, y where the fingers are on the pad, 0..1 top-left
    //   fingers, start  the live count, and the count the gesture began with
    signal moved(real dy, real x, real y, int fingers, int start)
    // Emitted when a gesture actually begins tracking (the `begin` phase).
    // The bar's swipe uses it to recognise a burst SEQUENCE: a new gesture
    // landing inside its end-grace continues the previous one -- same zone,
    // same anchor -- instead of tearing the latch down and re-probing, which
    // is what made minimal-movement brightness control stutter.
    signal gestureStarted(int start)
    // The gesture is over -- fingers lifted, or the count left the tracked set.
    // The bar's swipe needs this to drop its step budget: without it the
    // leftover half-step from one swipe would be carried into the next, and
    // the first press of a fresh gesture would jump by a step before the
    // fingers had travelled a pixel.
    signal gestureEnded(int start)
    // A four-finger HORIZONTAL swipe that just ended with real sideways
    // travel. The compositor owns the gesture itself (workspace switch);
    // this signal is only the announcement the shell uses to judge whether
    // the swipe went somewhere (a desktop moved) or hit a dead edge (shake).
    signal horizontalSwipeEnded(real travel)
    // A multi-finger TAP (rest, don't swipe): the tracker judged the contact
    // short, still, AND made of fingers that LANDED TOGETHER -- a finger
    // already resting on the pad beside two tapping ones is not a tap, and no
    // tap event is emitted for it (see TAP_COINCIDENCE_MS and
    // scripts/input/touchpad-tap-test.py in the detector). `fingers` is the
    // count at the START of the gesture --
    // the count the user meant -- because by emit time the fingers have
    // lifted and the live slots are gone. Routing lives in shell.qml:
    //   3 fingers -> play/pause of the active MPRIS player, falling back
    //                to the wallpaper carousel when no player exists
    //   4 fingers -> the desktops overview
    signal tapTriggered(int fingers)
    signal dragMoved(real offset)
    signal dragEnded(real offset, bool dismissed)
    signal dragCancelled()

    property bool dragSession: false
    property double dragStartedAt: 0

    function consume(line) {
        if (!line || line.length === 0) return;
        let report;
        try {
            report = JSON.parse(line);
        } catch (error) {
            return; // a torn line, or something else on stdout: ignore
        }
        // The tracker's heartbeat (`{"hb":1}`) carries no phase and is of no
        // use to any gesture. It matters for exactly one thing: proving the
        // reader is ALIVE while the pad is idle.
        if (report && report.hb) {
            // One line per tracker start, and only one: the heartbeat arrives
            // every 2 seconds forever, and the whole point of it is that it is
            // not written to the log. This single line is the difference
            // between "the reader is talking to the shell" and "a process
            // exists somewhere", which is the distinction this whole check
            // exists to make.
            //
            // `lastBeat` is the liveness clock. The tracker writes a beat every
            // 2 seconds ON ITS OWN CLOCK (script: HEARTBEAT_S), never on
            // "nothing happened", so it cannot be starved by a hand that keeps
            // a contact on the pad. It used to be written only when the reader's
            // poll timed out, and this check therefore executed a healthy reader
            // every half minute while a hand rested on the touchpad -- see the
            // note on the restart below.
            root.lastBeat = Date.now();
            if (!root.announced) {
                root.announced = true;
                console.log(`[touchpad] tracker alive on ${root.note}`);
            }
            // The idle heartbeat is the keepalive for the compositor's copy of
            // the contact state: replaced every 2s, it cannot go stale while
            // this file is running.
            root.publishFingers(true);
            return;
        }
        if (!report || typeof report.phase !== "string") return;
        // Any gesture frame is proof the reader is alive and reading -- which
        // is exactly what the heartbeat cannot say while the pad is in use, so
        // both kinds of traffic feed the same liveness clock.
        root.lastBeat = Date.now();
        if (report.phase === "begin")
            root.gestureStarted(report.start ?? root.fingers ?? 0);

        root.fingers = report.fingers ?? 0;
        switch (report.phase) {
        case "begin":
            root.active = true;
            // Adopt the report's total rather than blindly zeroing: a RE-JOIN
            // begin (finger count dipped and returned within the tracker's
            // grace) carries the PRESERVED accumulator, and the bar's swipe
            // distinguishes re-join from true-new-gesture precisely by this
            // value being non-zero. A true new gesture reports 0, so the
            // old behaviour is unchanged for it.
            root.total = report.total ?? 0;
            root.delta = 0;
            root.htotal = report.htotal ?? 0;
            root.hmoved = report.hmoved ?? 0;
            root.xpos = report.x ?? -1;
            root.ypos = report.y ?? -1;
            // The dismiss drag belongs to the FOUR-finger gesture alone. The
            // tracker now also reports two-finger contacts (the bar's
            // brightness/volume swipe), and a two-finger drag of a card was
            // never a thing anybody asked for -- it would fight the swipe that
            // is the whole reason those contacts are being watched.
            root.dragSession = (report.start ?? root.fingers) === 4;
            root.dragOffset = 0;
            root.dragStartedAt = Date.now();
            root.flickSamples = [];
            if (root.dragSession) {
                root.noteFlickSample();
                root.dragStarted();
            }
            break;
        case "tap":
            // The tracker judged the contact a TAP (short, still): a
            // multi-finger tap, routed by the count that STARTED it. Not a
            // drag session -- nothing follows fingers here -- so no drag
            // signals fire and every listener stays untouched.
            root.active = false;
            root.dragSession = false;
            // The tap's OWN travel goes out with it, and the shell's guard
            // reads it: a tap whose gesture carried sideways travel is a
            // swipe's tail, whatever the tracker called it. (Left to the old
            // value, this would report the last frame of whatever gesture
            // came before.)
            root.htotal = report.htotal ?? root.htotal;
            root.hmoved = report.hmoved ?? root.hmoved;
            root.tapTriggered(report.start ?? 0);
            break;
        case "update":
            root.active = true;
            root.delta = report.dy ?? 0;
            root.total = report.total ?? root.total;
            root.htotal = report.htotal ?? root.htotal;
            root.hmoved = report.hmoved ?? root.hmoved;
            if (report.x !== undefined) root.xpos = report.x;
            if (report.y !== undefined) root.ypos = report.y;
            // Every frame that carries real sideways travel arms the shell's
            // tap guard, so "swiping left and right" and "a four-finger tap"
            // cannot be the same moment even if the gesture is finished as a
            // tap later on.
            //
            // On the ABSOLUTE path, not the signed sum: a soft swipe wanders
            // out and back and its signed total stays small while the hand
            // genuinely pushed sideways. Measured on this machine: a 1.4%
            // sideways push that curved back netted under 1% signed and slipped
            // through the old check, so the guard never armed and the tail tap
            // jumped the desktop.
            if (root.hmoved >= root.horizontalTapGuardRatio)
                root.lastHorizontalAt = Date.now();
            root.moved(report.dy ?? 0, root.xpos, root.ypos,
                report.fingers ?? root.fingers, report.start ?? root.fingers);
            if (root.dragSession) {
                root.noteFlickSample();
                // Downward only: this is a dismiss gesture, and a card that
                // flew up under an upward swipe would read as a bug.
                root.dragOffset = Math.max(0, root.total) * root.travelScale;
                root.dragMoved(root.dragOffset);
            }
            break;
        case "end":
            root.active = false;
            // The release carries the gesture's final travel, which the last
            // `update` may predate: a short fast flick puts most of its
            // distance in exactly those last few milliseconds. Without this a
            // 0.05 flick could be judged on 0.03 of movement and, with the
            // verdict taken on release speed, on a stale last sample.
            root.total = report.total ?? root.total;
            if (root.dragSession)
                root.noteFlickSample();
            root.gestureEnded(report.start ?? root.fingers);
            // Announce a real four-finger horizontal swipe BEFORE the drag
            // teardown: the shake detector only needs the ended gesture's
            // travel, and the vertical dismiss machinery below must not
            // swallow it (a horizontal swipe has ~zero vertical travel, so
            // `dismissed` would be false and nothing else would react).
            // `peak`, NOT `start`. The tracker corrects `start` to the peak
            // only when it decides a gesture was a TAP; for an "end" it keeps
            // whatever count happened to land first, and four fingers do not
            // land in the same millisecond -- three usually qualify first. So a
            // genuine four-finger swipe was arriving here as `start: 3`,
            // failing this gate, and horizontalSwipeEnded never fired AT ALL.
            // That is why the desktop pill stopped appearing for the swipe
            // and why no [edge] line was ever written: the signal never left
            // this object. `peak` is in every payload, is the count the tap
            // path already routes on, and is the only one of the three that
            // describes how many fingers the user actually used.
            if ((report.peak ?? report.start ?? root.fingers) === 4
                && Math.abs(root.htotal) >= root.horizontalSwipeRatio) {
                console.log(`[swipe] 4-finger horizontal travel=${root.htotal.toFixed(3)} peak=${report.peak} start=${report.start} dur=${report.dur_ms}ms`);
                root.horizontalSwipeEnded(root.htotal);
            } else {
                // Why a four-finger horizontal gesture did NOT qualify, with
                // the numbers that decided it. A gesture that silently fails
                // to reach the shell is indistinguishable from one that was
                // never wired up, which is exactly how the peak bug above
                // survived so long.
                console.log(`[swipe] end not a 4-finger horizontal: peak=${report.peak} start=${report.start} htotal=${root.htotal.toFixed(3)} need=${root.horizontalSwipeRatio} dur=${report.dur_ms}ms`);
            }
            root.finishDrag(true);
            break;
        case "cancel":
            root.active = false;
            root.gestureEnded(report.start ?? root.fingers);
            root.finishDrag(false);
            break;
        }
        // After the state machine has run, never before it: `active` and
        // `fingers` are what the compositor reads, and a publish that raced
        // ahead of the transition would describe the previous gesture.
        root.publishFingers(report.phase === "begin" || report.phase === "end"
            || report.phase === "tap" || report.phase === "cancel");
    }

    /// Add the current travel to the flick window, dropping samples that have
    /// aged out of it. Called once per update and once at release, so the last
    /// delta the tracker sends is not lost to the verdict.
    function noteFlickSample() {
        const now = Date.now();
        root.flickSamples.push({ t: now, total: root.total });
        while (root.flickSamples.length > 2
            && now - root.flickSamples[0].t > root.flickWindowMs)
            root.flickSamples.shift();
    }

    /// How fast the fingers were moving at the moment they lifted, in pad
    /// sweeps per second. Zero when the window holds only the landing point,
    /// which is the honest answer: nothing moved.
    function releaseSpeed() {
        const s = root.flickSamples;
        if (s.length < 2) return 0;
        const first = s[0];
        const last = s[s.length - 1];
        return (last.total - first.total) / (Math.max(1, last.t - first.t) / 1000);
    }

    function finishDrag(natural) {
        if (!root.dragSession) return;
        root.dragSession = false;
        if (!natural) {
            // A palm landed, or the device went away: never close on that.
            root.dragCancelled();
            root.dragOffset = 0;
            return;
        }
        const elapsed = Math.max(1, Date.now() - root.dragStartedAt);
        const average = root.total / (elapsed / 1000);
        // The release speed is the one that describes a flick; the average is
        // kept as the fallback for a gesture whose window never got a second
        // sample (a flick so short only the release reached us).
        const release = root.releaseSpeed();
        const speed = Math.max(average, release);
        const dismissed = root.total >= root.dismissRatio
            || (root.total >= root.flickRatio && speed >= root.flickSpeed);
        // One line per verdict, with the numbers behind it. Whether a flick
        // closed something is otherwise invisible from the outside, and the
        // difference between "too far" and "too slow" is the whole question
        // when a gesture is reported as not working.
        console.log(`[swipe] dismiss total=${root.total.toFixed(3)} avg=${average.toFixed(2)} release=${release.toFixed(2)} ${dismissed ? "close" : "snap back"}`);
        root.dragEnded(root.dragOffset, dismissed);
    }

    function reset() {
        root.active = false;
        root.total = 0;
        root.delta = 0;
        root.htotal = 0;
        root.xpos = -1;
        root.ypos = -1;
        root.dragSession = false;
        root.dragOffset = 0;
    }

    Process {
        id: tracker

        // Orphan-proofing, the honest way. The tracker used to be this
        // singleton's direct child; a popup app killed without cleanup left
        // its tracker orphaned but ALIVE, reparented to init -- and each
        // orphan still held the launch scripts' flock (children inherit
        // fds), which is how the task manager "stopped opening": every
        // launch waited out its lock timeout and gave up, silently. Three
        // orphans were found live. Quickshell has no detach option on
        // Process (launchdetached does not exist -- verified), so the child
        // is a bash that supervises the python reader and traps EXIT.
        //
        // The exec matters: an earlier revision wrote "exec python3", which
        // REPLACED bash with python -- the trap was destroyed with the shell
        // that owned it, and a shell restart left the old tracker running
        // (observed: orphan pid 50747 outlived its shell). Without exec,
        // bash outlives python, waits for it, and the trap cleans up the
        // group. For the hard case -- the shell itself dies without killing
        // children -- the pipe is the cleanup: python's stdout IS the pipe
        // to the shell, the first write after the shell's death raises
        // BrokenPipeError, python exits, wait returns, the trap fires.
        // The tracked counts. 3 is here because the shell routes a THREE-finger
        // tap to play/pause, and the helper only tracks counts in this set --
        // `if count not in self.finger_set: self.end()` -- so with "2,4" a
        // three-finger contact was ended before it ever began and the tap
        // could not exist. Nothing else changes: the four-finger swipe and the
        // two-finger bar swipe both gate on their own count downstream
        // (`=== 4`, `start !== 2`), so three fingers is tracked and then
        // ignored by both, and only the tap consumes it.
        command: ["bash", "-c", `trap 'kill -- "-$$" 2>/dev/null; pkill -P $$ 2>/dev/null' EXIT; python3 -u ${root.script} --fingers 2,3,4 & wait $!`]
        running: true

        // ── The tracker restarts itself ────────────────────────────────
        // `running: true` starts the process ONCE. When it exits, Quickshell
        // clears `running` and nothing puts it back: the singleton goes on
        // looking perfectly healthy -- `available` is still true from the
        // last time it reported, no property moves, nothing is logged -- while
        // no finger event reaches the shell at all. Every gesture on the
        // touchpad then silently does nothing.
        //
        // That is not hypothetical: the tracker was killed (by hand, while
        // swapping the script out) and never came back, and the symptom was
        // "three- and four-finger taps do not work" with a clean config, a
        // healthy shell, and a tracker that turned out to be provably
        // emitting perfect tap events -- to a file, from a second copy of the
        // same script, while the shell's own copy was dead on the floor.
        //
        // So the death is now an event with a consequence: restart after a
        // beat, and say so. The delay keeps a shell that is tearing the
        // tracker down on purpose from racing it back up, and the
        // consecutive-failure cap stops a genuinely broken script from
        // becoming a spawn loop -- in that case the shell says the tracker is
        // down instead of quietly pretending it is up.
        onExited: (exitCode) => {
            // No tracker: back to Hyprland's gesture, and say so, so a popup
            // is never left with a swipe that does nothing. The reset is the
            // original behaviour and stays -- a half-finished gesture must not
            // survive into the next one.
            root.available = false;
            root.reset();
            root.fastExits += 1;
            if (root.fastExits > 5) {
                console.error(`[touchpad] tracker gave up after ${root.fastExits} fast exits -- gestures are OFF until the config reloads`);
                root.down = true;
                return;
            }
            console.warn(`[touchpad] tracker exited (${exitCode}), restarting`);
            // Bare id, NOT `root.restartDelay`: an id is not a property, so
            // reaching it through `root` yields undefined. The first version
            // of this line did exactly that and every tracker exit threw a
            // TypeError instead of restarting anything.
            restartDelay.restart();
        }


        // The tracker names the device it settled on before it starts reading,
        // and that line is also the proof it is working: only then is it safe
        // to hand the swipe over from Hyprland's own gesture.
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: line => {
                if (!line) return;
                root.note = line;
                if (line.startsWith("tracking ")) {
                    root.available = true;
                    // It is talking: give it the settle window before any
                    // liveness check is allowed to judge it.
                    root.settleUntil = Date.now() + 20000;
                    root.silentSince = 0;
                    // It reported in, so it is alive: clear the failure state
                    // a previous crash loop left behind.
                    root.fastExits = 0;
                    root.down = false;
                }
            }
        }

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => root.consume(line)
        }

        // The process is gone: back to Hyprland's gesture, and say so, so a
        // popup is never left with a swipe that does nothing.
        //
        // The RESTART lives in the `onExited` above rather than here, because
        // `running: true` starts a Process exactly once: when the tracker
        // exits, Quickshell clears `running` and nothing ever set it back.
        // The singleton then goes on looking perfectly healthy -- `available`
        // was true from the last report, no property moves, nothing is logged
        // -- while no finger event reaches the shell at all, and every
        // gesture on the touchpad silently does nothing.
        //
        // That is not hypothetical. The tracker was killed once while its
        // script was being swapped, never came back, and the symptom was
        // "three- and four-finger taps do not work at all" against a config
        // that loaded clean and a shell with no errors in it -- while a second
        // copy of the same script, run by hand, was emitting perfect tap
        // events to a file. The gestures were working. Nothing was listening.
    }
}
