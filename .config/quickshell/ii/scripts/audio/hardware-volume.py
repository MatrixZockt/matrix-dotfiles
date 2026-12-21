#!/usr/bin/env python3
"""Read and set the current output's HARDWARE (ALSA) level, in dB.

The sound popup shows two levels on purpose:

  * Volume      -> PipeWire's software sink volume (what pavucontrol calls
                   the volume slider, and what the media keys move);
  * Headphones  -> the headset's own ALSA 'Headset Playback Volume' control.

For the Corsair HS80 the card exposes two controls with that name: a mono
`Headset,0` (0..23, -42..+4 dB, switch off) and the real stereo `Headset,1`
(0..32, -64..0 dB). The stereo one is the hardware gain that made the cable
connection quieter than the dongle. `api.alsa.soft-mixer = true` keeps
PipeWire's software volume away from this control, so the two are independent.

Commands:
  get             print one JSON object for the default sink's headphone level
  set <dB>        set the control(s) to the nearest step to <dB>, remember the
                  choice for hs80-dedupe, and print the new state as JSON

`ok` is false (exit 0) when the current output has no such hardware control.
"""

import json
import os
import re
import subprocess
import sys

CONTROL_NAME = "Headset Playback Volume"


def run(argv):
    try:
        out = subprocess.run(argv, capture_output=True, text=True, timeout=10)
    except Exception:
        return ""
    return out.stdout or ""


def state_path():
    override = os.environ.get("HS80_HW_DB_STATE")
    if override:
        return override
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(
        os.path.expanduser("~"), ".local", "state"
    )
    return os.path.join(base, "hs80-dedupe", "hardware-db")


def remembered_db():
    try:
        with open(state_path(), encoding="utf-8") as handle:
            value = float(handle.read().strip())
        return max(-120.0, min(24.0, value))
    except Exception:
        return 0.0


def remember_db(value):
    path = state_path()
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = f"{path}.tmp.{os.getpid()}"
        with open(tmp, "w", encoding="utf-8") as handle:
            handle.write(f"{value:.2f}\n")
        os.replace(tmp, path)
    except Exception:
        pass


def sink_card(sink_name):
    """ALSA card number for one named sink, or None."""
    if not sink_name:
        return None
    out = run(["pactl", "list", "sinks"])
    for block in out.split("\n\n"):
        if re.search(r"^\s*Name:\s*" + re.escape(sink_name) + r"\s*$", block, re.M):
            match = re.search(r'alsa\.card\s*=\s*"?(\d+)"?', block)
            if match:
                return match.group(1)
    return None


def default_sink_card(sink_name=None):
    """ALSA card number of the named sink, or of the default sink."""
    if sink_name:
        return sink_card(sink_name)
    sink = run(["pactl", "get-default-sink"]).strip()
    if not sink:
        return None
    card = sink_card(sink)
    if card:
        return card
    # Fallback: ask wpctl directly for the default sink.
    info = run(["wpctl", "inspect", "@DEFAULT_AUDIO_SINK@"])
    match = re.search(r'alsa\.card\s*=\s*"(\d+)"', info)
    return match.group(1) if match else None


def read_control(card, index):
    out = run([
        "amixer", "-c", str(card), "cget",
        f"name='{CONTROL_NAME}',index={index}",
    ])
    if not out:
        return None
    info = re.search(r"type=INTEGER.*?min=(-?\d+),max=(-?\d+)", out, re.S)
    values = re.search(r":\s*values=([0-9,]+)", out)
    dbrange = re.search(r"dBminmax-min=(-?[0-9.]+)dB,max=(-?[0-9.]+)dB", out)
    if not info or not values or not dbrange:
        return None
    low, high = int(info.group(1)), int(info.group(2))
    vals = [int(v) for v in values.group(1).split(",") if v != ""]
    if not vals or high <= low:
        return None
    return {
        "index": index,
        "min": low,
        "max": high,
        "values": vals,
        "dbmin": float(dbrange.group(1)),
        "dbmax": float(dbrange.group(2)),
    }


def all_controls(card):
    found = []
    for index in range(0, 4):
        control = read_control(card, index)
        if control is not None:
            control["channels"] = len(control["values"])
            found.append(control)
    return found


def primary_control(controls):
    """The stereo control is the audible one; fall back to the first found."""
    for control in controls:
        if control["channels"] >= 2:
            return control
    return controls[0] if controls else None


def value_for_db(control, target_db):
    span_db = control["dbmax"] - control["dbmin"]
    span_val = control["max"] - control["min"]
    if span_db <= 0 or span_val <= 0:
        return control["max"]
    clamped = max(control["dbmin"], min(control["dbmax"], target_db))
    return int(round(control["min"] + (clamped - control["dbmin"]) / span_db * span_val))


def db_for_value(control, value):
    span_db = control["dbmax"] - control["dbmin"]
    span_val = control["max"] - control["min"]
    if span_db <= 0 or span_val <= 0:
        return control["dbmax"]
    return control["dbmin"] + (value - control["min"]) / span_val * span_db


def state_for(card, controls, target_db=None):
    primary = primary_control(controls)
    if primary is None:
        return {"ok": False}
    value = primary["values"][0]
    db = db_for_value(primary, value)
    fraction = (value - primary["min"]) / (primary["max"] - primary["min"])
    return {
        "ok": True,
        "card": str(card),
        "control": CONTROL_NAME,
        "index": primary["index"],
        "channels": primary["channels"],
        "min": primary["min"],
        "max": primary["max"],
        "value": value,
        "db": round(db, 2),
        "dbmin": primary["dbmin"],
        "dbmax": primary["dbmax"],
        "fraction": round(fraction, 4),
        "target_db": target_db,
    }


def apply_db(card, controls, target_db):
    for control in controls:
        target = value_for_db(control, target_db)
        if all(value == target for value in control["values"]):
            continue
        joined = ",".join(str(target) for _ in control["values"])
        run([
            "amixer", "-c", str(card), "cset",
            f"name='{CONTROL_NAME}',index={control['index']}", joined,
        ])
    # Read back so the caller gets the quantized hardware value, not the wish.
    return all_controls(card)


def main():
    args = sys.argv[1:]
    sink_name = None
    if len(args) >= 2 and args[0] == "--sink":
        sink_name = args[1]
        args = args[2:]
    mode = args[0] if args else "get"
    card = default_sink_card(sink_name)
    if not card:
        print(json.dumps({"ok": False, "reason": "no such sink"}))
        return 0
    controls = all_controls(card)
    if not controls:
        print(json.dumps({"ok": False, "reason": "no hardware control"}))
        return 0

    is_hs80 = "HS80" in (sink_name or "") or "HS80" in run(["cat", f"/proc/asound/card{card}/id"])
    if mode == "set" and len(args) >= 2:
        try:
            target_db = float(args[1])
        except ValueError:
            print(json.dumps({"ok": False, "reason": "bad dB value"}))
            return 2
        target_db = max(-120.0, min(24.0, target_db))
        if is_hs80 or sink_name is None:
            remember_db(target_db)
        controls = apply_db(card, controls, target_db)
        print(json.dumps(state_for(card, controls, target_db)))
        return 0

    print(json.dumps(state_for(card, controls, remembered_db() if is_hs80 else None)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
