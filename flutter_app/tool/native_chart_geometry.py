"""Fit measured TradingView ruler marks; probe independent candle pixels.

This diagnostic never promotes a capture to pixel parity. It never rescales
the reference or learns the transform from candle colors. Click/read ruler
labels yourself; enter their image-space grid coordinates in a private JSON.
"""
import argparse
from dataclasses import dataclass
import json
import math
from pathlib import Path
from statistics import fmean
from io import BytesIO

from PIL import Image, ImageDraw

from native_chart_viewport import checked_file, hash_bytes, parse_meta, parse_logs


@dataclass(frozen=True)
class Fit:
    origin: float
    slope: float
    max_residual: float
    point_count: int

    def at(self, index):
        return self.origin + self.slope * index


def fit(points, direction):
    if len(points) < 3 or len({value for value, _ in points}) != len(points):
        raise ValueError("At least three distinct labelled ticks per ruler required")
    mx, my = fmean(x for x, _ in points), fmean(y for _, y in points)
    denominator = sum((x - mx) ** 2 for x, _ in points)
    slope = sum((x - mx) * (y - my) for x, y in points) / denominator
    origin = my - slope * mx
    residual = max(abs(origin + slope * x - y) for x, y in points)
    if not math.isfinite(slope) or direction * slope <= 0 or residual > 1.25:
        raise ValueError("Labelled ticks do not define the expected linear transform")
    return Fit(origin, slope, residual, len(points))


def bounded_point(value, lo, hi):
    return type(value) is int and lo <= value < hi


