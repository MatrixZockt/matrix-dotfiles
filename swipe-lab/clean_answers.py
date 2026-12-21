#!/usr/bin/env python3
"""Normalize the human-drawn swipe answers to the nearest clean snap lines.

The simulator lets the user drag boxes freely.  A box edge often lands a few
percent away from the intended fraction because a mouse drag is not exact.
This script clusters edges that belong together, snaps each cluster to the
nearest 1/12 of the screen, and classifies every answer.
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(ROOT, "answers.json")
DST = os.path.join(ROOT, "answers.clean.json")

FRACTIONS = [round(i * 100 / 12, 3) for i in range(13)]
TOLERANCE = 6.0


def nearest_fraction(value):
    return min(FRACTIONS, key=lambda f: abs(f - value))


def snap_axis(values):
    """Cluster close edges, snap each cluster to the nearest fraction."""
    vals = sorted(values)
    clusters = []
    for v in vals:
        if clusters and abs(v - clusters[-1][-1]) <= TOLERANCE:
            clusters[-1].append(v)
        else:
            clusters.append([v])
    out = []
    for c in clusters:
        mean = sum(c) / len(c)
        out.append((c, nearest_fraction(mean)))
    result = {}
    for c, snapped in out:
        for v in c:
            result[v] = snapped
    return result


def snap_boxes(boxes):
    xs = []
    ys = []
    for b in boxes:
        xs += [b["x"], b["x"] + b["w"]]
        ys += [b["y"], b["y"] + b["h"]]
    mx = snap_axis(xs)
    my = snap_axis(ys)
    out = []
    for b in boxes:
        x1 = mx[b["x"]]
        x2 = mx[b["x"] + b["w"]]
        y1 = my[b["y"]]
        y2 = my[b["y"] + b["h"]]
        if x2 <= x1:
            x2 = min(100, x1 + 8.333)
        if y2 <= y1:
            y2 = min(100, y1 + 8.333)
        nb = dict(b)
        nb["x"], nb["y"] = round(x1, 3), round(y1, 3)
        nb["w"], nb["h"] = round(x2 - x1, 3), round(y2 - y1, 3)
        out.append(nb)
    return out


def same_boxes(a, b):
    am = {x["id"]: x for x in a}
    bm = {x["id"]: x for x in b}
    return all(
        abs(am[i]["x"] - bm[i]["x"]) < 0.05
        and abs(am[i]["y"] - bm[i]["y"]) < 0.05
        and abs(am[i]["w"] - bm[i]["w"]) < 0.05
        and abs(am[i]["h"] - bm[i]["h"]) < 0.05
        for i in am
    )


def direction_candidates(boxes, box, direction):
    """Boxes the swipe could target when there are several in one direction."""
    horizontal = direction in ("left", "right")
    forward = direction in ("right", "down")
    cands = []
    for o in boxes:
        if o["id"] == box["id"]:
            continue
        if horizontal:
            overlap = min(box["y"] + box["h"], o["y"] + o["h"]) - max(box["y"], o["y"])
            if overlap <= 3:
                continue
            if forward and o["x"] >= box["x"] + box["w"] - 0.5:
                cands.append(o)
            elif not forward and o["x"] + o["w"] <= box["x"] + 0.5:
                cands.append(o)
        else:
            overlap = min(box["x"] + box["w"], o["x"] + o["w"]) - max(box["x"], o["x"])
            if overlap <= 3:
                continue
            if forward and o["y"] >= box["y"] + box["h"] - 0.5:
                cands.append(o)
            elif not forward and o["y"] + o["h"] <= box["y"] + 0.5:
                cands.append(o)
    return cands


def classify(before, after, box_id, direction):
    if same_boxes(before, after):
        src = next(b for b in before if b["id"] == box_id)
        cands = direction_candidates(before, src, direction)
        # A full-width / full-height box facing two neighbours: the pointer
        # decides which one it swaps with.
        if len(cands) > 1:
            return {
                "type": "hover-dependent",
                "candidates": [c["id"] for c in sorted(cands, key=lambda c: (c["x"], c["y"]))],
                "note": "Swipe is ambiguous: pointer hovers over one of the candidates.",
            }
        return {"type": "vibrate", "note": "Nothing swapped or resized: window vibrates."}

    # Try to see whether the result is a clean slot swap (each box got a slot
    # that exactly matches one of the original slots).
    slots = {b["id"]: (b["x"], b["y"], b["w"], b["h"]) for b in before}
    mapping = {}
    used = set()
    for b in after:
        key = (b["x"], b["y"], b["w"], b["h"])
        match = None
        for sid, s in slots.items():
            if sid in used:
                continue
            if all(abs(key[i] - s[i]) < 0.05 for i in range(4)):
                match = sid
                break
        if match is None:
            break
        mapping[b["id"]] = match
        used.add(match)
    if len(mapping) == len(before) and set(mapping) == set(slots) and all(k == v for k, v in mapping.items()) is False:
        swapped = {k: v for k, v in mapping.items() if k != v}
        return {"type": "swap", "mapping": swapped}
    return {"type": "resize"}


def main():
    data = json.load(open(SRC, encoding="utf-8"))
    answers = data.get("answers", data)
    # Reconstruct the starting layout for each answer from layouts in the
    # simulator.  This is kept in sync with index.html.
    layouts = {
        "grid2x2": [
            {"id": "A", "label": "Terminal A", "x": 0, "y": 0, "w": 50, "h": 50},
            {"id": "B", "label": "Terminal B", "x": 50, "y": 0, "w": 50, "h": 50},
            {"id": "C", "label": "Terminal C", "x": 0, "y": 50, "w": 50, "h": 50},
            {"id": "D", "label": "Terminal D", "x": 50, "y": 50, "w": 50, "h": 50},
        ],
        "top2bottom1": [
            {"id": "A", "label": "Terminal A", "x": 0, "y": 0, "w": 50, "h": 50},
            {"id": "B", "label": "Terminal B", "x": 50, "y": 0, "w": 50, "h": 50},
            {"id": "C", "label": "Terminal C", "x": 0, "y": 50, "w": 100, "h": 50},
        ],
        "top1bottom2": [
            {"id": "A", "label": "Terminal A", "x": 0, "y": 0, "w": 100, "h": 50},
            {"id": "B", "label": "Terminal B", "x": 0, "y": 50, "w": 50, "h": 50},
            {"id": "C", "label": "Terminal C", "x": 50, "y": 50, "w": 50, "h": 50},
        ],
        "row3": [
            {"id": "A", "label": "Terminal A", "x": 0, "y": 0, "w": 33.333, "h": 100},
            {"id": "B", "label": "Terminal B", "x": 33.333, "y": 0, "w": 33.333, "h": 100},
            {"id": "C", "label": "Terminal C", "x": 66.666, "y": 0, "w": 33.334, "h": 100},
        ],
        "col3": [
            {"id": "A", "label": "Terminal A", "x": 0, "y": 0, "w": 100, "h": 33.333},
            {"id": "B", "label": "Terminal B", "x": 0, "y": 33.333, "w": 100, "h": 33.333},
            {"id": "C", "label": "Terminal C", "x": 0, "y": 66.666, "w": 100, "h": 33.334},
        ],
        "two": [
            {"id": "A", "label": "Terminal A", "x": 0, "y": 0, "w": 50, "h": 100},
            {"id": "B", "label": "Terminal B", "x": 50, "y": 0, "w": 50, "h": 100},
        ],
        "resized": [
            {"id": "A", "label": "Terminal A", "x": 0, "y": 0, "w": 33.333, "h": 50},
            {"id": "B", "label": "Terminal B", "x": 33.333, "y": 0, "w": 66.667, "h": 50},
            {"id": "C", "label": "Terminal C", "x": 0, "y": 50, "w": 50, "h": 50},
            {"id": "D", "label": "Terminal D", "x": 50, "y": 50, "w": 50, "h": 50},
        ],
    }

    cleaned = {}
    counts = {"swap": 0, "resize": 0, "vibrate": 0, "hover-dependent": 0}
    for key in sorted(answers, key=lambda k: int(k)):
        ans = answers[key]
        before = layouts[ans["layout"]]
        snapped = snap_boxes(ans["boxes"])
        outcome = classify(before, snapped, ans["boxId"], ans["dir"])
        counts[outcome["type"]] += 1
        cleaned[key] = {
            **ans,
            "boxes": snapped,
            "outcome": outcome,
        }
        print(f"{key:>2} {ans['layout']:<11} {ans['boxId']} {ans['dir']:<5} -> {outcome['type']}")

    out = {"snapped": True, "fractions": FRACTIONS, "counts": counts, "answers": cleaned}
    with open(DST, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=2)
    print("Counts:", counts)
    print("Wrote", DST)


if __name__ == "__main__":
    main()
