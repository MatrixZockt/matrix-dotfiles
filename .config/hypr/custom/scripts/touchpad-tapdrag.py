#!/usr/bin/env python3
"""Single-finger double-tap-and-drag with tap_and_drag turned off.

general.lua sets input:touchpad:tap_and_drag = false because libinput 1.32's
double-tap-drag implementation has a bug: within its 180 ms drag window after
a two-finger tap (right click), the next touch is read as a continuing drag
and emits a LEFT press+release right after the right click. Disabling it also
disables the useful single-finger double-tap-and-hold drag (moving a browser
tab).

This daemon restores only the single-finger gesture. It reads the touchpad
passively (does not grab it, so libinput/Hyprland keep handling taps, cursor
motion and scrolling) and watches for:

    short, still single-finger tap, lift,
    then a second single-finger touch within the drag window.

It waits until that second finger has moved past libinput's own tap motion
threshold (1.3 mm; 20 device units on this 12 units/mm pad) before pressing
BTN_LEFT on a virtual mouse. By then libinput has already marked that touch
as motion (not a tap), so lifting it emits no extra click. A quick double
tap that never moves stays a normal double click, and a two-finger touch
cancels the candidate instead of arming a drag.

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
SYN_REPORT = 0x00
REL_X = 0x00
REL_Y = 0x01
ABS_MT_SLOT = 0x2F
ABS_MT_POSITION_X = 0x35
ABS_MT_POSITION_Y = 0x36
ABS_MT_TRACKING_ID = 0x39
BTN_LEFT = 0x110

INPUT_PROP_POINTER = 0x00

# uinput ioctls / structs
UI_DEV_CREATE = 0x5501
UI_DEV_DESTROY = 0x5502
UI_DEV_SETUP = 0x405C5503
UI_SET_EVBIT = 0x40045564
UI_SET_KEYBIT = 0x40045565
UI_SET_RELBIT = 0x40045566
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
# We use a slightly longer window for the second touch (still far below a
# deliberate second gesture) and activate the drag only after the second
# finger passes the tap motion threshold.
TAP_MAX_S = 0.20
TAP_MOVE_MAX = 16.0        # ~1.3 mm on this 12 units/mm pad
DRAG_WINDOW_S = 0.28
ACTIVATE_MOVE = 20.0       # > libinput's 1.3 mm tap threshold (~1.67 mm)


def device_name(event_path):
    try:
        with open(f"/sys/class/input/{os.path.basename(event_path)}/device/name") as fh:
            return fh.read().strip()
    except OSError:
        return ""


def device_caps(event_path):
    try:
        with open(f"/sys/class/input/{os.path.basename(event_path)}/device/capabilities/abs") as fh:
            return int(fh.read().strip(), 16)
    except (OSError, ValueError):
        return 0


def find_touchpad(explicit=None):
    candidates = sorted(glob.glob("/dev/input/event*"))
    explicit = explicit or os.environ.get("TOUCHPAD_TAPDRAG_DEVICE")
    if explicit:
        return explicit
    named = [p for p in candidates
             if "touchpad" in device_name(p).lower()
             and device_caps(p) & CAP_MT_SLOT and device_caps(p) & CAP_MT_TRACKING_ID]
    if named:
        return named[0]
    for path in candidates:
        caps = device_caps(path)
        if caps & CAP_MT_SLOT and caps & CAP_MT_TRACKING_ID:
            return path
    return None


class UinputButton:
    """A virtual mouse that only ever sends BTN_LEFT press/release."""

    def __init__(self, name="touchpad-tapdrag-mouse"):
        self.fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_KEY)
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_REL)
        fcntl.ioctl(self.fd, UI_SET_EVBIT, EV_SYN)
        fcntl.ioctl(self.fd, UI_SET_KEYBIT, BTN_LEFT)
        fcntl.ioctl(self.fd, UI_SET_RELBIT, REL_X)
        fcntl.ioctl(self.fd, UI_SET_RELBIT, REL_Y)
        fcntl.ioctl(self.fd, UI_SET_PROPBIT, INPUT_PROP_POINTER)
        setup = struct.pack("<4H80sI", 0x03, 0x06CB, 0xCF10, 0x0100,
                            name.encode(), 0)
        fcntl.ioctl(self.fd, UI_DEV_SETUP, setup)
        fcntl.ioctl(self.fd, UI_DEV_CREATE)
        self.pressed = False

    def _ev(self, typ, code, val):
        os.write(self.fd, struct.pack("<qqHHi", 0, 0, typ, code, val))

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
            fcntl.ioctl(self.fd, UI_DEV_DESTROY)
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

        if etype == EV_SYN and code == SYN_REPORT:
            self.frame(self.clock() if now is None else now)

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


def run(device_path, button, verbose=False):
    fd = os.open(device_path, os.O_RDONLY | os.O_NONBLOCK)
    machine = TapDrag(button, verbose=verbose)
    poller = select.poll()
    poller.register(fd, select.POLLIN)
    running = [True]

    def stop(_signum, _frame):
        running[0] = False

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    try:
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
                machine.handle(etype, code, value, now)
    finally:
        machine.cancel()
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

    try:
        button = UinputButton()
    except OSError as exc:
        sys.stderr.write(f"touchpad-tapdrag: cannot create virtual mouse: {exc}\n")
        return 1

    try:
        while True:
            path = find_touchpad(args.device)
            if not path:
                sys.stderr.write("touchpad-tapdrag: no multi-touch device found\n")
                sys.stderr.flush()
                time.sleep(1)
                continue
            try:
                run(path, button, args.verbose)
                return 0
            except OSError as exc:
                if button.pressed:
                    button.set_down(False)
                sys.stderr.write(f"touchpad-tapdrag: {path}: {exc}\n")
                sys.stderr.flush()
                time.sleep(1)
    except KeyboardInterrupt:
        return 0
    finally:
        button.close()


if __name__ == "__main__":
    sys.exit(main())
