#!/usr/bin/env python3
"""Single-finger double-tap-and-drag with tap_and_drag turned off.

general.lua sets input:touchpad:tap_and_drag = false because libinput 1.32's
double-tap-drag implementation has a bug: within its 180 ms drag window after
a two-finger tap (right click), the next touch is read as a continuing drag
and emits a LEFT press+release right after the right click. Disabling it also
disables the useful single-finger double-tap-and-hold drag (moving a browser
tab).

This daemon restores only the single-finger gesture. It watches the touchpad
for:

    short, still single-finger tap, lift,
    then a second single-finger touch within the drag window.

It waits until that second finger has moved past libinput's own tap motion
threshold (1.3 mm; 20 device units on this 12 units/mm pad) before pressing
BTN_LEFT. By then libinput has already marked that touch as motion (not a
tap), so lifting it emits no extra click. A quick double tap that never moves
stays a normal double click, and a two-finger touch cancels the candidate
instead of arming a drag.

A real click on the clickpad (the pad's own BTN_LEFT) during the gesture
cancels the drag the way libinput's own tap-and-drag did when it was on: the
held drag button is released FIRST, and the physical click follows as a
normal single click. That single click is what clears the word selection.
(2026-12-22: "the double tap is not being canceled while selecting words,
when clicking additionally".)

To make that order exact the daemon grabs the touchpad (EVIOCGRAB) and
forwards every event unchanged through one virtual touchpad made with
uinput (same name, ids, axes, keys, properties; the libinput phantom-click
quirk and Hyprland's touchpad settings match it the same way). The drag
button is pressed and released on that SAME virtual device, so the release
is always queued before the physical click's press. A separate virtual mouse
like before could not guarantee this: the physical click went to Hyprland on
the real pad in parallel with the daemon's release on the other device, so
the app often saw a press while the drag was still held, which re-anchored
the selection instead of ending it. While the daemon runs the physical pad
is silent to Hyprland; if it stops or crashes the grab disappears with its
file descriptor and the real touchpad works again. If the grab or the
virtual pad cannot be set up, the daemon exits without touching the pad.

The button is released as soon as the finger lifts or a second finger
arrives, and on SIGTERM/SIGINT. A lock file keeps one copy running across
Hyprland config reloads.
"""

import argparse
import fcntl
import glob
import os
import select
import signal
import struct
import sys
import time

# evdev constants
EV_SYN = 0x00
EV_KEY = 0x01
EV_REL = 0x02
EV_ABS = 0x03
EV_MSC = 0x04
EV_SW = 0x05
EV_LED = 0x11
EV_FF = 0x15
SYN_REPORT = 0x00
ABS_X = 0x00
ABS_Y = 0x01
ABS_MT_SLOT = 0x2F
ABS_MT_POSITION_X = 0x35
ABS_MT_POSITION_Y = 0x36
ABS_MT_TRACKING_ID = 0x39
BTN_LEFT = 0x110
BTN_RIGHT = 0x111
BTN_MIDDLE = 0x112
# The buttons a physical click on the touchpad can send. The clickpad sends
# BTN_LEFT on this pad (its key map), so a press cancels the tap gesture.
CLICK_BUTTONS = (BTN_LEFT, BTN_RIGHT, BTN_MIDDLE)

INPUT_PROP_POINTER = 0x00

# evdev ioctls
EVIOCGID = 0x80084502
EVIOCGRAB = 0x40044590
EVIOCGNAME = lambda n: (2 << 30) | (n << 16) | (ord('E') << 8) | 0x06
EVIOCGBIT = lambda ev, n: (2 << 30) | (n << 16) | (ord('E') << 8) | (0x20 + ev)
EVIOCGABS = lambda a: (2 << 30) | (24 << 16) | (ord('E') << 8) | (0x40 + a)
EVIOCGPROP = lambda n: (2 << 30) | (n << 16) | (ord('E') << 8) | 0x09

