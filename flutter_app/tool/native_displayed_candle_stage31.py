"""Compare native chart pixels to displayed OHLC and optional Flutter PNGs."""
import csv
from datetime import datetime, timezone, timedelta
from hashlib import sha256
from io import StringIO
import json
from pathlib import Path
from statistics import median
import sys

from PIL import Image, ImageDraw

_PALETTES = {
    "native": ((242, 54, 69), (8, 153, 129)),
    "default": ((229, 57, 53), (0, 137, 123)),
    "snapped": ((242, 54, 69), (8, 153, 129)),
    "wick-floor": ((242, 54, 69), (8, 153, 129)),
}


def feature(pixels, center, pitch, slope, origin, bounds, row, label):
    left, top, right, bottom = bounds
    # Lock identity with independently fitted grid and displayed OHLC;
    # never use the fit as the measured boundary.
    o, h, l, c = [float(row[name]) for name in ("open", "high", "low", "close")]
    if not 0 < l <= min(o, c) <= max(o, c) <= h:
        raise ValueError("Invalid displayed OHLC row")
    up = c >= o
    color = _PALETTES[label][int(up)]

    def chromatic(pixel):
        if label != "default":
            return pixel == color
        # The default painter uses anti-aliased strokes of a different RGB.
        # There are no other overlays in its cropped candidate raster.
        r, g, b = pixel
        return (g-r >= 10 and b-r >= 10) if up else (r-g >= 10 and r-b >= 10)
    y = lambda price: round(origin + slope * price)
    x0 = max(left, round(center - pitch * .45))
    x1 = min(right, round(center + pitch * .45) + 1)
    y0 = max(top, y(h) - 8)
    y1 = min(bottom, y(l) + 9)
    runs = []
    for py in range(y0, y1):
        xs = [px for px in range(x0, x1) if chromatic(pixels[px, py])]
        if xs:
            if xs[0] == x0 or xs[-1] == x1 - 1:
                raise ValueError("Candle touches its ownership fence")
            runs.append((py, xs[0], xs[-1], len(xs)))
    body = [r for r in runs if r[3] >= (3 if label == "default" else 2)]
    if not body or runs[0][0] == y0 or runs[-1][0] == y1 - 1:
        raise ValueError("Candle missing or clipped at the scan bounds")
    _, xl, xr, width = max(body, key=lambda line: line[3])
    return (body[0][0], body[-1][0], runs[0][0], runs[-1][0], width,
            (xl + xr) / 2), (y(max(o, c)), y(min(o, c)), y(h), y(l))


def errors(a, b, fields):
    return {key: {"median_abs_px": median(ds), "max_abs_px": max(ds)}
            for j, key in enumerate(fields)
            if (ds := [abs(x[j] - y[j]) for x, y in zip(a, b, strict=True)])}


def report(folder):
    manifest = json.loads((folder / "render-input.json").read_bytes())
    raw = (folder / manifest["source"]).read_bytes()
    if sha256(raw).hexdigest() != manifest["source_sha256"]:
        raise ValueError("Displayed OHLC source fingerprint mismatch")
    rows = list(csv.DictReader(StringIO(raw.decode("utf-8-sig"))))
    start = datetime(2026, 12, 10, 17, 15, tzinfo=timezone.utc)
    expected = [(start + timedelta(minutes=5*i)).strftime("%H:%M") for i in range(61)]
    if [row["utc_time"] for row in rows] != expected:
        raise ValueError("Unexpected timestamp range")
    labels = ("body_top", "body_bottom", "wick_top", "wick_bottom", "body_width", "body_center_x")
    captures = {}
    for case in manifest["captures"]:
        name = case["name"]
        cal = json.loads((folder / case["calibration"]).read_bytes())
        vp = cal["viewport"]
        ref = folder / f"TradingView-zoom{name}.png"
        if sha256(ref.read_bytes()).hexdigest() != cal["reference_sha256"]:
            raise ValueError("Native PNG fingerprint mismatch")
        left, top, right, bottom = vp["plot_box"]
        box_size = right - left, bottom - top
        images = {"native": Image.open(ref).convert("RGB").crop(tuple(vp["plot_box"]))}
        for label in ("default", "snapped", "wick-floor"):
            candidate = folder / f"TradeLab-{name}-{label}.png"
            if candidate.is_file():
                img = Image.open(candidate).convert("RGB")
                if img.size != box_size:
                    raise ValueError("Candidate raster has a different plot size")
                images[label] = img
        first, last = [(n - int(start.timestamp() * 1000)) // 300_000 for n in vp["open_utc_ms"]]
        pitch, x0 = vp["bar_spacing_px"], vp["first_center_x"] - left
        slope, y0 = vp["price_fit_px_per_unit"], vp["price_fit_origin_y"] - top
        geometry = {}
        expected_y = []
        misses = {}
        for label, img in images.items():
            geometry[label] = {}
            misses[label] = []
            for i, row in enumerate(rows[first:last+1]):
                try:
                    edge, pred = feature(img.load(), x0 + pitch*i, pitch, slope, y0,
                                         (0, 0, *box_size), row, label)
                except ValueError as e:
                    misses[label].append({"utc_time": row["utc_time"], "reason": str(e)})
                    continue
                geometry[label][i] = edge
                if label == "native":
                    expected_y.append(pred)
        native = geometry["native"]
        result = {"slots": last - first + 1, "measured_candles": {
            k: len(v) for k, v in geometry.items()}, "missing": misses,
            "native_vs_displayed_ohlc": errors(list(native.values()), expected_y, labels[:4]),
            "candidate_vs_native": {}}
        for label, local in geometry.items():
            if label == "native":
                continue
            shared = sorted(set(native) & set(local))
            if not shared:
                continue
            result["candidate_vs_native"][label] = {
                "measured_common_candles": len(shared),
                "geometry_errors": errors([native[i] for i in shared],
                                          [local[i] for i in shared], labels)}
            # Diagnostic contour overlay, separate from the raw evidence.
            overlay = images["native"].copy()
            draw = ImageDraw.Draw(overlay)
            for i in shared:
                x = round(x0 + pitch*i)
                for j in range(4):
                    if native[i][j] != local[i][j]:
                        draw.line((x-2, local[i][j], x+2, local[i][j]), fill="#9a48ff")
            overlay.save(folder / f"overlay-{name}-{label}.png", format="PNG")
        captures[name] = result
    return {"scope": "isolated chart geometry; guest displayed OHLC only; native volume rounded",
            "source_sha256": manifest["source_sha256"], "captures": captures,
            "excludes": ["raw native OHLCV equality", "volume overlay", "axes and labels",
                         "chart tools", "gesture performance", "production UI"]}


if __name__ == "__main__":
    print(json.dumps(report(Path(sys.argv[1])), indent=2, sort_keys=True))
