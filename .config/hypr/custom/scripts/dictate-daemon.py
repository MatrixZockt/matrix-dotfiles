#!/usr/bin/env python3
"""
Hold SUPER alone to dictate. Read the keyboard below the compositor.

WHY THIS IS NOT A HYPRLAND BIND
    Every bind on SUPER in Hyprland fires for chords as well: `ignore_mods`
    matches SUPER+Q too, and the `long_press` flag of this build's Lua binding
    is dropped on the floor (it registers as a plain bind -- verified with
    hyprctl). So a bind either recorded through every SUPER shortcut or never
    fired. Neither is acceptable: SUPER+Q closes a window, SUPER+drag moves one,
    and a SUPER tap opens search.

    This reads /dev/input/event* directly instead, which is the only place that
    can see "SUPER is down and NOTHING ELSE is". Nothing is bound, so nothing
    about SUPER changes for any other gesture -- this process only observes.

THE GESTURE, and why it is instant
    * SUPER goes down          -> recording starts IMMEDIATELY (audio from the
                                 very first syllable, no waiting to find out
                                 whether this is a hold).
    * any other key, a CLICK on a mouse, a WHEEL, or a multi-finger
      touch                    -> cancelled: recorder killed, no pill, no text.
                                 The chord or gesture goes to the compositor
                                 untouched, which is the whole point of
                                 watching below it.
    * still held, alone, after ARM_MS -> ARMED: the island's pill appears and
                                 starts moving with the microphone.
      ARM_MS is the fallback, not the only way in: a hold of any length arms
      as soon as the microphone hears a voice (SPEECH_LEVEL), so pressing
      SUPER and talking shows the pill immediately instead of half a beat
      after the person has already decided it did nothing.
    * SUPER released while armed      -> stop, transcribe, type the words.

    So the latency that matters (the first word) is zero, and the decision that
    matters (is this a chord or is this speech) is made while the user is still
    opening their mouth. A chord pressed slowly -- hold SUPER, think, press Q --
    arms the pill and then cancels it the instant Q arrives, typing nothing.

    POINTERS ARE WATCHED TOO, and that is not decoration. SUPER on this desktop
    is also the modifier for things that press no key: a four-finger swipe to
    the next desktop, a click on the bottom pill, a scroll over the bar, a
    SUPER+drag. The first version read only keyboards, so those holds looked
    exactly like "SUPER held alone" -- the swipe armed the pill and, on
    release, transcribed whatever the microphone had heard and pasted it into
    the    desktop the swipe had just landed on. Reported 2026-11-25. The mouse
    and the touchpad are read now; a wheel, three or more fingers on the pad,
    or a click on a real MOUSE cancels the hold.

    A press on the PAD does not cancel, and that distinction is load-bearing:
    the first version cancelled on any BTN_LEFT, and a palm or a thumb resting
    on this laptop's clickpad fires exactly that in the middle of a sentence.
    Four holds on 2026-11-25 died that way, ~3-5s in with the microphone meter
    at 0.6 -- real speech, thrown away. The pad and its "Mouse" sibling node
    are therefore told apart by device NAME and their clicks are ignored.

STATE FOR THE SHELL
    $XDG_RUNTIME_DIR/ii-dictate/status.json -- {"state": "...", "level": 0..1}
    written atomically, and read by services/Dictation.qml, which the island's
    pill follows. States: "idle", "recording" (armed, level live),
    "transcribing" (words are being worked out). While either of the two real
    states is running the file also carries "lang": the two-letter code of the
    language whisper recognised this dictation in, so the bar can say which one
    it is hearing. It is absent until the first words have come back (nothing
    has been recognised yet), and the file it comes from is deleted when a new
    hold begins, so one dictation's German never labels the next one.

No dependencies: /sysfs device discovery by hand, raw evdev reads, and the
existing dictate.sh for the whisper/typing half.
"""

import array
import errno
import json
import math
import os
import queue
import select
import signal
import struct
import subprocess
import sys
import threading
import time

HOME = os.path.expanduser("~")
DATA = os.path.join(HOME, ".local/share/ii-dictate")
STATE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "ii-dictate")
STATUS = os.path.join(STATE, "status.json")
LOG = os.path.join(STATE, "daemon.log")
DICTATE = os.path.join(HOME, ".config/hypr/custom/scripts/dictate.sh")

# Long enough that an ordinary SUPER press is not a dictation.
#
# This was 300ms, which measured SUPER taps here (60-120ms) cleared comfortably.
# What it did not survive is what the key is actually used for: pressing SUPER
# to open the search panel, or holding it while reaching for a chord, sits the
# key down for 300-650ms. daemon.log on 2026-11-25 shows four arming events in
# twelve seconds, every one of them a 0.47-0.64s press with no speech in it --
# "every time I press the super button it transcribes".
#
# 700ms is above every measured tap and still short enough that the pill is on
# screen before the first sentence is over. The RECORDING is not delayed by it
# (see Recorder: capture starts on the press), so a longer threshold costs no
# audio -- it only moves the moment the hold is believed to be speech.
ARM_MS = int(os.environ.get("II_DICTATE_ARM_MS", "700"))
# A hold shorter than this is not worth sending to whisper even if armed.
MIN_RECORD_S = float(os.environ.get("II_DICTATE_MIN_S", "0.35"))

# ── Is anybody actually talking? ────────────────────────────────────────────
#
# One number answers both questions this daemon has to get right on a hold:
# "show me the pill" and "was that speech at all".
#
# Reported 2026-11-26: "i keep the super button pressed and it does nothing".
# The daemon log of those attempts is five holds of 0.3-0.5 s, every one of them
# carrying nothing but room tone, and every one ending in "cancelled by key 31"
# -- the first letter of the complaint they started TYPING because the screen
# had shown them nothing. The 700 ms arm gate was the whole reason: a hold is
# recorded from the press, but the pill only appears when the gate opens, so
# the first second of every attempt looked exactly like a dead shortcut.
#
# So the gate keeps its job (a SUPER tap, and SUPER held while reaching for the
# launcher, stay silent) and gains a second way through: SHORT of 700 ms the
# pill appears as soon as the microphone hears a voice. Talk and you see it;
# say nothing and nothing flashes. Measured here: room tone reads 0.09-0.17 on
# this meter, ordinary speech 0.55-0.66, and a key click or a palm is one block
# of something in between -- which is why it takes a few blocks, not one.
SPEECH_LEVEL = float(os.environ.get("II_DICTATE_SPEECH_LEVEL", "0.32"))
# 50 ms blocks of the capture: ~150 ms of voice arms early, and a take needs
# ~250 ms of it somewhere to be worth transcribing. The second number is the
# answer to a different bug: 0.9 s of nothing but a key click was sent to
# whisper, which (with its vocabulary prompt) answered "Higgsfield" and pasted
# it into the middle of a sentence. A take with no sustained speech in it is
# now dropped here, before a byte is sent.
SPEECH_BLOCKS_ARM = int(os.environ.get("II_DICTATE_SPEECH_BLOCKS_ARM", "3"))
MIN_VOICED_BLOCKS = int(os.environ.get("II_DICTATE_MIN_VOICED", "4"))

