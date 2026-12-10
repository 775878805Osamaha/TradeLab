"""Offline clean-capture gate: independently measure three native pixel crops.

The supplied horizontal slots identify candle order only. All vertical
positions, body widths and wicks are measured from screenshot pixels. This
tool does not authenticate provenance or certify visual parity.
"""

from argparse import ArgumentParser
from collections import Counter
from itertools import groupby
from decimal import Decimal
import re
import json
from pathlib import Path
from statistics import median

from PIL import ImageChops, ImageDraw

from pine_pixel_compare import checked_calibration, read_image, strict_object
from native_chart_viewport import checked_file, decimal_value, hash_bytes, utc_ms


def _rect(raw, size):
    if (type(raw) is not list or len(raw) != 4 or any(type(v) is not int for v in raw)
            or not (0 <= raw[0] < raw[2] <= size[0] and 0 <= raw[1] < raw[3] <= size[1])):
        raise ValueError("Malformed pixel rectangle")
    return tuple(raw)


def _colors(raw):
    if (type(raw) is not list or not 1 <= len(raw) <= 12 or any(
            type(rgb) is not list or len(rgb) != 3
            or any(type(v) is not int or not 0 <= v <= 255 for v in rgb)
            for rgb in raw)):
        raise ValueError("Declare exact, sampled RGB color cores")
    return set(map(tuple, raw))


def measure(image, fence, core, forbidden):
    l, t, r, b = fence
    pixels = image.load()
    rows = []
    for y in range(t, b):
        hit = [x for x in range(l, r) if pixels[x, y] in core]
        if hit:
            if hit[-1] - hit[0] + 1 != len(hit):
                return None, "split_color_run"
            rows.append((y, hit[0], hit[-1] + 1))
    if len(rows) < 3:
        return None, "short_or_missing_color_core"
    if any(q[0] != p[0] + 1 or max(p[1], q[1]) >= min(p[2], q[2])
           for p, q in zip(rows, rows[1:])):
        return None, "disconnected_or_overlapping_color_cores"
    first, last = rows[0][0], rows[-1][0]
    left, right = min(p[1] for p in rows), max(p[2] for p in rows)
    if first <= t or last >= b - 1 or left <= l or right >= r:
        return None, "touches_slot_or_plot_boundary"
    if any(x0 < right + 1 and x1 > left - 1 and y0 < last + 2 and y1 > first - 1
           for x0, y0, x1, y1 in forbidden):
        return None, "occlusion_intersects_trace"
    widths = [x1 - x0 for _, x0, x1 in rows]
    wide = max(widths)
    result = {"outer_top": first, "outer_bottom": last, "outer_width": wide}
    # Narrow spans above/below a unique, contiguous widest run are measured
    # without assuming that a doji has a body or both wicks are visible.
    bands = [list(g) for is_wide, g in groupby(range(len(rows)), key=lambda i: widths[i] == wide)
             if is_wide]
    if len(bands) != 1 or wide < 2:
        return result, "silhouette_only"
    start, stop = bands[0][0], bands[0][-1]
    if start == 0 or stop == len(rows) - 1:
        return result, "silhouette_only"
    median_center = lambda run: median((x0 + x1) / 2 for _, x0, x1 in run)
    centers = [median_center(rows[:start]), median_center(rows[stop + 1:])]
    if abs(centers[0] - centers[1]) > 1:
        return result, "silhouette_only"
    result.update(body_top=rows[start][0], body_bottom=rows[stop][0],
                  body_center=median_center(rows[start:stop+1]), body_width=wide,
                  body_height=stop-start+1, wick_center_top=centers[0],
                  wick_center_bottom=centers[1], wick_width_top=median(widths[:start]),
                  wick_width_bottom=median(widths[stop+1:]))
    return result, "body_and_wicks"