# uinput ioctls / structs
UI_DEV_CREATE = 0x5501
UI_DEV_DESTROY = 0x5502
UI_DEV_SETUP = 0x405C5503
UI_ABS_SETUP = 0x401C5504
UI_SET_EVBIT = 0x40045564
UI_SET_KEYBIT = 0x40045565
UI_SET_RELBIT = 0x40045566
UI_SET_ABSBIT = 0x40045567
UI_SET_MSCBIT = 0x40045568
UI_SET_LEDBIT = 0x40045569
UI_SET_SWBIT = 0x4004556A
UI_SET_PROPBIT = 0x4004556E

CAP_MT_SLOT = 1 << ABS_MT_SLOT
CAP_MT_TRACKING_ID = 1 << ABS_MT_TRACKING_ID

# struct input_event { struct timeval time; __u16 type; __u16 code; __s32 value; }
EVENT = struct.Struct("llHHi")
EVENT_SIZE = EVENT.size

# libinput 1.32 tap constants (evdev-mt-touchpad-tap.c):
#   DEFAULT_TAP_TIMEOUT_PERIOD       180 ms (a longer hold is not a tap)
#   DEFAULT_TAP_MOVE_THRESHOLD       1.3 mm (exceeding it cancels the tap)
#   drag timeout after a 1-finger tap 160 + 20*1 = 180 ms
# 2026-12-22: these were looser than libinput's own numbers (200 ms tap,
# 280 ms drag window, 20-unit activation), so a normal tap followed by a
# quick move became a drag-selection, and a sloppy second tap lost its
# libinput click. They now match libinput's limits, and a drag only starts
# once the second finger has moved clearly past the tap threshold.
TAP_MAX_S = 0.17           # under libinput's 180 ms tap timeout
TAP_MOVE_MAX = 15.0        # ~1.25 mm on this 12 units/mm pad
DRAG_WINDOW_S = 0.18       # libinput's own 1-finger drag window
ACTIVATE_MOVE = 30.0       # ~2.5 mm: a deliberate drag, not a sloppy tap


def device_name(event_path):
    try:
        with open(f"/sys/class/input/{os.path.basename(event_path)}/device/name") as fh:
            return fh.read().strip()
    except OSError:
        return ""


def device_bustype(event_path):
    try:
        with open(f"/sys/class/input/{os.path.basename(event_path)}/device/id/bustype") as fh:
            return int(fh.read().strip(), 16)
    except (OSError, ValueError):
        return -1


def device_caps(event_path):
    try:
        with open(f"/sys/class/input/{os.path.basename(event_path)}/device/capabilities/abs") as fh:
            return int(fh.read().strip(), 16)
    except (OSError, ValueError):
        return 0


def is_virtual(event_path):
    try:
        return "/virtual/" in os.path.realpath(
            f"/sys/class/input/{os.path.basename(event_path)}/device")
    except OSError:
        return False


def find_touchpad(explicit=None):
    candidates = sorted(glob.glob("/dev/input/event*"))
    explicit = explicit or os.environ.get("TOUCHPAD_TAPDRAG_DEVICE")
    if explicit:
        return explicit
    # Skip virtual (uinput) devices, which includes this daemon's own proxy.
    named = [p for p in candidates
             if not is_virtual(p)
             and "touchpad" in device_name(p).lower()
             and device_caps(p) & CAP_MT_SLOT and device_caps(p) & CAP_MT_TRACKING_ID]
    if named:
        return named[0]
    for path in candidates:
        if is_virtual(path):
            continue
        caps = device_caps(path)
        if caps & CAP_MT_SLOT and caps & CAP_MT_TRACKING_ID:
            return path
    return None