# How long the capture keeps running after the key comes up.
#
# A syllable does not end on the same millisecond as the key. The last word of
# a sentence is the one a release lands on, and at the release the audio of it
# is still travelling: PipeWire has it in its graph, pw-record has it in its own
# output buffer, and the pipe has a block this process has not read yet. Cutting
# the capture the instant SUPER goes up dropped that tail -- reported as "my
# last word is not being heard even though I hold the key through it". A beat of
# 150ms is invisible next to a whisper request, and it is the difference between
# a sentence that ends on its last word and one that does not.
RELEASE_GRACE_S = float(os.environ.get("II_DICTATE_RELEASE_GRACE_S", "0.15"))

# ── Transcribing WHILE the user talks ───────────────────────────────────────
# Whisper is fast per second of audio, but the whole clip used to be handed over
# only after the key came up, so the wait grew with the dictation: measured on
# this machine, 15s came back in 0.7s and 240s in 2.9s. That is the "it lags
# when I give it a lot of input" report -- the machine was not slow, it simply
# started working when the talking stopped.
#
# So the recorder now cuts the audio at PAUSES and sends each piece off to the
# warm server as it goes. At release only the tail is left (a few seconds), and
# the wait is roughly constant whatever the length of the dictation.
#
# The cut has to land in silence, or whisper is handed half a word: QUIET_RMS is
# well under speech (measured here: speech 0.02-0.25, a quiet room 0.005-0.01),
# and a cut needs QUIET_BLOCKS x 100ms of it. CHUNK_MAX_S is the backstop for
# someone who never pauses -- 30s is also whisper's own window, so cutting there
# costs it nothing.
QUIET_RMS = float(os.environ.get("II_DICTATE_QUIET_RMS", "0.012"))
QUIET_BLOCKS = int(os.environ.get("II_DICTATE_QUIET_BLOCKS", "3"))
CHUNK_MIN_S = float(os.environ.get("II_DICTATE_CHUNK_MIN_S", "4.0"))
CHUNK_MAX_S = float(os.environ.get("II_DICTATE_CHUNK_MAX_S", "30.0"))

# ── The pill's meter ────────────────────────────────────────────────────────
# dBFS window that maps to an empty and a full bar. Calibrated on this machine's
# own dictations, not on theory: median speech lands at -17..-21 dBFS, louder
# syllables peak near -6, and a still room sits around -38. The ceiling is where
# the bar is allowed to reach the top -- a raised voice, not a normal sentence.
# FLOOR_DB is negative, so `db - FLOOR_DB` is the distance above the floor.
FLOOR_DB = float(os.environ.get("II_DICTATE_METER_FLOOR_DB", "-42.0"))
CEIL_DB = float(os.environ.get("II_DICTATE_METER_CEIL_DB", "-4.0"))
# Smoothing per 100ms block: attack, release. The release is deliberately
# quicker than the attack, so the gaps between words read as dips instead of
# leaving the bar where the loudest syllable put it.
RISE = 0.6
FALL = 0.45

META_KEYS = {125, 126}            # KEY_LEFTMETA, KEY_RIGHTMETA


# Which source to capture. Same config file and same key as dictate.sh, so a
# machine with two microphones is configured in one place.
def _config_mic():
    if os.environ.get("MIC"):
        return os.environ["MIC"]
    path = os.path.join(HOME, ".config/ii-dictate.conf")
    try:
        for line in open(path):
            line = line.split("#", 1)[0].strip()
            if line.startswith("MIC="):
                return line.split("=", 1)[1].strip().strip('"\'')
    except OSError:
        pass
    return ""


MIC = _config_mic()


