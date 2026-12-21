#!/usr/bin/env python3
"""Translate a selected screen area or selected screen words to stdout.

Usage:
    quick-translate.py geom "x,y WxH"
    quick-translate.py text "x1,y1 x2,y2"
    quick-translate.py selection "text to translate"

Run with the Kizurium Translator venv python. Coordinates are in logical
pixels, matching Hyprland monitor coordinates.

In ``geom`` mode the whole captured rectangle is read and translated.
In ``text`` mode the screen is captured first, OCR finds the words near the
drag line, and only the words between the two drag points are translated.
"""

from __future__ import annotations

import io
import os
import re
import subprocess
import sys

HOME = os.path.expanduser("~")
for d in (os.path.join(HOME, ".local", "bin"), "/usr/local/bin", "/usr/bin", "/bin"):
    if d not in os.environ.get("PATH", "").split(":"):
        os.environ["PATH"] = d + ":" + os.environ.get("PATH", "")


def ensure_wayland_env() -> None:
    if os.environ.get("WAYLAND_DISPLAY"):
        return
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    try:
        sockets = sorted(
            p for p in os.listdir(runtime)
            if p.startswith("wayland-") and os.path.exists(os.path.join(runtime, p))
        )
    except OSError:
        sockets = []
    if "wayland-1" in sockets:
        os.environ["WAYLAND_DISPLAY"] = "wayland-1"
    elif sockets:
        os.environ["WAYLAND_DISPLAY"] = sockets[0]