class ProxyTouchpad:
    """One uinput touchpad that carries every physical event plus the drag button.

    All events (touch, keys, SYN) go through one device so libinput queues
    the drag release and a physical click press in the order this daemon
    writes them.
    """

    def __init__(self, src_fd, name):
        self.fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
        try:
            self._setup(src_fd, name)
        except OSError:
            os.close(self.fd)
            raise
        self.pressed = False
        self.created = True

    @staticmethod
    def _bits(fd, ev, nbytes=1024):
        buf = fcntl.ioctl(fd, EVIOCGBIT(ev, nbytes), bytes(nbytes))
        return [i for i in range(nbytes * 8) if buf[i >> 3] & (1 << (i & 7))]

    def _setup(self, src, name):
        ids = fcntl.ioctl(src, EVIOCGID, bytes(8))
        bustype, vendor, product, version = struct.unpack("<4H", ids)
        ev_bits = set(self._bits(src, 0))
        key_bits = self._bits(src, EV_KEY)
        rel_bits = self._bits(src, EV_REL) if EV_REL in ev_bits else []
        abs_bits = self._bits(src, EV_ABS) if EV_ABS in ev_bits else []
        msc_bits = self._bits(src, EV_MSC) if EV_MSC in ev_bits else []
        led_bits = self._bits(src, EV_LED) if EV_LED in ev_bits else []
        sw_bits = self._bits(src, EV_SW) if EV_SW in ev_bits else []
        pbuf = fcntl.ioctl(src, EVIOCGPROP(64), bytes(64))
        prop_bits = [i for i in range(64 * 8) if pbuf[i >> 3] & (1 << (i & 7))]

        for ev in (EV_KEY, EV_REL, EV_ABS, EV_MSC, EV_LED, EV_SW):
            if ev in ev_bits:
                fcntl.ioctl(self.fd, UI_SET_EVBIT, ev)
        for k in key_bits:
            fcntl.ioctl(self.fd, UI_SET_KEYBIT, k)
        for r in rel_bits:
            fcntl.ioctl(self.fd, UI_SET_RELBIT, r)
        for m in msc_bits:
            fcntl.ioctl(self.fd, UI_SET_MSCBIT, m)
        for l in led_bits:
            fcntl.ioctl(self.fd, UI_SET_LEDBIT, l)
        for s in sw_bits:
            fcntl.ioctl(self.fd, UI_SET_SWBIT, s)
        for p in prop_bits:
            fcntl.ioctl(self.fd, UI_SET_PROPBIT, p)
        for a in abs_bits:
            info = fcntl.ioctl(src, EVIOCGABS(a), bytes(24))
            values = struct.unpack("6i", info)
            fcntl.ioctl(self.fd, UI_SET_ABSBIT, a)
            setup = struct.pack("<H2x6i", a, *values)
            fcntl.ioctl(self.fd, UI_ABS_SETUP, setup)

        dev_id = struct.pack("<4H", bustype, vendor, product, version)
        setup = dev_id + name.encode()[:79].ljust(80, b"\0") + struct.pack("<I", 0)
        fcntl.ioctl(self.fd, UI_DEV_SETUP, setup)
        fcntl.ioctl(self.fd, UI_DEV_CREATE)

    def _ev(self, typ, code, val):
        os.write(self.fd, struct.pack("<qqHHi", 0, 0, typ, code, val))

    def forward(self, typ, code, val):
        self._ev(typ, code, val)

    def set_down(self, down):
        if self.pressed == down:
            return
        self._ev(EV_KEY, BTN_LEFT, 1 if down else 0)
        self._ev(EV_SYN, SYN_REPORT, 0)
        self.pressed = down

    def close(self):
        try:
            if self.pressed:
                self.set_down(False)
            if self.created:
                fcntl.ioctl(self.fd, UI_DEV_DESTROY)
                self.created = False
        except OSError:
            pass
        try:
            os.close(self.fd)
        except OSError:
            pass