def resolve_source(name):
    """Turn a source NAME into the node id pw-record actually listens to.

    Measured here 2026-11-09: `pw-record --target <name>` accepts the name,
    exits 0, and then records the DEFAULT source -- `pactl list source-outputs`
    even reports the name back, so the mistake is invisible from outside and
    looks exactly like a microphone that hears nothing. The numeric id does the
    right thing. Hence this lookup, and the id (or nothing) passed to pw-record.
    """
    if not name:
        return ""
    if name.isdigit():
        return name
    try:
        out = subprocess.run(["pactl", "list", "short", "sources"],
                             capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        return ""
    for line in out.splitlines():
        cols = line.split("\t")
        if len(cols) >= 2 and cols[1] == name:
            return cols[0]
    say("source %r not found, using the default" % name)
    return ""


SOURCE = resolve_source(MIC)
MOUSE_BUTTONS = set(range(0x110, 0x118))   # BTN_LEFT .. BTN_TASK
BTN_FIRST, BTN_LAST = 0x100, 0x15f        # BTN_MISC .. BTN_? -- the whole range
EV_SYN, EV_KEY, EV_REL, EV_ABS = 0, 1, 2, 3
REL_WHEEL, REL_HWHEEL = 8, 6
# Multitouch, on a touchpad: the slot being written, where a contact starts and
# ends, and where it is. A contact that has a tracking id is a finger DOWN.
ABS_MT_SLOT, ABS_MT_TRACKING_ID = 0x2f, 0x39
TOUCH_BITS = {ABS_MT_SLOT, ABS_MT_TRACKING_ID, 0x35, 0x36}   # + POSITION_X/Y


def wav_container(pcm, rate=16000):
    """A valid 16-bit mono WAV around raw PCM: 44 bytes of header.

    ffmpeg can also do this, and did, at ~70-90ms a go -- on the release path,
    between letting go of the key and the words. The header is trivial and the
    daemon already has the bytes, so it is built here instead; whisper.cpp
    decodes the same audio either way.
    """
    size = len(pcm)
    header = (b"RIFF" + struct.pack("<I", 36 + size) + b"WAVEfmt "
              + struct.pack("<IHHIIHH", 16, 1, 1, rate, rate * 2, 2, 16)
              + b"data" + struct.pack("<I", size))
    return header + pcm


def pcm_db(pcm):
    """Mean level in dBFS, from the capture itself.

    This is the number the silence gate compares against -50 dB (dictate.sh used
    `ffmpeg -af volumedetect` for it, measured here at 74-266ms per dictation).
    Sampled every 16th sample rather than every one: a mean level does not need
    every sample, and a full Python loop over a 4-minute dictation would cost
    more than the ffmpeg call it replaces.
    """
    count = len(pcm) // 2
    if count == 0:
        return None
    step = 16 if count > 32000 else 1
    values = array.array("h", pcm[:count * 2])[::step]
    if not values:
        return None
    total = 0.0
    for value in values:
        total += value * value
    mean_square = total / len(values)
    if mean_square <= 0:
        return -120.0
    return 20.0 * math.log10(math.sqrt(mean_square) / 32768.0)


def say(*parts):
    line = "%s %s" % (time.strftime("%H:%M:%S"), " ".join(str(p) for p in parts))
    try:
        with open(LOG, "a") as f:
            f.write(line + "\n")
    except OSError:
        pass


# ── device discovery ────────────────────────────────────────────────────────
# /proc/bus/input/devices carries each device's KEY/ABS/REL bitmaps; a bit says
# whether this device can produce that code at all. Both halves of "SUPER held
# alone" are read from here: keyboards (for SUPER and chords) and pointers
# (for clicks, wheels and swipes).
def device_blocks():
    try:
        text = open("/proc/bus/input/devices").read()
    except OSError:
        return []
    blocks = []
    for block in text.split("\n\n"):
        info = {"hand": [], "keys": [], "abs": [], "rel": [], "name": ""}
        for line in block.splitlines():
            if line.startswith("H: Handlers="):
                info["hand"] = line.split("=", 1)[1].split()
            elif line.startswith("B: KEY="):
                info["keys"] = line.split("=", 1)[1].split()
            elif line.startswith("B: ABS="):
                info["abs"] = line.split("=", 1)[1].split()
            elif line.startswith("B: REL="):
                info["rel"] = line.split("=", 1)[1].split()
            elif line.startswith("N: Name="):
                info["name"] = line.split("=", 1)[1].strip().strip('"')
        blocks.append(info)
    return blocks


def bitmap(words):
    """Decode one `B: KEY=`/`B: ABS=` word list into code numbers."""
    bits = set()
    for i, word in enumerate(reversed(words or [])):
        try:
            value = int(word, 16)
        except ValueError:
            continue
        for b in range(64):
            if value >> b & 1:
                bits.add(i * 64 + b)
    return bits


def event_node(hand):
    return next((h for h in (hand or []) if h.startswith("event")), None)


def is_virtual(name):
    # A device that exists only to INJECT events is not the user pressing them.
    # ydotool delivers a sentence as Ctrl+V through one of these, and wtype
    # types it character by character through another, and both look exactly
    # like a keyboard from here. That was fatal in practice: a sentence still
    # being delivered while SUPER was already down for the next one arrived as
    # a "chord", so the new recording was stopped -- reported as the button
    # being let go even while it was held. Skipping them also means a dictation
    # can never be started or cancelled by our own typing. The real keyboard is
    # still watched, so SUPER itself is unaffected.
    return bool(name) and any(word in name.lower() for word in VIRTUAL_DEVICES)


def key_bitmaps():
    """Keyboards: only devices that can produce SUPER are opened."""
    found = []
    for info in device_blocks():
        if not info["hand"] or not info["keys"]:
            continue
        if is_virtual(info["name"]):
            say("ignoring virtual keyboard", info["name"])
            continue
        event = event_node(info["hand"])
        if not event:
            continue
        bits = bitmap(info["keys"])
        if bits & META_KEYS:
            found.append(("/dev/input/" + event, bits))
    return found


def trackpad_family(name):
    """The name a touchpad SHARES with its mouse-emulation node.

    A clickpad exposes two nodes with the same vendor prefix --
    "... 06CB:CF0F Touchpad" (multitouch) and "... 06CB:CF0F Mouse" (relative
    motion, BTN_LEFT). Only the first has ABS_MT bits, so matching on those
    alone would call the second one a mouse and let a palm press there cancel
    a dictation. Both are the pad; the name is what says so.
    """
    low = (name or "").lower()
    for tail in (" touchpad", " mouse", " touchscreen"):
        if low.endswith(tail):
            return low[:-len(tail)]
    return low


def pointer_devices():
    """Mice and touchpads: everything a click, a wheel or a swipe can come from.

    Opening these is what lets a gesture cancel a hold -- see POINTERS in the
    module docstring. Each entry is (path, kind, multitouch): kind is
    "touchpad" for the pad AND its mouse-emulation node (a click there is a
    palm resting on the machine, not a shortcut -- see the click rule in the
    loop), "mouse" for anything else; multitouch says whether the node carries
    ABS_MT contacts, which only the pad does, so a mouse can never look like a
    three-finger swipe.
    """
    blocks = device_blocks()
    pads = {trackpad_family(info["name"]) for info in blocks
            if bitmap(info["abs"]) & TOUCH_BITS}
    found = []
    for info in blocks:
        if not info["hand"] or is_virtual(info["name"]):
            continue
        keys, absb, relb = (bitmap(info["keys"]), bitmap(info["abs"]),
                            bitmap(info["rel"]))
        touch = bool(absb & TOUCH_BITS)
        if not (keys & MOUSE_BUTTONS or touch
                or relb & {REL_WHEEL, REL_HWHEEL}):
            continue
        event = event_node(info["hand"])
        if event:
            kind = ("touchpad" if trackpad_family(info["name"]) in pads
                    else "mouse")
            found.append(("/dev/input/" + event, kind, touch))
    return found


# ── status file ─────────────────────────────────────────────────────────────
# Injected keys are not the user's fingers, and the delivery of a sentence is a
# Ctrl+V chord: on this desktop CTRL + SUPER + V opens the volume mixer. So a
# sentence landing while SUPER is already down for the next one opened that
# window instead of pasting. dictate.sh waits for SUPER to come up before it
# delivers anything; this is the one bit it needs to do that, kept next to the
# status file for the same reason (it is small, and it is written on change).
VIRTUAL_DEVICES = ("ydotoold", "wtype", "uinput", "virtual")
SUPER_FILE = os.path.join(STATE, "super")
# What the warm server decided the audio was, written by dictate.sh next to the
# transcript it produced. Not one of ours: we only fold it into status.json, so
# the shell has one file to poll and one place the answer can come from.
LANG_FILE = os.path.join(STATE, "language.json")


def write_super(down):
    tmp = SUPER_FILE + ".tmp"
    try:
        with open(tmp, "w") as f:
            f.write("down" if down else "up")
        os.replace(tmp, SUPER_FILE)
    except OSError:
        pass


# ── WHAT is running, counted instead of overwritten ─────────────────────────
# The state the pill follows used to be one string that whoever wrote last won.
# A dictation is not one thing at a time, though: a sentence is still being
# delivered while the next hold is already recording, and the older delivery's
# final "idle" then blanked the pill while the microphone was open. The state is
# derived from COUNTED tasks now, so overlapping work cannot end another's, and
# a cancelled hold cannot leave a phantom "transcribing" behind.
#
# The timestamp is refreshed by a heartbeat for as long as anything is running.
# The shell treats a status older than 2s as idle -- the rule that keeps a
# daemon which died mid-dictation from leaving a pill on screen forever -- so
# every blocking spell here (stopping the recorder, a chunk still in whisper,
# ffmpeg, a screen grab) used to age the file out and take the tell with it.
# Measured: the pill went out in the middle of the wait after the key came up,
# and the transcribing state that followed was a flash nobody could read. No
# writer blocks for longer than a heartbeat now, so the state is true for as
# long as it is shown.
_status_lock = threading.Lock()
_tasks = {"recording": 0, "transcribing": 0}
_level = 0.0
_last_level_write = 0.0


def _read_language():
    """The language the last words came back in, or "" if there are none yet.

    Read, not remembered: dictate.sh writes this file from a separate process
    (one per chunk, one for the tail) and the shell's copy has to follow
    whatever the LATEST piece of audio was recognised in. A value that is
    missing, half-written or unreadable is simply no language -- the bar then
    shows no tag, which is also the honest answer.
    """
    try:
        with open(LANG_FILE) as f:
            return str(json.load(f).get("lang") or "")
    except (OSError, ValueError, AttributeError):
        return ""


def clear_language():
    """Forget the previous dictation's language. Called when a hold begins."""
    try:
        os.unlink(LANG_FILE)
    except OSError:
        pass


def _write_locked(now):
    """Write status.json. The caller holds _status_lock."""
    state = ("recording" if _tasks["recording"] > 0
             else "transcribing" if _tasks["transcribing"] > 0
             else "idle")
    payload = {
        "state": state,
        "level": round(_level if state == "recording" else 0.0, 3),
        "ts": round(now, 3),
    }
    # Only while something is really running: an idle file that still named a
    # language would make the bar's tag outlive the dictation it describes.
    if state != "idle":
        lang = _read_language()
        if lang:
            payload["lang"] = lang
    payload = json.dumps(payload)
    tmp = STATUS + ".tmp"
    try:
        with open(tmp, "w") as f:
            f.write(payload)
        os.replace(tmp, STATUS)
    except OSError:
        pass


def set_task(task, running):
    """Begin or end one piece of work. Writes only when the state changes."""
    with _status_lock:
        before = _tasks[task]
        _tasks[task] = max(0, before + (1 if running else -1))
        if _tasks[task] != before:
            _write_locked(time.time())


def set_level(level):
    """The live meter: one write per 50ms, the same rate the recorder emits."""
    global _level, _last_level_write
    now = time.time()
    _level = level
    with _status_lock:
        if _tasks["recording"] <= 0:
            return
        if now - _last_level_write < 0.05:
            return
        _last_level_write = now
        _write_locked(now)


def idle():
    """Nothing is running: drop every task and say so once."""
    with _status_lock:
        _tasks["recording"] = 0
        _tasks["transcribing"] = 0
        _write_locked(time.time())


# ── whisper server, only while a hold is live ───────────────────────────────
# The warm server holds the model and its CUDA context (about 1 GB). It used
# to sit loaded around the clock and was only unloaded after five idle
# minutes. Now it starts when SUPER goes down and stops again as soon as the
# hold's transcription has finished: no idle server, no idle timer. A single
# worker thread sends the systemctl calls in order so a very short hold never
# races its own start with a stop.
_server_lock = threading.Lock()
_server_state = {"holds": 0, "deliveries": 0, "want": "stopped"}
_server_commands = queue.Queue()


def _server_worker():
    while True:
        verb = _server_commands.get()
        try:
            subprocess.run(["systemctl", "--user", verb, "dictate-server.service"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                           timeout=15)
        except Exception as exc:
            say("server %s failed:" % verb, exc)


def _server_update_locked():
    """Start the server while a hold/delivery is live, stop it when both end.

    Called with _server_lock held.
    """
    want = "running" if (_server_state["holds"] > 0
                          or _server_state["deliveries"] > 0) else "stopped"
    if want == _server_state["want"]:
        return
    _server_state["want"] = want
    _server_commands.put("start" if want == "running" else "stop")
    say("server %s (%d hold(s), %d delivery(ies))" % (
        want, _server_state["holds"], _server_state["deliveries"]))


def server_hold_start():
    with _server_lock:
        _server_state["holds"] += 1
        _server_update_locked()


def server_hold_end():
    with _server_lock:
        _server_state["holds"] = max(0, _server_state["holds"] - 1)
        _server_update_locked()


def server_delivery_start():
    with _server_lock:
        _server_state["deliveries"] += 1
        _server_update_locked()


def server_delivery_end():
    with _server_lock:
        _server_state["deliveries"] = max(0, _server_state["deliveries"] - 1)
        _server_update_locked()


def heartbeat():
    """Keep the timestamp fresh while anything is running.

    A separate thread on purpose: the reader is the shell and the writers are
    several threads, any one of which can block for a second or two while the
    others are still working. This is the one writer that never does.
    """
    while True:
        time.sleep(0.25)
        with _status_lock:
            if _tasks["recording"] > 0 or _tasks["transcribing"] > 0:
                _write_locked(time.time())


# ── recorder ────────────────────────────────────────────────────────────────
class Recorder(threading.Thread):
    """parec straight into memory, metering as it goes.

    Reading the capture ourselves (rather than letting the shell read a file
    after the fact) is what makes the pill move: the same bytes that will be
    transcribed are the ones the level comes from, so the animation cannot be
    out of step with what is being recorded.
    """

    def __init__(self):
        super().__init__(daemon=True)
        self.proc = None
        # One flat buffer, not a list of reads: a cut hands over everything
        # after `cut_at`, and an index into a bytearray is the only way to say
        # that without copying the whole recording on every 100ms block.
        self.buf = bytearray()
        self.cut_at = 0
        self.total = 0
        self.stop_flag = threading.Event()
        self.level = 0.0
        # Every smoothed level this hold produced, for the one-line summary in
        # the log when it ends. Numbers only -- never the words.
        self.levels = []
        # ── the meter's own window, per recording ─────────────────────────
        # A fixed dBFS window assumed the input was exactly as loud as the one
        # it was calibrated on. A quieter source -- another mic, a remapped
        # one, a lower PipeWire gain -- then left every bar parked at the
        # floor while transcription still worked perfectly, which on screen
        # reads as "the meter is broken". So the window follows THIS hold: the
        # floor chases the quietest block, the peak rides the loudest, and the
        # bar is drawn between those two. Speech spans the pill whatever the
        # input gain happens to be, and a raised voice still has somewhere to
        # go because the peak decays.

        self.started = time.time()
        # ── the pieces already sent off, and who sends them ──────────────
        # `parts` are the words that came back for the chunks ahead of the
        # tail, in order. A single worker thread per recording keeps them
        # ordered (the server is one model, one request at a time anyway) and
        # keeps this thread's only job reading the microphone.
        self.jobs = queue.Queue()
        self.parts = []
        self.parts_lock = threading.Lock()
        # END OF THE AUDIO A CHUNK HAS ACTUALLY RETURNED, in bytes. It is what
        # the tail starts at, and it only moves when a chunk's words are in:
        # a piece that was cut but whose request never ran is handed back to the
        # tail instead (see stop()), which is what lets the release stop waiting
        # for work nobody needs any more.
        self.done_at = 0
        # Set on release. The worker finishes the request it is inside -- the
        # server is one model, so a second request would only queue behind it --
        # and then drops everything still waiting in the queue.
        self.stopping = False
        # False the moment any chunk fails to come back: a missing piece would
        # silently delete a sentence, so the release falls back to transcribing
        # the WHOLE capture instead. Slower, never wrong.
        self.chunks_ok = True
        self.worker = threading.Thread(target=self._work, daemon=True)
        self.worker.start()
        self.quiet_run = 0
        self.cut_loud = False
        # 50 ms blocks of this hold that carried a VOICE (see SPEECH_LEVEL). What
        # arms the pill early and what decides a take is worth sending.
        self.voiced = 0
        # Wall clock after which a stopping run() may finally leave its read
        # loop. Set by stop(); see the drain note in run().
        self.drain_until = 0.0

    def run(self):
        # A hold shorter than this thread's startup is already over before
        # pw-record exists. Do not spawn a recorder nobody will stop: that
        # race left two leaked pw-record processes running for hours.
        if self.stop_flag.is_set():
            return
        # pw-record, not parec: parec on this machine exits without an error and
        # without a single byte of audio (tested from the default source, a named
        # source and a null-sink monitor), which silently transcribes silence.
        self.proc = subprocess.Popen(
            ["pw-record", "--rate", "16000", "--channels", "1", "--format", "s16",
             *(["--target", SOURCE] if SOURCE else []), "-"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        # ── READ UNTIL END OF FILE, NOT UNTIL THE FLAG ────────────────────
        #
        # This used to be `while not self.stop_flag.is_set()`, which left the
        # loop between two reads the instant SUPER came up. Everything already
        # spoken but not yet read -- the block in hand, the ones behind it in
        # the pipe, whatever pw-record had buffered -- was then dropped, and
        # `self.total` never counted it, so the release handed whisper a
        # sentence that ended early. The flag now only tells stop() to close the
        # capture: this loop keeps reading until the pipe reports EOF, which is
        # the only signal that says "all of it is in self.buf".
        while True:
            data = self.proc.stdout.read(1600)   # 50ms at 16kHz mono s16
            if not data:
                break
            self.buf += data
            self.total += len(data)
            rms = 0.0
            if len(data) >= 2:
                count = len(data) // 2
                # Decode as signed 16-bit; sum of squares without numpy.
                values = struct.unpack("<%dh" % count, data[:count * 2])
                rms = math.sqrt(sum(v * v for v in values) / count) / 32768.0
            # The level the pill draws, in dBFS -- and the reason this is not
            # `(rms * 12) ** 0.6` any more. That curve crossed 1.0 at about
            # -25 dBFS, and this microphone records ORDINARY conversation at a
            # median of -17 to -21 dBFS (measured over the saved dictations),
            # so the bar sat pinned at maximum for every word and the meter
            # said nothing. Reported as "it keeps being at max even if I'm not
            # screaming".
            #
            #   -42 dBFS (still room) .. -4 dBFS (a raised voice) -> 0 .. 1
            #
            # Measured on the saved dictations with this window and the
            # smoothing below: pauses ~0.10, normal speech around 0.55-0.6,
            # emphasised syllables ~0.75, and no block at all pinned at 1.0 for
            # a normal sentence. The 1.2 exponent is a gentle tilt, not another
            # log: it keeps quiet speech from hugging the floor without
            # squashing the top.
            db = 20.0 * math.log10(rms) if rms > 1e-6 else -90.0
            # The fixed window, as measured against this machine's own saved
            # dictations (still room ~-38, speech -17..-21, peaks ~-6). Two
            # adaptive versions were tried on the way here -- one chasing the
            # recording's own floor, one centring on the loudest block -- and
            # both made a SILENT room read 0.5-0.65, which is a meter that says
            # "something is happening" when nothing is. The calibration was
            # never the problem; nothing here needs to fight the input gain.
            shaped = min(1.0, max(0.0, (db - FLOOR_DB) / (CEIL_DB - FLOOR_DB))) ** 1.2
            # Rises quickly, falls a little slower: a syllable should show up
            # immediately, a gap between words should read as a dip rather than
            # leaving the bar parked where the loudest moment put it.
            weight = RISE if shaped > self.level else FALL
            self.level = self.level * (1.0 - weight) + shaped * weight
            self.levels.append(self.level)
            if self.level >= SPEECH_LEVEL:
                self.voiced += 1
            set_level(self.level)
            self._maybe_cut(rms)
            # The backstop for a capture that will not end on its own (a
            # pw-record that ignored SIGINT): stop() has already given up on
            # waiting by now, so leaving is better than hanging a dictation.
            if self.stop_flag.is_set() and time.time() > self.drain_until:
                break
        # Never leave the capture process behind, whatever path left the loop.
        try:
            if self.proc is not None and self.proc.poll() is None:
                self.proc.terminate()
                try:
                    self.proc.wait(timeout=1.0)
                except subprocess.TimeoutExpired:
                    self.proc.kill()
        except Exception:
            pass

    # ── cutting the recording into pieces as it arrives ──────────────────
    def _maybe_cut(self, rms):
        """Hand off everything up to now if this is a good place to cut.

        A good place is a PAUSE: QUIET_BLOCKS of consecutive quiet blocks, not a
        single quiet one -- a closed mouth between two syllables is 30ms, and
        cutting there splits a word across two whisper requests. CHUNK_MIN_S
        keeps the requests worth making, CHUNK_MAX_S is the backstop for speech
        that never pauses.
        """
        if rms < QUIET_RMS:
            self.quiet_run += 1
        else:
            self.quiet_run = 0
            self.cut_loud = True
        since = self.total - self.cut_at
        if since < int(16000 * 2 * CHUNK_MIN_S):
            return
        # Nothing but room tone so far: there are no words to chew on.
        if not self.cut_loud:
            return
        if self.quiet_run >= QUIET_BLOCKS or since >= int(16000 * 2 * CHUNK_MAX_S):
            self._cut()

    def _cut(self):
        start = self.cut_at
        blob = bytes(self.buf[self.cut_at:self.total])
        self.cut_at = self.total
        self.cut_loud = False
        self.quiet_run = 0
        path = os.path.join(STATE, "chunk-%d-%03d.wav" % (
            int(time.time() * 1000), threading.get_ident() % 1000))
        try:
            with open(path, "wb") as f:
                f.write(wav_container(blob))
        except OSError as exc:
            self.chunks_ok = False
            say("chunk write failed:", exc)
            return
        # The level travels with the piece so dictate.sh does not have to spawn
        # ffmpeg to measure the same audio again (see pcm_db).
        self.jobs.put((path, start, self.total, pcm_db(blob)))

    def _work(self):
        """Transcribe queued chunks, in order, until stop() sends None."""
        while True:
            job = self.jobs.get()
            if job is None:
                return
            path, _start, end, level = job
            # The key is already up: this piece never started, so its audio is
            # being sent as part of the tail instead (stop() measured the tail
            # from the last chunk that really came back). Transcribing it now
            # would only add its ~1 s to the wait after the release.
            if self.stopping:
                try:
                    os.unlink(path)
                except OSError:
                    pass
                continue
            t0 = time.time()
            text = ""
            try:
                env = dict(os.environ)
                if level is not None:
                    env["II_AUDIO_DB"] = "%.1f" % level
                done = subprocess.run(["bash", DICTATE, "chunk", path],
                                      capture_output=True, text=True, timeout=120,
                                      env=env)
                if done.returncode == 0:
                    text = done.stdout.strip()
                else:
                    # The exit code, not the emptiness, is the failure signal: a
                    # piece cut between two sentences can honestly transcribe to
                    # nothing, and that must not cost the other pieces.
                    self.chunks_ok = False
            except Exception as exc:
                self.chunks_ok = False
                say("chunk failed:", exc)
            if text:
                with self.parts_lock:
                    self.parts.append(text)
            # Consumed either way: empty words still mean the audio is done with.
            self.done_at = end
            # The text itself is never written to the log: transcripts are not
            # saved anywhere on this machine, including the runtime log.
            say("chunk %.1fs transcribed in %d ms: %d char(s)" % (
                max(0, (os.path.getsize(path) - 44)) / 32000.0 if os.path.exists(path) else 0,
                (time.time() - t0) * 1000, len(text)))
            try:
                os.unlink(path)
            except OSError:
                pass

    def stop(self):
        """Stop capturing, wait out the queued chunks, return what is left.

        Returns (tail, parts, full): the audio after the last cut (what is left
        to transcribe), the text of the chunks already transcribed, and the
        whole capture (for the history's audio file). `parts` is empty whenever
        any chunk failed, which makes the caller transcribe the whole capture
        instead.
        """
        # From here run() may leave its read loop -- but only after the grace
        # plus a second, so a capture that will not end on its own cannot hang
        # a dictation. The deadline is set BEFORE the flag: a flag that arrives
        # with a stale deadline in the past would end the loop on the next block
        # and throw away exactly the tail this is here to keep.
        self.drain_until = time.time() + RELEASE_GRACE_S + 1.5
        self.stop_flag.set()
        proc = self.proc
        if proc is None:
            # run() may still be about to spawn pw-record. Give it a moment so
            # it is either seen here or exits without spawning (see run()).
            self.join(timeout=0.2)
            proc = self.proc
        if proc is not None:
            # A beat of grace first, then a polite end. SIGINT, not SIGTERM:
            # pw-record finalises on it (dictate.sh's own recorder does the
            # same) and exits through its normal path, so what it has already
            # written reaches the pipe instead of being thrown away with the
            # process. run() then drains that pipe to EOF -- see the note
            # there -- so the tail includes the word the release landed on.
            time.sleep(RELEASE_GRACE_S)
            try:
                proc.send_signal(signal.SIGINT)
            except Exception:
                pass
            self.join(timeout=2.0)
            if self.is_alive():
                try:
                    proc.terminate()
                    proc.wait(timeout=1.0)
                except Exception:
                    try:
                        proc.kill()
                    except Exception:
                        pass
                self.join(timeout=1.0)
        # Everything below the last cut is the tail, whether or not it was
        # worth a chunk of its own.
        # Anything still queued is dropped and folded back into the tail.
        self.stopping = True
        self.jobs.put(None)
        try:
            self.worker.join(timeout=30)
        except Exception:
            pass
        tail = bytes(self.buf[self.done_at:self.total])
        full = bytes(self.buf)
        with self.parts_lock:
            parts = list(self.parts)
        if not self.chunks_ok:
            # A piece that failed took its words with it, and the only copy of
            # them is the audio: re-send the whole capture. This used to return
            # the tail alone and silently lose everything before the first cut.
            parts = []
            tail = full
        # One line of numbers about the meter this hold produced, so a report of
        # "the bars never move" can be answered with data instead of a guess.
        # No words are logged anywhere.
        if self.levels:
            s = sorted(self.levels)
            say("meter: %d samples, p10=%.2f median=%.2f p90=%.2f max=%.2f" % (
                len(s), s[len(s) // 10], s[len(s) // 2],
                s[min(len(s) - 1, int(len(s) * 0.9))], s[-1]))
        return tail, parts, full


# The sentence currently on its way out, if any: the `dictate.sh finish` process
# spawned when SUPER came up. One slot, because only the newest one can still be
# stopped -- an older one has already pasted or died.
#
# A chord needs this. Whisper is fast but not instant, and dictate.sh holds the
# paste back while SUPER is down (CTRL + SUPER + V is the volume mixer here). So
# the sequence "release SUPER, sentences starts transcribing, hold SUPER again,
# press SUPER+Q" used to end with the sentence pasting into whatever the chord
# had just focused -- the transcription happening *instead of* the keybind, which
# is exactly the report. A chord cancels it now: the bound action is the only
# thing that happens.
INFLIGHT = {"proc": None}


def abort_delivery(why):
    """Stop a sentence that is still transcribing or waiting to paste.

    Returns whether there was one to stop. Killing the script before its paste
    step is what prevents the text; a paste that has already happened cannot be
    taken back, and the caller still gets the honest answer that nothing was
    stopped.
    """
    proc = INFLIGHT.get("proc")
    if proc is None or proc.poll() is not None:
        return False
    try:
        proc.terminate()
        try:
            proc.wait(timeout=1.5)
        except subprocess.TimeoutExpired:
            proc.kill()
    except OSError:
        pass
    INFLIGHT["proc"] = None
    say("cancelled the transcription (%s)" % why)
    return True


def finish(raw_bytes, parts=None, full_bytes=None, voiced=None):
    """Hand the captured audio to dictate.sh for wrapping, whisper and typing.

    `raw_bytes` is only what was NOT already transcribed (see Recorder), and
    `parts` are the words that were. In the normal case the release therefore
    costs one short request instead of one long one, and the wait stops growing
    with the length of the dictation.

    The caller has ALREADY begun the "transcribing" task (see the release in
    main): this function owns the rest of that task and ends it in `finally`,
    whatever happens -- a too-short clip, a whisper crash, a timeout. A task
    left behind would hold the pill on screen, a worse failure than a tell that
    vanishes, and the reason the end is here and not at every return.
    """
    parts = parts or []
    # A file PER capture, not one shared live.pcm. Each release starts this in
    # its own thread, so two of them can overlap (start talking again while the
    # previous sentence is still transcribing), and the second one's `unlink`
    # then deleted the first one's audio mid-read -- whisper got an empty file
    # and the dictation vanished with "recorded 0.000s" in the log.
    stamp = "%d-%03d" % (int(time.time() * 1000), threading.get_ident() % 1000)
    raw_path = os.path.join(STATE, "capture-%s.wav" % stamp)
    prefix_path = os.path.join(STATE, "parts-%s.txt" % stamp)
    full_path = os.path.join(STATE, "full-%s.pcm" % stamp)
    # The caller already called server_delivery_start() BEFORE the hold counter
    # dropped (see the release path in main), so the server is never stopped in
    # the gap between hold end and delivery start. Starting it again here
    # double-counted the delivery: one end in `finally` left the counter at 1
    # forever and the server ran until the next daemon restart.
    try:
        say("release: %.2fs of tail left, %d part(s) already transcribed" % (
            len(raw_bytes) / 32000.0, len(parts)))
        # 32000 bytes a second (16 kHz mono s16), not 1600: the 1600 made the
        # documented 0.35s floor a 17ms one, so a 50ms crumb of tail counted as
        # a dictation and was sent to whisper.
        if len(raw_bytes) < 32000 * MIN_RECORD_S and not parts:
            say("too short (%.2fs), dropped" % (len(raw_bytes) / 32000.0))
            return
        # Nothing was SAID. A key click, a palm, a chair -- all of it measures
        # loud enough at some instant to beat dictate.sh's peak test, and whisper
        # answers that with a word out of its own prompt. Silence is the honest
        # answer here, so nothing is sent and nothing is typed.
        if voiced is not None and voiced < MIN_VOICED_BLOCKS and not parts:
            say("no speech in the take (%d voiced block(s)), dropped" % voiced)
            return
        with open(raw_path, "wb") as f:
            f.write(wav_container(raw_bytes))
        args = ["bash", DICTATE, "finish", raw_path]
        if parts:
            # One line per completed chunk; dictate.sh joins them ahead of the
            # tail's words. Written with a newline so `cat` cannot glue a
            # sentence into the next one at a seam.
            with open(prefix_path, "w") as f:
                f.write("\n".join(parts) + "\n")
            args.append(prefix_path)
            if full_bytes:
                # The history's audio file is the whole dictation, not the tail.
                with open(full_path, "wb") as f:
                    f.write(full_bytes)
                args.append(full_path)
        # No status write here: the task was begun on the release and the
        # heartbeat keeps its timestamp fresh for as long as it runs (see the
        # note above set_task). Writing once and walking away was the old bug.
        # Duration and level travel WITH the call: the shell used ffprobe and an
        # ffmpeg volumedetect pass for both, ~140-330ms of the wait after the
        # key came up, and this process already knows both numbers.
        env = dict(os.environ)
        env["II_AUDIO_SECONDS"] = "%.3f" % (len(raw_bytes) / 32000.0)
        level = pcm_db(raw_bytes)
        if level is not None:
            env["II_AUDIO_DB"] = "%.1f" % level
        proc = subprocess.Popen(args, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, env=env)
        INFLIGHT["proc"] = proc
        deadline = time.time() + 120
        while proc.poll() is None:
            if time.time() > deadline:
                proc.kill()
                say("finish timed out")
                break
            time.sleep(0.4)
    except Exception as exc:
        say("finish failed:", exc)
    finally:
        if INFLIGHT.get("proc") is not None and INFLIGHT.get("proc").poll() is not None:
            INFLIGHT["proc"] = None
        for path in (raw_path, prefix_path, full_path):
            try:
                os.unlink(path)
            except OSError:
                pass
        set_task("transcribing", False)
        server_delivery_end()


# ── the watcher ─────────────────────────────────────────────────────────────
PIDFILE = os.path.join(STATE, "daemon.pid")


def already_running():
    """True if a live copy of this daemon owns the pidfile.

    execs.lua is file-scope and therefore runs again on every Hyprland reload;
    without this, each reload would leave another reader of every keyboard
    behind, all of them starting a recorder when SUPER goes down.
    """
    try:
        pid = int(open(PIDFILE).read().strip())
    except (OSError, ValueError):
        return False
    try:
        cmdline = open("/proc/%d/cmdline" % pid).read()
    except OSError:
        return False
    return "dictate-daemon" in cmdline


def main():
    os.makedirs(STATE, exist_ok=True)
    if already_running():
        say("already running, this copy exits")
        return 0
    with open(PIDFILE, "w") as f:
        f.write(str(os.getpid()))
    idle()
    threading.Thread(target=heartbeat, daemon=True).start()
    threading.Thread(target=_server_worker, daemon=True).start()
    # Only the copy that owns the keyboards may say SUPER is up: a duplicate
    # copy (execs.lua runs again on every Hyprland reload) would otherwise clear
    # the marker while the real one has the key down, and a delivery would slip
    # out mid-chord.
    write_super(False)

    devices = key_bitmaps()
    if not devices:
        say("no keyboard devices found")
        return 1
    say("watching", ", ".join(d for d, _ in devices))

    fds = {}
    for path, _bits in devices:
        try:
            fds[os.open(path, os.O_RDONLY | os.O_NONBLOCK)] = path
        except OSError as exc:
            say("cannot open", path, exc)

    # Pointers: read for their EVENTS only (reading an evdev node never takes
    # it from the compositor). Without these, a SUPER+swipe/click/scroll looked
    # exactly like SUPER held alone -- see POINTERS in the docstring.
    pointer_fds = set()
    touch_fds = set()
    pad_fds = set()       # the pad and its mouse node: clicks there are palms
    for path, kind, multitouch in pointer_devices():
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        except OSError as exc:
            say("cannot open pointer", path, exc)
            continue
        fds[fd] = path
        pointer_fds.add(fd)
        if kind == "touchpad":
            pad_fds.add(fd)
        if multitouch:
            touch_fds.add(fd)
    if pointer_fds:
        say("watching pointers", ", ".join(sorted(fds[fd] for fd in pointer_fds)))

    def drop_fd(fd, exc):
        """Forget a device whose fd has died, instead of spinning on it.

        A device that is unplugged (or whose node is replaced on replug) leaves
        its fd permanently readable: select() returns it on every pass because
        of POLLHUP/POLLERR, while every read() fails. Dropping the bytes and
        looping looks harmless and is not -- measured 2026-12-10, this process
        held fds for /dev/input/event4 and event8 after those nodes were gone,
        and the loop below then ran flat out at 100% of one core for the whole
        session (301 of 300 ticks over three seconds). Nothing in the log said
        so, because the failure was silent by construction.

        Closing the fd also removes it from select(), which is the actual fix:
        the loop goes back to sleeping in select() until a real event arrives.
        """
        path = fds.pop(fd, None)
        pointer_fds.discard(fd)
        touch_fds.discard(fd)
        pad_fds.discard(fd)
        touch_slot.pop(fd, None)
        touch_live.pop(fd, None)
        try:
            os.close(fd)
        except OSError:
            pass
        say("dropped dead device", path, exc)

    running = True

    def bye(*_a):
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, bye)
    signal.signal(signal.SIGINT, bye)

    down = set()          # every key currently held, on any keyboard
    metas = set()         # which meta keys are down
    recorder = None       # Recorder while a candidate/armed hold is running
    cancelled = False     # this hold became a chord: never type anything
    armed_at = 0.0
    # Touchpad contact tracking, per device: the slot the kernel is writing
    # (`ABS_MT_SLOT`) and the slots with a live finger (`ABS_MT_TRACKING_ID`).
    # Only ever looked at on a touchpad; a mouse has no such events.
    touch_slot = {}
    touch_live = {}

    def cancel_hold(why):
        """This hold is not speech: throw the audio away and say nothing."""
        nonlocal recorder, cancelled, armed_at
        if recorder is None:
            return
        cancelled = True
        # The state changes BEFORE the join: stopping the recorder can wait on
        # a chunk still in whisper, and the pill must not sit on a hold that is
        # over. (The flag is reset when SUPER comes up -- see below.)
        set_task("recording", False)
        recorder.stop()
        recorder = None
        server_hold_end()
        armed_at = 0.0
        say("cancelled by", why)

    while running:
        try:
            ready, _, _ = select.select(list(fds), [], [], 0.05)
        except OSError:
            continue
        for fd in ready:
            try:
                data = os.read(fd, 24 * 64)
            except OSError as exc:
                # EAGAIN is not a failure: the fd is non-blocking and another
                # reader took the data between select() and here. Anything else
                # is a device that is gone, and retrying it forever is the
                # 100%-of-a-core spin described in drop_fd().
                if exc.errno == errno.EAGAIN:
                    continue
                drop_fd(fd, exc)
                continue
            for off in range(0, len(data) - 23, 24):
                _s, _us, etype, code, value = struct.unpack_from("llHHi", data, off)

                # ── pointers: a click, a wheel, or a multi-finger contact ──
                # Handled apart from the keyboard path on purpose. A touchpad
                # sends BTN_TOUCH / BTN_TOOL_FINGER for every finger, and
                # reading those as "some key was pressed" would cancel a
                # dictation the moment a hand rested on the pad.
                if fd in pointer_fds:
                    if etype == EV_ABS and fd in touch_fds:
                        if code == ABS_MT_SLOT:
                            touch_slot[fd] = value
                        elif code == ABS_MT_TRACKING_ID:
                            live = touch_live.setdefault(fd, set())
                            slot = touch_slot.get(fd, 0)
                            if value == -1:
                                live.discard(slot)
                            else:
                                live.add(slot)
                            # Three or more fingers is a GESTURE on this
                            # desktop (three: windows, four: desktops), not a
                            # hand resting: one finger is allowed to sit on the
                            # pad through a dictation.
                            if len(live) >= 3:
                                cancel_hold("gesture (%d fingers)" % len(live))
                        continue
                    if etype == EV_KEY and BTN_FIRST <= code <= BTN_LAST:
                        # EVERY BTN_* code on a pointer node is a CONTACT, not a
                        # key: BTN_TOUCH (330) and BTN_TOOL_FINGER (325) arrive
                        # on the touchpad for every finger, and the clickpad's
                        # "Mouse" personality sends BTN_TOUCH too.
                        #
                        # This branch must exist, and it is not just about the
                        # cancel. These codes used to be dropped by a blanket
                        # `continue`. When that was lifted so the Razer's keys
                        # could be read (2026-11-26), they started falling
                        # through to the KEYBOARD path -- where a pad code lands
                        # in `down`, and arming needs `not (down - META_KEYS)`.
                        # So one finger on the pad made every hold fail to arm:
                        # reported as "i keep the super button pressed and it
                        # does nothing". The log says it plainly -- 08:32:10 and
                        # 08:57:35 "cancelled by key 330", and 08:26/08:31 "tap
                        # or chord" with no "armed" line at all.
                        #
                        # A MOUSE click is the one BTN that still cancels, and
                        # only off the pad. A press on the pad is not a gesture:
                        # it is a palm or a thumb resting on a clickpad, and it
                        # lands in the middle of a sentence. That rule used to
                        # cancel on any click, and the log shows what it cost --
                        # four holds on 2026-11-25 killed at 3-5 s with the meter
                        # reading 0.6, i.e. someone talking. The gestures that
                        # matter (a three/four-finger swipe) are caught above by
                        # their contacts, and a scroll is caught below.
                        if code in MOUSE_BUTTONS and value == 1 and fd not in pad_fds:
                            cancel_hold("click on " + fds[fd])
                        continue
                    if etype == EV_REL and value != 0 and code in (REL_WHEEL, REL_HWHEEL):
                        cancel_hold("scroll")
                        continue
                    # Anything else on one of these nodes is a KEYBOARD event:
                    # the Razer keyboard also exposes a pointer node, and both
                    # of its nodes are opened here. Falling through instead of
                    # continue-ing is what keeps its keys visible -- a `continue`
                    # here silently dropped every key from that node.

                if etype == EV_REL:
                    # A wheel on a keyboard device (a media wheel) turned with
                    # SUPER held is someone reaching for a shortcut, not
                    # speech. Pointer MOTION is deliberately not a cancel: a
                    # hand resting on the mouse must not silence the microphone.
                    if value != 0 and code in (REL_WHEEL, REL_HWHEEL):
                        cancel_hold("scroll")
                    continue
                if etype != EV_KEY:
                    continue

                if code in META_KEYS:
                    if value == 1:
                        metas.add(code)
                        write_super(True)
                        # Only a hold that begins with SUPER ALONE can dictate:
                        # SUPER pressed in the middle of something else is a
                        # chord, and SUPER pressed while another key is down is
                        # someone reaching for a shortcut.
                        if recorder is None and not cancelled and not down:
                            # A new hold: whatever the previous one was
                            # recognised in describes a dictation that is over.
                            # Cleared here, before any audio is transcribed, so
                            # the tag can only ever be this dictation's.
                            clear_language()
                            # A new hold starts with a clean touchpad: a
                            # contact whose end this process never saw (it
                            # opened the pad mid-gesture, an event overflow)
                            # would otherwise sit in the set forever and make
                            # every later hold look like a swipe.
                            touch_live.clear()
                            server_hold_start()
                            recorder = Recorder()
                            recorder.start()
                            armed_at = 0.0
                    elif value == 0:
                        metas.discard(code)
                        write_super(bool(metas))
                        if not metas:
                            # The hold is over. Decide what it was.
                            was_armed = armed_at > 0.0
                            if recorder is not None:
                                delivering = was_armed and not cancelled
                                # "Transcribing" begins NOW, on the key coming
                                # up -- not when the finish process is finally
                                # spawned. Stopping the recorder can wait on a
                                # chunk still in whisper, and that whole wait is
                                # transcription as far as the person watching is
                                # concerned. The task is what keeps the
                                # timestamp fresh (see heartbeat), so the pill
                                # stays up through it instead of going out and
                                # coming back.
                                if delivering:
                                    set_task("transcribing", True)
                                    # Count the delivery BEFORE the hold ends so
                                    # the server is never stopped in between.
                                    server_delivery_start()
                                set_task("recording", False)
                                voiced = recorder.voiced
                                raw, parts, full = recorder.stop()
                                recorder = None
                                server_hold_end()
                                armed_at = 0.0
                                if delivering:
                                    threading.Thread(target=finish,
                                                     args=(raw, parts, full, voiced),
                                                     daemon=True).start()
                                else:
                                    say("tap or chord, discarded %d bytes" % len(raw))
                            elif cancelled:
                                say("chord released")
                            # ALWAYS reset here, and never only in the recorder
                            # branch: a cancelled chord has no recorder left, and
                            # leaving the flag set made every later hold look
                            # cancelled too -- dictation died for the rest of
                            # the session after one SUPER+Q.
                            cancelled = False
                    continue

                # Any other key: a chord is being played. This is the whole
                # safety property -- SUPER+Q, SUPER+1, SUPER+Enter all land
                # here on their first keypress and stop the recording before it
                # can become text.
                if value == 1:
                    down.add(code)
                    # A SUPER chord cancels the sentence as well as the hold.
                    # `cancel_hold` below only owns the CURRENT capture; a
                    # sentence from the previous hold can still be transcribing
                    # or -- because dictate.sh waits for SUPER to come up before
                    # pasting -- still queued. Left alone it lands after the
                    # chord, in whatever the chord just focused, which reads as
                    # "it transcribed instead of doing my keybind". Gated on
                    # SUPER actually being down so ordinary typing after a
                    # release never eats a sentence already on its way.
                    if metas:
                        abort_delivery("chord %d on %s" % (code, fds[fd]))
                    # Any key at all, armed or not: the user is doing something
                    # else with SUPER held. The compositor handles the chord;
                    # this only stops the microphone. The DEVICE is named, for
                    # the same reason clicks name it: "cancelled by key 31"
                    # cannot be told apart from a keyboard whose keys arrive on
                    # the pointer node, and that difference is the whole bug.
                    cancel_hold("key %d on %s" % (code, fds[fd]))
                elif value == 0:
                    down.discard(code)

        # Arming: the key is still down, alone, and either has been for long
        # enough OR the microphone has heard a voice. The second half is what
        # makes the pill answer a hold in the first 700 ms instead of after it
        # -- see SPEECH_LEVEL for the report that added it.
        if recorder is not None and armed_at == 0.0 and not cancelled and metas \
                and not (down - META_KEYS):
            held_ms = (time.time() - recorder.started) * 1000
            if held_ms >= ARM_MS or recorder.voiced >= SPEECH_BLOCKS_ARM:
                armed_at = time.time()
                set_task("recording", True)
                set_level(recorder.level)
                why = " (speech)" if held_ms < ARM_MS else ""
                say("armed after %d ms%s" % (held_ms, why))

    if recorder is not None:
        set_task("recording", False)
        recorder.stop()
        recorder = None
        server_hold_end()
    idle()
    try:
        if open(PIDFILE).read().strip() == str(os.getpid()):
            os.unlink(PIDFILE)
    except OSError:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