def grab_png(geom: str) -> bytes:
    """Capture immediately, before any slow OCR/translator imports."""
    ensure_wayland_env()
    os.environ["KIZURIUM_GRIM_LOGICAL"] = "1"
    res = subprocess.run(
        ["grim", "-g", geom, "-"],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if res.returncode != 0 or not res.stdout:
        err = res.stderr.decode("utf-8", "replace").strip()
        raise RuntimeError(f"grim failed: {err or res.returncode}")
    return res.stdout


def _word_boxes(lines: list[dict], ox: int, oy: int) -> list[dict]:
    """Turn OCR lines into approximate word boxes in global logical coords."""
    out: list[dict] = []
    for line in lines:
        text = str(line.get("text", "")).strip()
        if not text:
            continue
        box = line.get("box") or (0, 0, 0, 0)
        lx1 = float(box[0]) + ox
        ly1 = float(box[1]) + oy
        lx2 = float(box[2]) + ox
        ly2 = float(box[3]) + oy
        if lx2 <= lx1 or ly2 <= ly1:
            continue
        tokens = list(re.finditer(r"\S+", text))
        total = max(1, len(text))
        words: list[dict] = []
        for m in tokens:
            frac1 = m.start() / total
            frac2 = m.end() / total
            words.append({
                "text": m.group(0),
                "x1": lx1 + (lx2 - lx1) * frac1,
                "x2": lx1 + (lx2 - lx1) * frac2,
                "y1": ly1,
                "y2": ly2,
                "yc": (ly1 + ly2) / 2.0,
            })
        if not words:
            continue
        out.append({
            "text": text,
            "x1": lx1,
            "y1": ly1,
            "x2": lx2,
            "y2": ly2,
            "yc": (ly1 + ly2) / 2.0,
            "words": words,
        })
    out.sort(key=lambda ln: (ln["yc"], ln["x1"]))
    return out


def _line_distance(line: dict, y: float) -> float:
    if line["y1"] - 8 <= y <= line["y2"] + 8:
        return 0.0
    return min(abs(y - line["y1"]), abs(y - line["y2"]))


def _select_words(
    lines: list[dict], sx: float, sy: float, ex: float, ey: float
) -> list[str]:
    """Pick words between two drag points, one string per selected line."""
    if not lines:
        return []

    click = abs(ex - sx) < 5 and abs(ey - sy) < 5

    if click:
        nearest_line = min(lines, key=lambda ln: _line_distance(ln, sy))
        if _line_distance(nearest_line, sy) > 30:
            return []
        best = None
        best_dist = 1e18
        for w in nearest_line["words"]:
            if w["x1"] - 10 <= sx <= w["x2"] + 10:
                dist = abs(sx - (w["x1"] + w["x2"]) / 2.0)
            else:
                dist = min(abs(sx - w["x1"]), abs(sx - w["x2"])) + 50
            # Prefer the same line strongly.
            dist += abs(sy - w["yc"]) * 4
            if dist < best_dist:
                best_dist = dist
                best = w
        if best is not None and best_dist < 160:
            return [best["text"]]
        return []

    horizontally = abs(ey - sy) <= 26

    if horizontally:
        minx, maxx = sorted((sx, ex))
        band_cy = (sy + ey) / 2.0
        result: list[str] = []
        candidate_lines = [
            ln for ln in lines
            if ln["y1"] - 10 <= band_cy <= ln["y2"] + 10
        ]
        if not candidate_lines:
            candidate_lines = [
                ln for ln in lines
                if abs(ln["yc"] - band_cy) <= 30
            ]
        for ln in candidate_lines:
            picked = [
                w["text"] for w in ln["words"]
                if w["x2"] >= minx - 2 and w["x1"] <= maxx + 2
            ]
            if picked:
                result.append(" ".join(picked))
        return result

    # Multi-line selection, in reading order like a browser.
    top_to_bottom = ey >= sy
    ymin = min(sy, ey)
    ymax = max(sy, ey)
    selected_lines: list[dict] = [
        ln for ln in lines
        if ln["y2"] >= ymin - 12 and ln["y1"] <= ymax + 12
    ]
    selected_lines.sort(key=lambda ln: (ln["yc"], ln["x1"]))
    if not selected_lines:
        return []

    upper = selected_lines[0]
    lower = selected_lines[-1]
    result = []
    for ln in selected_lines:
        words = ln["words"]
        if len(selected_lines) == 1:
            minx, maxx = sorted((sx, ex))
            picked = [w for w in words if w["x2"] >= minx - 2 and w["x1"] <= maxx + 2]
        elif ln is upper and top_to_bottom:
            picked = [w for w in words if w["x2"] >= sx - 2]
        elif ln is lower and top_to_bottom:
            picked = [w for w in words if w["x1"] <= ex + 2]
        elif ln is upper and not top_to_bottom:
            picked = [w for w in words if w["x1"] <= ex + 2]
        elif ln is lower and not top_to_bottom:
            picked = [w for w in words if w["x2"] >= sx - 2]
        else:
            picked = list(words)
        if picked:
            result.append(" ".join(w["text"] for w in picked))
    return result


def translate_image(image, mode: str, points: tuple[float, float, float, float] | None,
                    crop_origin: tuple[int, int]) -> str:
    from kizurium_translator.config import load as load_config
    from kizurium_translator.live import runtime, translate_many
    from kizurium_translator.live import configure
    from kizurium_translator.ocr.universal import universal_ocr_lines

    conf = load_config()
    configure(conf)
    try:
        lines = universal_ocr_lines(image)
        if mode == "text" and points is not None:
            sx, sy, ex, ey = points
            ox, oy = crop_origin
            boxes = _word_boxes(lines, ox, oy)
            selected_lines = _select_words(boxes, sx, sy, ex, ey)
            if not selected_lines:
                # Fall back to the visible text in the small crop.
                selected_lines = [ln["text"] for ln in boxes]
            text_lines = selected_lines
            if not text_lines:
                raise RuntimeError("no text found in the selected area")
        else:
            from kizurium_translator.ocr.universal import universal_ocr_text
            text = universal_ocr_text(image)
            if not text.strip():
                raise RuntimeError("no text found in the selected area")
            text_lines = [ln.strip() for ln in text.splitlines() if ln.strip()]

        if not text_lines:
            raise RuntimeError("no text found in the selected area")
        cache: dict[str, str] = {}
        translated = translate_many(text_lines, cache)
        return "\n".join(translated)
    finally:
        try:
            runtime.shutdown()
        except Exception:  # noqa: BLE001
            pass


def run_geom(geom: str) -> str:
    png = grab_png(geom)
    from PIL import Image
    image = Image.open(io.BytesIO(png)).convert("RGB")
    return translate_image(image, "geom", None, (0, 0))


def monitor_bounds(x: float, y: float) -> tuple[int, int, int, int] | None:
    """Logical monitor rectangle around a point, for clamping the crop."""
    try:
        res = subprocess.run(
            ["hyprctl", "monitors", "-j"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=2,
        )
        import json
        monitors = json.loads(res.stdout or "[]")
    except Exception:  # noqa: BLE001
        return None
    for m in monitors:
        if str(m.get("name", "")).startswith("HEADLESS"):
            continue
        try:
            mx = int(m.get("x", 0))
            my = int(m.get("y", 0))
            scale = float(m.get("scale", 1.0)) or 1.0
            mw = int(round(float(m.get("width", 0)) / scale))
            mh = int(round(float(m.get("height", 0)) / scale))
        except (TypeError, ValueError):
            continue
        if mx <= x <= mx + mw and my <= y <= my + mh:
            return (mx, my, mx + mw, my + mh)
    return None


def run_text(payload: str) -> str:
    nums = [int(round(float(x))) for x in re.findall(r"-?\d+(?:\.\d+)?", payload)]
    if len(nums) != 4:
        raise ValueError(f"bad text selection {payload!r}, expected 'x1,y1 x2,y2'")
    x1, y1, x2, y2 = nums
    sx, sy = x1, y1
    ex, ey = x2, y2
    pad_x, pad_y = 24, 22
    gx = min(x1, x2) - pad_x
    gy = min(y1, y2) - pad_y
    gx2 = max(x1, x2) + pad_x
    gy2 = max(y1, y2) + pad_y
    bounds = monitor_bounds((x1 + x2) / 2.0, (y1 + y2) / 2.0)
    if bounds is not None:
        bx1, by1, bx2, by2 = bounds
        gx = max(bx1, gx)
        gy = max(by1, gy)
        gx2 = min(bx2, gx2)
        gy2 = min(by2, gy2)
    gx = max(0, gx)
    gy = max(0, gy)
    geom = f"{gx},{gy} {max(1, gx2 - gx)}x{max(1, gy2 - gy)}"
    png = grab_png(geom)
    from PIL import Image
    image = Image.open(io.BytesIO(png)).convert("RGB")
    return translate_image(image, "text", (sx, sy, ex, ey), (gx, gy))


def run_selection(text: str) -> str:
    """Translate text already selected in an application."""
    text_lines = [ln.strip() for ln in str(text).splitlines() if ln.strip()]
    if not text_lines:
        raise RuntimeError("no text selected")
    from kizurium_translator.config import load as load_config
    from kizurium_translator.live import runtime, translate_many
    from kizurium_translator.live import configure

    configure(load_config())
    try:
        cache: dict[str, str] = {}
        translated = translate_many(text_lines, cache)
        return "\n".join(translated)
    finally:
        try:
            runtime.shutdown()
        except Exception:  # noqa: BLE001
            pass


def main() -> int:
    if len(sys.argv) < 3 or sys.argv[1] not in {"geom", "text", "selection"}:
        print(
            f'usage: {sys.argv[0]} geom "x,y WxH"\n'
            f'       {sys.argv[0]} text "x1,y1 x2,y2"\n'
            f'       {sys.argv[0]} selection "text"',
            file=sys.stderr,
        )
        return 2
    try:
        if sys.argv[1] == "geom":
            result = run_geom(sys.argv[2])
        elif sys.argv[1] == "text":
            result = run_text(sys.argv[2])
        else:
            result = run_selection(sys.argv[2])
    except Exception as exc:  # noqa: BLE001
        print(f"error: {exc}", file=sys.stderr)
        return 1
    if not result.strip():
        print("error: translation came back empty", file=sys.stderr)
        return 1
    print(result, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