def endpoint_blends(image, fence, core, geometry, forbidden):
    """Report only colors consistent with an adjacent partial-coverage pixel.

    This diagnostic never moves an exact-core endpoint. With no full core or
    no uniform local background, there is no estimate. Even a successful
    result is not provenance for a pixel (another layer can share its RGB).
    """
    left, top, right, bottom = fence
    px = image.load()
    if geometry is None or "body_width" not in geometry:
        return {}
    results = {}
    for name, step in (("top", -1), ("bottom", 1)):
        y_core = geometry["outer_" + name]
        y = y_core + step
        center = geometry["wick_center_" + name]
        width = geometry["wick_width_" + name]
        # Deliberately support only the unambiguous one-physical-pixel case.
        x = int(center)
        if not (width == 1 and center == x + 0.5 and left < x < right-1
                and top <= y+step < bottom and top <= y < bottom):
            continue
        if any(l < x+2 and r > x-1 and t <= max(y, y+step) and b > min(y, y+step)
               for l, t, r, b in forbidden):
            results[name] = {"status": "near_occlusion"}
            continue
        fg = px[x, y_core]
        if fg not in core:
            results[name] = {"status": "center_not_in_endpoint_core"}
            continue
        bg = px[x-1, y]
        if any(px[sx, sy] != bg
               for sx, sy in ((x+1, y), (x-1, y+step), (x, y+step), (x+1, y+step))):
            results[name] = {"status": "nonuniform_background"}
            continue
        candidate = px[x, y]
        if candidate == bg:
            results[name] = {"status": "background"}
            continue
        d = [f-b for f, b in zip(fg, bg)]
        leverage = sum(v*v for v in d)
        if leverage < 24*24:
            results[name] = {"status": "low_contrast"}
            continue
        alpha = sum((c-b)*v for c, b, v in zip(candidate, bg, d)) / leverage
        residual = max(abs(c-b-alpha*v) for c, b, v in zip(candidate, bg, d))
        if not 0.04 <= alpha < 0.98 or residual > 1.0:
            results[name] = {"status": "not_consistent_with_rgb_blend"}
            continue
        results[name] = {"status": "consistent_with_rgb_blend", "candidate_y": y,
                         "mix_fraction": round(alpha, 4), "max_rgb_residual": round(residual, 4)}
    return results


def _metrics(reference, candidate, area):
    difference = ImageChops.difference(reference.crop(area), candidate.crop(area))
    histogram = difference.histogram()
    n = difference.width * difference.height
    return {
        "pixels": n,
        "channel_mae": [sum(i * histogram[c * 256 + i] for i in range(256))/n
                        for c in range(3)],
        "channel_max": [max(i for i in range(256) if histogram[c * 256 + i])
                        for c in range(3)],
    }