class TapDrag:
    """State machine over passive MT protocol-B touchpad events."""

    def __init__(self, button, clock=time.monotonic, verbose=False):
        self.button = button
        self.clock = clock
        self.verbose = verbose
        self.slot = 0
        self.tids = {}       # slot -> tracking id or None
        self.pos = {}        # slot -> (x, y) or None
        self.prev_count = 0
        self.state = "idle"

        self.t_first = 0.0
        self.first_xy = None
        self.first_move = 0.0

        self.t_tap_up = 0.0

        self.t_second = 0.0
        self.second_xy = None
        self.second_move = 0.0
        # A physical click cancels the gesture; stay idle until every finger
        # is off the pad so the rest of the same touch cannot re-arm a drag.
        self.suppress_until_lift = False
        # Clicks the pad reports with no finger on it (phantom clicks). They
        # are dropped here, like libinput's ModelTouchpadPhantomClicks quirk
        # did on the real pad: the virtual pad must not let them click.
        self.phantom_buttons = set()

    def log(self, msg):
        if self.verbose:
            sys.stderr.write(f"tapdrag: {msg}\n")
            sys.stderr.flush()

    def handle(self, etype, code, value, now=None):
        if etype == EV_ABS:
            if code == ABS_MT_SLOT:
                self.slot = value
            elif code == ABS_MT_TRACKING_ID:
                if value >= 0:
                    self.tids[self.slot] = value
                    self.pos[self.slot] = None
                else:
                    self.tids[self.slot] = None
                    self.pos[self.slot] = None
            elif code == ABS_MT_POSITION_X:
                old = self.pos.get(self.slot)
                y = old[1] if old else 0
                self.pos[self.slot] = (value, y)
            elif code == ABS_MT_POSITION_Y:
                old = self.pos.get(self.slot)
                x = old[0] if old else 0
                self.pos[self.slot] = (x, value)
            return

        if etype == EV_KEY and code in CLICK_BUTTONS:
            if value == 1:
                if not self.active() and not self.button.pressed:
                    self.log(f"phantom click (0x{code:x}) with no finger: drop")
                    self.phantom_buttons.add(code)
                    return False
                self.click_cancel(code)
            elif value == 0 and code in self.phantom_buttons:
                self.phantom_buttons.discard(code)
                return False
            return

        if etype == EV_SYN and code == SYN_REPORT:
            self.frame(self.clock() if now is None else now)

    def click_cancel(self, code):
        # A real click on the clickpad while a double-tap gesture is pending or
        # dragging cancels it: release the drag button (on the proxied pad,
        # before the click's own press is forwarded) and ignore the rest of
        # this touch until all fingers lift. In idle a click is just a click.
        if self.state == "idle" and not self.button.pressed:
            return
        self.log(f"physical click (0x{code:x}) in {self.state}: cancel")
        if self.button.pressed:
            self.button.set_down(False)
        self.state = "idle"
        self.suppress_until_lift = True

    def active(self):
        out = []
        for slot, tid in self.tids.items():
            if tid is None:
                continue
            p = self.pos.get(slot)
            if p is not None:
                out.append((slot, p[0], p[1]))
        return out

    @staticmethod
    def dist(a, b):
        return ((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2) ** 0.5

    def frame(self, now):
        act = self.active()
        count = len(act)
        single = act[0] if count == 1 else None

        if self.suppress_until_lift:
            if count == 0:
                self.suppress_until_lift = False
                self.prev_count = 0
            else:
                self.prev_count = count
            return

        if self.state == "idle":
            if count == 1 and self.prev_count == 0:
                self.state = "first_touch"
                self.t_first = now
                self.first_xy = (single[1], single[2])
                self.first_move = 0.0
                self.log("first touch")

        elif self.state == "first_touch":
            if count == 1 and single is not None:
                d = self.dist((single[1], single[2]), self.first_xy)
                if d > self.first_move:
                    self.first_move = d
            elif count == 0:
                dt = now - self.t_first
                if dt <= TAP_MAX_S and self.first_move <= TAP_MOVE_MAX:
                    self.state = "after_tap"
                    self.t_tap_up = now
                    self.log(f"tap ({dt * 1000:.0f} ms, move {self.first_move:.1f})")
                else:
                    self.state = "idle"
                    self.log(f"first touch rejected ({dt * 1000:.0f} ms, move {self.first_move:.1f})")
            elif count >= 2:
                self.state = "idle"
                self.log("multi-finger: idle")

        elif self.state == "after_tap":
            if count == 0:
                pass
            elif count == 1 and self.prev_count == 0:
                dt = now - self.t_tap_up
                if dt <= DRAG_WINDOW_S:
                    self.state = "second_touch"
                    self.t_second = now
                    self.second_xy = (single[1], single[2])
                    self.second_move = 0.0
                    self.log(f"second touch after {dt * 1000:.0f} ms")
                else:
                    # Too late to be a double tap: this is a fresh first touch.
                    self.state = "first_touch"
                    self.t_first = now
                    self.first_xy = (single[1], single[2])
                    self.first_move = 0.0
            elif count >= 2:
                self.state = "idle"

        elif self.state == "second_touch":
            if count == 1 and single is not None:
                d = self.dist((single[1], single[2]), self.second_xy)
                if d > self.second_move:
                    self.second_move = d
                if self.second_move >= ACTIVATE_MOVE:
                    self.state = "dragging"
                    self.button.set_down(True)
                    self.log(f"drag press at {self.second_move:.1f} units")
            elif count == 0:
                # A quick double tap with no drag: leave it as a normal click.
                self.state = "idle"
                self.log("second touch lifted without drag")
            elif count >= 2:
                self.state = "idle"
                self.log("second finger arrived: cancel")

        elif self.state == "dragging":
            if count != 1:
                self.button.set_down(False)
                self.state = "idle"
                self.log("drag release")

        self.prev_count = count

    def cancel(self):
        if self.button.pressed:
            self.button.set_down(False)
        self.state = "idle"
        self.prev_count = 0
        self.suppress_until_lift = False
        self.phantom_buttons.clear()


def run(device_path, proxy, verbose=False):
    fd = os.open(device_path, os.O_RDONLY | os.O_NONBLOCK)
    machine = TapDrag(proxy, verbose=verbose)
    poller = select.poll()
    poller.register(fd, select.POLLIN)
    running = [True]

    def stop(_signum, _frame):
        running[0] = False

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    try:
        # Take the pad away from libinput only once everything is in place;
        # closing this fd releases the grab.
        fcntl.ioctl(fd, EVIOCGRAB, struct.pack("i", 1))
        while running[0]:
            events = poller.poll(250)
            if not events:
                continue
            try:
                data = os.read(fd, EVENT_SIZE * 128)
            except BlockingIOError:
                continue
            now = time.monotonic()
            for offset in range(0, len(data) - EVENT_SIZE + 1, EVENT_SIZE):
                _sec, _usec, etype, code, value = EVENT.unpack_from(data, offset)
                if machine.handle(etype, code, value, now) is not False:
                    proxy.forward(etype, code, value)
    finally:
        machine.cancel()
        try:
            fcntl.ioctl(fd, EVIOCGRAB, struct.pack("i", 0))
        except OSError:
            pass
        os.close(fd)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", help="evdev node (or TOUCHPAD_TAPDRAG_DEVICE)")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

    lock_path = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"),
                             "touchpad-tapdrag.lock")
    lock_fd = os.open(lock_path, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        # Another copy already owns the pad.
        return 0

    while True:
        path = find_touchpad(args.device)
        if not path:
            sys.stderr.write("touchpad-tapdrag: no multi-touch device found\n")
            sys.stderr.flush()
            time.sleep(1)
            continue
        proxy = None
        try:
            src_fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
            try:
                name = device_name(path) or "touchpad"
                proxy = ProxyTouchpad(src_fd, name)
            finally:
                os.close(src_fd)
            run(path, proxy, args.verbose)
            return 0
        except OSError as exc:
            sys.stderr.write(f"touchpad-tapdrag: {path}: {exc}\n")
            sys.stderr.flush()
            time.sleep(1)
        finally:
            if proxy is not None:
                proxy.close()


if __name__ == "__main__":
    sys.exit(main())
