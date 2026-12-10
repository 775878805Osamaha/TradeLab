"""Measure isolated candle raster geometry inside one approximate JPEG viewport.

Regions and candidate eligibility are fixed before reading RGB. The fitter's
OHLC projections only provide identity isolation and a roomy search fence;
each renderer's chromatic trace endpoints/widths are measured independently.
No resizing, registration, fitted matching or absent-candle imputation.
"""
import argparse
from collections import Counter
import json
import math
from pathlib import Path
from statistics import median

from PIL import ImageDraw

from archived_chart_raster_diagnostic import read_candidate, read_png
from native_chart_geometry import native_color
from native_chart_viewport import checked_file, hash_bytes


def safe_roi(allowed, banned, fence):
    left, top, right, bottom = fence

    def contained(b):
        return b[0] <= left and b[1] <= top and b[2] >= right and b[3] >= bottom

    def touches(b):
        return b[0] < right and b[2] > left and b[1] < bottom and b[3] > top

    return contained(allowed) and not any(touches(b) for b in banned)


def components(rows, gap):
    pieces = []
    for y in sorted(rows):
        if not pieces or y - pieces[-1][-1] > gap:
            pieces.append([])
        pieces[-1].append(y)
    return sorted(pieces, key=len, reverse=True)


def measure(image, box, up):
    left, top, right, bottom = box
    pixels = image.load()
    rows = {}
    for y in range(top, bottom):
        xs = [x for x in range(left, right) if native_color(pixels[x, y], up)]
        if xs:
            if xs[-1] - xs[0] + 1 != len(xs):
                return None, "split_columns"
            rows[y] = xs
    runs = components(rows, 3)
    if not runs or len(runs[0]) < 12:
        return None, "too_few_directional_rows"
    substantial = runs[0]
    if len(runs) > 1 and len(runs[1]) >= 3:
        return None, "multiple_vertical_runs"
    start, stop = substantial[0], substantial[-1]
    if start <= top + 1 or stop >= bottom - 2:
        return None, "trace_touches_search_fence"
    if len(substantial) / (1 + stop - start) < .82:
        return None, "discontinuous_trace"
    # The row width, rather than inferred OHLC, supplies the distinction
    # between body and the narrower wick shoulders. If there is no distinct
    # widened run with two narrower shoulders, report a silhouette only.
    row_widths = [len(rows[y]) for y in substantial]
    base = min(row_widths)
    widened = [y for y in substantial if len(rows[y]) > base]
    body = None
    for segment in components(widened, 1):
        if len(segment) < 5:
            break
        a, b = segment[0], segment[-1]
        same = [part for part in components(widened, 1) if part != segment and len(part) >= 5]
        if same or a - start < 3 or stop - b < 3:
            continue
        if any(len(rows.get(y, [])) != base for y in [a - 2, a - 1, b + 1, b + 2]):
            continue
        body = {"top": a, "bottom": b, "width": median(len(rows[y]) for y in segment)}
        break
    tips = substantial[:min(3, len(substantial) // 2)] + substantial[-3:]
    return {
        "tip_center_x": median(x + .5 for y in tips for x in rows[y]),
        "top_y": start, "bottom_y": stop,
        "silhouette_width_px": median(row_widths),
        "body": body,
    }, None


def regions(value, size):
    width, height = size
    if not isinstance(value, list) or any(
        not isinstance(box, list) or len(box) != 4 or any(type(v) is not int for v in box)
        or not (0 <= box[0] < box[2] <= width and 0 <= box[1] < box[3] <= height)
        for box in value
    ):
        raise ValueError("Unsafe geometry regions")
    return value


def compare(native_dir, fit_file, region_file, candidate_path, output_dir):
    native = json.loads(checked_file(native_dir / "native-viewport-receipt.json"))
    expected = json.loads(checked_file(fit_file))
    annotations = json.loads(checked_file(region_file))
    source = json.loads(checked_file(native_dir / "private-candidate-render-input.json"))
    photo = checked_file(native_dir / "native-viewport-crop.from-jpeg.png")
    if not (
        hash_bytes(photo) == native["derived_png_sha256"] == annotations["reference_sha256"]
        and expected["original_photo_sha256"] == native["original_full_jpeg_sha256"]
        and expected["data_sha256"] == native["normalized_ohlcv_sha256"] == source["data_sha256"]
        and hash_bytes(json.dumps(source["rows"], ensure_ascii=True, separators=(",", ":")).encode()) == source["data_sha256"]
        and native["verified_lossless_native_pixels"] is False
    ):
        raise ValueError("Native calibration, annotations and original candle lineage differ")
    original = read_png(photo)
    witness = read_candidate(candidate_path, native, original.size, True)
    bounds = regions([annotations["allow_plot"]], original.size)[0]
    excludes = regions(annotations["exclude"], original.size)
    fit = expected["time_fit"]
    if not (1.5 <= fit["slope"] <= 30 and len(expected["candles"]) == len(source["rows"])):
        raise ValueError("Incompatible candle identity calibration")
    steps, rejections, all_rows = [], Counter(), []
    for geometry, bar in zip(expected["candles"], source["rows"]):
        steps.append((geometry["center_x"], geometry["high_y"], geometry["low_y"], float(bar[5]) >= float(bar[2])))
    candidate_png = witness.image.copy()
    reference_png = original.copy()
    geometry_pair = ImageDraw.Draw(candidate_png), ImageDraw.Draw(reference_png)
    for index, (x, high, low, up) in enumerate(steps):
        # Wheel zoom and compressed JPEG can bleed pigment across columns.
        # Reserve the full local slot; reject nearby in-direction bounds.
        left = math.ceil(x - fit["slope"] / 2 - .5)
        right = math.ceil(x + fit["slope"] / 2 - .5)
        fence = (left, math.floor(high)-8, right, math.ceil(low)+9)
        row = {"index": index, "search_box": fence}
        all_rows.append(row)
        if low - high < 20 or not safe_roi(bounds, excludes, fence):
            row["status"] = "clipped_occluded_or_too_small"
        elif any(
            up == nearby[3] and max(high, nearby[1]) < min(low, nearby[2]) + 8
            for nearby in steps[max(0, index-1):index] + steps[index+1:index+2]
        ):
            row["status"] = "same_color_neighbor_overlaps"
        else:
            base, base_error = measure(original, fence, up)
            actual, actual_error = measure(witness.image, fence, up)
            if base is None or actual is None:
                row["status"] = "ambiguous_native_or_flutter_trace"
                row["native_rejection"] = base_error
                row["flutter_rejection"] = actual_error
            else:
                row["status"] = "silhouettes_measured"
                row["native"], row["flutter"] = base, actual
                row["delta"] = {key: actual[key] - base[key] for key in (
                    "tip_center_x", "top_y", "bottom_y", "silhouette_width_px")}
                for painter, trace in zip(geometry_pair, [actual, base]):
                    cx = trace["tip_center_x"]
                    painter.line((cx - 3, trace["top_y"], cx + 3, trace["top_y"]), fill="#215dfa")
                    painter.line((cx - 3, trace["bottom_y"], cx + 3, trace["bottom_y"]), fill="#d41291")
        rejections[row["status"]] += 1
    measured = [row for row in all_rows if "delta" in row]
    body_measured = [row for row in measured if row["native"]["body"] and row["flutter"]["body"]]
    report = {
        "status": "archived_native_jpeg_geometry_diagnostic_only",
        "rules": "Prespecified unobstructed plot, no aligned resampling, ignore ambiguous neighbor identity; only independent chromatic spans",
        "data_sha256": source["data_sha256"], "candidate_sha256": witness.receipt["output_sha256"],
        "reference_sha256": hash_bytes(photo),
        "region_sha256": hash_bytes(checked_file(region_file)),
        "total_candles": len(all_rows), "counts": dict(rejections),
        "body_pairs_measurable": len(body_measured),
        "body_metrics_unavailable": not body_measured,
        "max_abs_silhouette_delta": {
            field: max(abs(row["delta"][field]) for row in measured)
            for field in measured[0]["delta"]
        } if measured else None,
        "median_abs_silhouette_delta": {
            field: median(abs(row["delta"][field]) for row in measured)
            for field in measured[0]["delta"]
        } if measured else None,
        "rows": all_rows,
    }
    output_dir.mkdir(mode=0o700, exist_ok=False)
    for name, picture in (("native-measured-tip-overlay.png", reference_png),
                          ("tradelab-measured-tip-overlay.png", candidate_png)):
        with (output_dir / name).open("xb") as handle:
            picture.save(handle, format="PNG")
    with (output_dir / "isolated-candle-raster-geometry.json").open("x", encoding="utf-8") as handle:
        json.dump(report, handle, sort_keys=True, indent=2, allow_nan=False)
    return {k: v for k, v in report.items() if k != "rows"}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("native", "fit", "regions", "candidate", "output"):
        p.add_argument(arg, type=Path)
    a = p.parse_args()
    print(json.dumps(compare(a.native, a.fit, a.regions, a.candidate, a.output), indent=2))