def compare(manifest, out):
    spec = json.loads(checked_file(manifest), object_pairs_hook=strict_object)
    if set(spec) != {"reference", "before", "after", "regions", "slots",
                      "bar_spacing_px", "price_precision", "time_alignment_sha256", "sealed_rows"}:
        raise ValueError("Expected complete clean candle triplet contract")
    if (type(spec["bar_spacing_px"]) not in (int, float)
            or not 3 < spec["bar_spacing_px"] <= 100
            or type(spec["price_precision"]) is not int or not 0 <= spec["price_precision"] <= 12):
        raise ValueError("Invalid candle spacing or precision")
    if not re.fullmatch(r"[a-f0-9]{64}", spec["time_alignment_sha256"]):
        raise ValueError("Missing independent time alignment evidence")
    captures = [spec[k] for k in ("reference", "before", "after")]
    if [a.get("method") for a in captures] != ["TradingView original PNG",
                                                 "TradeLab isolated PNG", "TradeLab isolated PNG"]:
        raise ValueError("Original PNG and isolated before/after PNG captures required")
    cal = captures[0]["calibration"]
    for capture in captures:
        checked_calibration(capture["calibration"])
        if (capture["calibration"] != cal or capture.get("overlays_hidden") is not True
                or capture.get("crosshair_hidden") is not True):
            raise ValueError("Incompatible chart calibration or non-clean capture")
    inputs = [read_image(c, manifest.parent) for c in captures]
    native_hash = inputs[0][1]
    if any(digest == native_hash for _, digest, _ in inputs[1:]):
        raise ValueError("Native and TradeLab inputs cannot be the same file")
    if any(metadata != inputs[0][2] or size.size != inputs[0][0].size
           for size, _, metadata in inputs[1:]):
        raise ValueError("Viewport or color encoding mismatch")
    size = inputs[0][0].size
    if size != (cal["pane_width"], cal["pane_height"]):
        raise ValueError("Declared crop dimensions differ")
    if any(image.getchannel("A").getextrema() != (255, 255) for image, _, _ in inputs):
        raise ValueError("Expected fully composited pixels")
    images = [image.convert("RGB") for image, _, _ in inputs]
    regions = spec["regions"]
    if set(regions) != {"plot", "price_axis", "time_axis"}:
        raise ValueError("Name plot, price axis and time axis pixel regions")
    areas = {key: _rect(rect, size) for key, rect in regions.items()}
    left, top, right, bottom = areas["plot"]
    # Do not assign arbitrary market-data coordinates to pixel differences.
    previous = left
    slots = spec["slots"]
    if type(slots) is not list or not 1 <= len(slots) <= 2000:
        raise ValueError("At least one independently predeclared visible candle slot required")
    rows_data = json.loads(checked_file(manifest.parent / spec["sealed_rows"]),
                           object_pairs_hook=strict_object)
    if (type(rows_data) is not list or len(rows_data) != len(slots)
            or hash_bytes(json.dumps(rows_data, ensure_ascii=True,
                                     separators=(",", ":")).encode()) != cal["data_sha256"]):
        raise ValueError("Visible slots must correspond to pinned complete OHLCV rows")
    start, end = map(utc_ms, (cal["start_utc"], cal["end_utc"]))
    previous_close = start
    for row in rows_data:
        if (type(row) is not list or len(row) != 7
                or type(row[0]) is not int or type(row[1]) is not int
                or not previous_close <= row[0] < row[1] <= end):
            raise ValueError("Unordered or out-of-range sealed OHLCV rows")
        o, h, lo, c, _ = map(decimal_value, row[2:])
        if not 0 < lo <= min(o, c) <= max(o, c) <= h:
            raise ValueError("Invalid sealed candle bounds")
        previous_close = row[1]
    if rows_data[0][0] != start or rows_data[-1][1] != end:
        raise ValueError("Sealed rows do not enclose the pinned capture interval")
    colors = [{key: _colors(c[key]) for key in ("up", "down")} for c in captures]
    for palette in colors:
        if palette["up"] & palette["down"]:
            raise ValueError("Overlapping direction palettes")
    no_measure = [[_rect(box, size) for box in c.get("occlusions", [])] for c in captures]
    if any(len(boxes) > 100 for boxes in no_measure):
        raise ValueError("Too many occlusion rectangles")
    overlay = images[2].copy()
    draw = ImageDraw.Draw(overlay)
    statuses = [Counter(), Counter(), Counter()]
    rows = []
    for index, slot in enumerate(slots):
        x0, x1, direction = slot
        if (type(x0) is not int or type(x1) is not int or not left <= previous <= x0 < x1 <= right
                or not 4 <= x1-x0 <= spec["bar_spacing_px"]+1 or direction not in ("up", "down")):
            raise ValueError("Slots must be ordered, nonoverlapping, bounded and independently labeled")
        if direction != ("up" if Decimal(rows_data[index][5]) >= Decimal(rows_data[index][2])
                          else "down"):
            raise ValueError("Slot direction does not correspond to its pinned OHLC row")
        previous = x1
        row = {"bar_open_ms": rows_data[index][0]}
        for k, key in enumerate(("reference", "before", "after")):
            geometry, status = measure(images[k], (x0, top, x1, bottom), colors[k][direction],
                                       no_measure[k])
            statuses[k][status] += 1
            row[key] = dict(geometry=geometry, status=status,
                            endpoint_diagnostics=endpoint_blends(
                                images[k], (x0, top, x1, bottom), colors[k][direction],
                                geometry, no_measure[k]))
        ref, before, after = [row[k]["geometry"] for k in ("reference", "before", "after")]
        for k, geo in (("before_delta", before), ("after_delta", after)):
            row[k] = ({metric: geo[metric]-ref[metric] for metric in sorted(geo.keys() & ref.keys())}
                      if geo and ref else None)
        for geo, color in ((ref, "#0093ff"), (after, "#ff0093")):
            if geo:
                x = geo.get("body_center", (x0+x1)/2)
                for key in ("outer_top", "outer_bottom"):
                    y = geo[key]
                    draw.line((x-2, y, x+2, y), fill=color)
                if "body_width" in geo:
                    left_body = x - geo["body_width"] / 2
                    draw.rectangle((left_body, geo["body_top"],
                                    left_body + geo["body_width"] - 1, geo["body_bottom"]),
                                   outline=color)
        rows.append(dict(slot=index, **row))
    heatmap = ImageChops.difference(images[0], images[2])
    out.mkdir(mode=0o700, exist_ok=False)
    for name, picture in zip(("native-reference", "tradelab-before", "tradelab-after",
                              "geometry-overlay", "pixel-heatmap"), [*images, overlay, heatmap]):
        with (out / f"{name}.png").open("xb") as handle:
            picture.save(handle, format="PNG")
    def raster_spacing(key):
        centers = [(r.get(key, {}).get("geometry") or {}).get("body_center") for r in rows]
        return [right-left if left is not None and right is not None else None
                for left, right in zip(centers, centers[1:])]
    def statistics(metric_deltas):
        keys = set().union(*(d.keys() for d in metric_deltas if d))
        stats = {}
        for key in sorted(keys):
            values = [abs(d[key]) for d in metric_deltas if d and key in d]
            stats[key] = dict(count=len(values), median_abs=median(values), max_abs=max(values))
        return stats
    paired = {}
    for row in rows:
        a, b = row["before_delta"], row["after_delta"]
        if a is not None and b is not None:
            for key in a.keys() & b.keys():
                paired.setdefault(key, []).append((abs(a[key]), abs(b[key])))
    fair_ab = {key: dict(count=len(items),
                         better=sum(b < a for a, b in items),
                         equal=sum(b == a for a, b in items),
                         worse=sum(b > a for a, b in items),
                         median_before=median(a for a, _ in items),
                         median_after=median(b for _, b in items))
               for key, items in sorted(paired.items())}
    report = dict(
        protocol="clean-candle-raster-triplet-v2",
        endpoint_diagnostics_scope=("One-pixel full-core wick endpoints only; partial colors "
                                    "are diagnostics, not geometry or layer attribution"),
        scope="declared provenance, independently measured color cores; no parity verdict",
        ab_common_measurable_only=fair_ab, palette_values=colors_as_json(colors), capture_hashes=[data[1] for data in inputs],
        time_alignment_sha256=spec["time_alignment_sha256"], calibration=cal,
        region_metrics={key: {label: _metrics(images[0], other, box)
                              for label, other in zip(("before", "after"), images[1:])}
                        for key, box in areas.items()},
        coverage=[dict(c) for c in statuses], declared_visible_slots=len(rows), rows=rows,
        measured_body_center_spacings_px={key: raster_spacing(key)
                                          for key in ("reference", "before", "after")},
        geometry_summary={key: statistics([r[key] for r in rows])
                          for key in ("before_delta", "after_delta")})
    with (out / "receipt.json").open("x", encoding="utf8") as handle:
        json.dump(report, handle, indent=2, allow_nan=False)
    return report


def colors_as_json(palettes):
    return [{name: sorted(values) for name, values in palette.items()} for palette in palettes]


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("new_output", type=Path)
    args = parser.parse_args()
    output = compare(args.manifest, args.new_output)
    print(json.dumps({key: output[key] for key in ("capture_hashes", "coverage",
                                                   "declared_visible_slots", "geometry_summary")}))