def supported(pixel, axis, coordinate, bounds):
    left, top, right, bottom = bounds
    # Grid detector for a light reference: neutral non-white pixels alone do
    # not confer provenance. Require an extended, repeatedly marked ruler row.
    locations = (((x, coordinate) for x in range(left, right)) if axis == "y"
                 else ((coordinate, y) for y in range(top, bottom)))
    count = sum(1 for point in locations if (
        min(pixel[point]) >= 160 and max(pixel[point]) <= 245
        and max(pixel[point]) - min(pixel[point]) <= 12
    ))
    return count >= min(40, ((right - left) if axis == "y" else (bottom - top)) // 5)


def verify_grid(pixels, anchors, axis, bounds):
    for _, at in anchors:
        if not supported(pixels, axis, at, bounds):
            raise ValueError(f"Missing observed {axis} grid support at {at}")


def native_color(rgb, up):
    red, green, blue = rgb
    if up:
        return green - red >= 23 and blue - red >= 16 and green >= blue - 28
    return red - green >= 34 and red - blue >= 17


def nearest_tip(pixels, x, y, up, bounds):
    left, top, right, bottom = bounds
    found = []
    for px in (round(x) - 1, round(x), round(x) + 1):
        if not left <= px < right:
            continue
        for py in range(round(y) - 3, round(y) + 4):
            if top + 1 <= py < bottom - 1 and native_color(pixels[px, py], up):
                found.append((px, py))
    return min(found, key=lambda p: (p[0] - x) ** 2 + (p[1] - y) ** 2) if found else None


def calibrate(capture, digest, source_logs, original, verified_png, annotation):
    if (capture["raw_audit_sha256"] != hash_bytes(source_logs[0])
            or capture["raw_logs_sha256"] != hash_bytes(source_logs[1])
            or capture["original_full_jpeg_sha256"] != hash_bytes(original)
            or capture["normalized_ohlcv_sha256"] != digest
            or hash_bytes(verified_png) != capture["derived_png_sha256"]
            or annotation["reference_sha256"] != capture["derived_png_sha256"]):
        raise ValueError("Ruler annotation is not bound to the exact audited capture")
    audit = json.loads(source_logs[0])
    before, after = parse_meta(audit["before_meta"]), parse_meta(audit["after_meta"])
    if before != after or capture["crop_css_pixels"] != audit["clip"]:
        raise ValueError("Original viewport differs before and after")
    rows, _ = parse_logs(source_logs[1], before)
    if hash_bytes(json.dumps(rows, ensure_ascii=True, separators=(",", ":")).encode()) != digest:
        raise ValueError("Validated candles do not match the audited OHLCV")
    with Image.open(BytesIO(original), formats=("JPEG",)) as ref:
        x, y, w, h = (audit["clip"][key] for key in ("x", "y", "width", "height"))
        if not (0 <= x < x+w <= ref.width and 0 <= y < y+h <= ref.height and ref.width * ref.height <= 4_000_000):
            raise ValueError("Original capture geometry is outside accepted bounds")
        image = ref.crop((x, y, x+w, y+h)).convert("RGB")
    with Image.open(BytesIO(verified_png), formats=("PNG",)) as decoded:
        if decoded.size != image.size or decoded.convert("RGB").tobytes() != image.tobytes():
            raise ValueError("Derived PNG pixels do not match the original crop")
    left, top, right, bottom = bounds = annotation["plot_box"]
    if any(type(v) is not int for v in bounds) or not (0 <= left < right <= image.width and 0 <= top < bottom <= image.height):
        raise ValueError("Plot crop must be inside the original reference")
    points = annotation["price_marks"]
    if any(type(p) not in (int, float) or not math.isfinite(p) or not bounded_point(y, top, bottom)
           for p, y in points):
        raise ValueError("Invalid price marks")
    index_by_time = {r[0]: index for index, r in enumerate(rows)}
    if any(type(t) is not int or t not in index_by_time or not bounded_point(x, left, right)
           for t, x in annotation["time_marks"]):
        raise ValueError("Invalid timestamp marks")
    time_points = [(index_by_time[t], x) for t, x in annotation["time_marks"]]
    pxl = image.load()
    verify_grid(pxl, points, "y", bounds)
    verify_grid(pxl, time_points, "x", bounds)
    time, value = fit(time_points, 1), fit(points, -1)
    if time.slope < 1.5 or not left - 1.5 <= time.at(0) < left + time.slope or not right - time.slope - 1 <= time.at(len(rows)-1) < right + 1.5:
        raise ValueError("Visible bars do not span the annotated horizontal plot")
    overlay = image.copy()
    draw = ImageDraw.Draw(overlay)
    candles = []
    for i, row in enumerate(rows):
        o, high, low, close = map(float, row[2:6])
        x, yh, yl = time.at(i), value.at(high), value.at(low)
        entry = {"bar_index": i, "center_x": x, "high_y": yh, "low_y": yl}
        body = value.at(o), value.at(close)
        entry["body_range_y"] = sorted(body)
        entry["inside"] = left <= x < right and top <= yh <= yl < bottom
        if entry["inside"]:
            for name, price_y in (("high", yh), ("low", yl)):
                guide = nearest_tip(pxl, x, price_y, close >= o, bounds)
                entry[name+"_rgb_neighbor"] = guide
                # Main geometry layer is the projected OHLC; tiny cyan/red
                # dots are predictions, not observed candle IDs.
                color = "#2848F0" if name == "high" else "#E7319D"
                xi, yi = round(x), round(price_y)
                draw.point((xi, yi), fill=color)
                draw.point((xi, min(bottom - 1, yi + (1 if name == "high" else -1))), fill=color)
        candles.append(entry)
    result = {
        "status": "native_ruler_fit_diagnostic_only",
        "native_png_was_losslessly_captured": False,
        "pixel_parity_eligible": False,
        "scope": "Original JPEG and original sealed OHLCV; RGB neighbors may belong to another overlapping candle or overlay",
        "reasons_not_exact": ["JPEG-origin crop", "unremoved overlays and secondary pane",
                              "unverified exact DPR / paint sampling", "no same-viewport Flutter render compared"],
        "data_sha256": digest,
        "original_photo_sha256": hash_bytes(original),
        "bars": len(rows),
        "plot_box": bounds,
        "time_fit": vars(time),
        "price_fit": vars(value),
        "in_plot": sum(entry["inside"] for entry in candles),
        "near_color": {key: sum(bool(entry.get(key+"_rgb_neighbor")) for entry in candles) for key in ("high", "low")},
        "price_min_estimate": (bottom - value.origin) / value.slope,
        "price_max_estimate": (top - value.origin) / value.slope,
        "candles": candles,
    }
    return result, overlay


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("capture", "validated", "marks", "output"):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    receipt = json.loads(checked_file(args.validated / "native-viewport-receipt.json"))
    raw = (checked_file(args.capture / "native-capture.json"),
           checked_file(args.capture / "native-viewport-logs.csv"))
    original = checked_file(args.capture / "native-viewport-full.private.jpg")
    marks = json.loads(checked_file(args.marks))
    png = checked_file(args.validated / "native-viewport-crop.from-jpeg.png")
    output, overlay = calibrate(receipt, receipt["normalized_ohlcv_sha256"], raw, original, png, marks)
    args.output.mkdir(mode=0o700, exist_ok=False)
    with (args.output / "native-projection-overlay.png").open("xb") as handle:
        overlay.save(handle, format="PNG")
    with (args.output / "native-ruler-fit.json").open("x", encoding="utf-8") as handle:
        json.dump(output, handle, indent=2, allow_nan=False)
        handle.write("\n")
    print(json.dumps({k: v for k, v in output.items() if k != "candles"}, indent=2))


if __name__ == "__main__":
    main()
