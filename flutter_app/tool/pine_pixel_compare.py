"""Compare existing calibrated screenshots, never resize or auto-align them.

Run with Pillow in an isolated QA environment, not as an app dependency.
This compares pixels in the declared crops. It does not certify UI parity.
"""
from argparse import ArgumentParser
from datetime import datetime, timedelta
import hashlib
import json
import math
import re
from pathlib import Path

from PIL import Image

CALIBRATION_KEYS = {
    "symbol", "timeframe", "theme", "timezone", "price_min", "price_max",
    "price_scale", "start_utc", "end_utc", "pane_width", "pane_height",
    "device_pixel_ratio", "data_sha256", "configuration_sha256",
}
MAX_PIXELS = 4_000_000


def sha(data):
    return hashlib.sha256(data).hexdigest()


def pixels(image):
    flattened = getattr(image, "get_flattened_data", None)
    return flattened() if flattened is not None else image.getdata()


def strict_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate receipt field: {key}")
        result[key] = value
    return result


def sha256_string(value):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value) is not None


def bounded_number(value):
    return type(value) in (int, float) and abs(value) <= 1e100 and math.isfinite(value)


def utc_instant(raw):
    if not isinstance(raw, str) or "T" not in raw:
        raise ValueError("Capture interval requires explicit UTC datetimes")
    try:
        value = datetime.fromisoformat(raw)
    except ValueError:
        raise ValueError("Capture interval requires explicit UTC datetimes") from None
    if value.utcoffset() != timedelta():
        raise ValueError("Capture interval requires explicit UTC datetimes")
    return value


def checked_calibration(cal):
    if not isinstance(cal, dict) or set(cal) != CALIBRATION_KEYS:
        raise ValueError("Calibration is missing required information")
    for name in ("symbol", "timeframe", "timezone"):
        value = cal[name]
        if not isinstance(value, str) or not 0 < len(value) <= 128 or value != value.strip():
            raise ValueError("Invalid calibration identity")
    for name in ("data_sha256", "configuration_sha256"):
        if not sha256_string(cal[name]):
            raise ValueError("Capture receipt has an invalid configuration or data fingerprint")
    if cal["theme"] not in ("light", "dark"):
        raise ValueError("Capture theme must be light or dark")
    if cal["price_scale"] not in ("linear", "logarithmic"):
        raise ValueError("Unsupported price scale")
    low, high = cal["price_min"], cal["price_max"]
    if not (bounded_number(low) and bounded_number(high) and low < high):
        raise ValueError("Invalid calibrated price limits")
    if cal["price_scale"] == "logarithmic" and low <= 0:
        raise ValueError("Logarithmic price scales require positive limits")
    if not (bounded_number(cal["device_pixel_ratio"]) and 0 < cal["device_pixel_ratio"] <= 8):
        raise ValueError("Invalid capture device pixel ratio")
    w, h = cal["pane_width"], cal["pane_height"]
    if type(w) is not int or type(h) is not int or w < 1 or h < 1 or w * h > MAX_PIXELS:
        raise ValueError("Invalid calibrated pane size")
    if utc_instant(cal["start_utc"]) >= utc_instant(cal["end_utc"]):
        raise ValueError("Capture time range is reversed or empty")


def compare_geometry(one, two, *, width, height, max_error=None):
    baseline, candidate = one.get("anchors"), two.get("anchors")
    if baseline is None and candidate is None:
        if max_error is not None:
            raise ValueError("A geometry gate requires both explicit anchor sets")
        return None
    if not isinstance(baseline, dict) or not isinstance(candidate, dict):
        raise ValueError("Both descriptors must provide comparable geometry anchors")
    if not baseline or len(baseline) > 2048 or set(baseline) != set(candidate):
        raise ValueError("Geometry entries are empty, unbounded, missing or extra")
    measured = []
    for key in sorted(baseline):
        record_a, record_b = baseline[key], candidate[key]
        if not isinstance(key, str) or not 0 < len(key) <= 128:
            raise ValueError("Invalid anchor identity")
        for record in (record_a, record_b):
            if (not isinstance(record, dict) or set(record) != {"kind", "x", "y"}
                    or not isinstance(record["kind"], str) or not record["kind"]
                    or not bounded_number(record["x"]) or not bounded_number(record["y"])
                    or not 0 <= record["x"] < width or not 0 <= record["y"] < height):
                raise ValueError("Anchors must be finite, typed and inside the exact crop")
        if record_a["kind"] != record_b["kind"]:
            raise ValueError("Geometry anchor kinds differ")
        dx = record_b["x"] - record_a["x"]
        dy = record_b["y"] - record_a["y"]
        measured.append({"id": key, "kind": record_a["kind"], "delta_x": dx, "delta_y": dy,
                         "distance_pixels": math.hypot(dx, dy)})
    return {"max_distance_pixels": max(item["distance_pixels"] for item in measured),
            "anchors": measured, "comparison_limit_pixels": max_error}


def read_image(descriptor, manifest_dir):
    path = (manifest_dir / descriptor["file"]).resolve(strict=True)
    with path.open("rb") as handle:
        digest = hashlib.file_digest(handle, "sha256").hexdigest()
        if not sha256_string(descriptor["sha256"]) or digest != descriptor["sha256"]:
            raise ValueError("PNG fingerprint differs from the capture receipt")
        handle.seek(0)
        with Image.open(handle, formats=("PNG",)) as image:
            if image.width * image.height > MAX_PIXELS:
                raise ValueError("Image exceeds pixel evidence limit")
            icc = image.info.get("icc_profile")
            color_metadata = (sha(icc) if icc is not None else None,
                              image.info.get("srgb"), image.info.get("gamma"),
                              image.info.get("chromaticity"))
            if getattr(image, "n_frames", 1) != 1 or image.mode not in ("RGB", "RGBA"):
                raise ValueError("Expected single-frame RGB(A) PNG")
            crop = descriptor["crop"]
            if (not isinstance(crop, list) or len(crop) != 4
                    or any(type(v) is not int for v in crop)):
                raise ValueError("Explicit integer pixel crop required")
            x0, y0, x1, y1 = crop
            if not (0 <= x0 < x1 <= image.width and 0 <= y0 < y1 <= image.height):
                raise ValueError("Crop is outside the captured screenshot")
            return image.crop(crop).convert("RGBA"), digest, color_metadata


def compare(manifest_path, *, channel_tolerance, geometry_tolerance=None):
    manifest_path = Path(manifest_path)
    spec = json.loads(manifest_path.read_text(encoding="utf-8"), object_pairs_hook=strict_object)
    if not isinstance(spec, dict) or set(spec) != {"reference", "candidate"}:
        raise ValueError("Expected one reference and candidate receipt")
    one, two = (spec[k] for k in ("reference", "candidate"))
    if not isinstance(one, dict) or not isinstance(two, dict):
        raise ValueError("Capture receipt must be an object")
    for descriptor in (one, two):
        required = {"origin", "file", "sha256", "crop", "calibration"}
        if not required <= descriptor.keys() or not isinstance(descriptor["file"], str):
            raise ValueError("Incomplete capture receipt")
        checked_calibration(descriptor["calibration"])
    cal = one["calibration"]
    if json.dumps(cal, sort_keys=True) != json.dumps(two["calibration"], sort_keys=True):
        raise ValueError("Capture receipts must declare identical calibrations")
    if one["origin"] not in ("TradeLab", "TradingView") or two["origin"] != "TradeLab":
        raise ValueError("Capture origin must distinguish native reference from local regression")
    a, ah, a_colors = read_image(one, manifest_path.parent)
    b, bh, b_colors = read_image(two, manifest_path.parent)
    if a_colors != b_colors:
        raise ValueError("Capture PNG color metadata differ; conversion is forbidden")
    declared = (cal["pane_width"], cal["pane_height"])
    if a.size != b.size or a.size != declared:
        raise ValueError("Calibrated pane sizes differ; resampling is forbidden")
    if geometry_tolerance is not None and not (
        bounded_number(geometry_tolerance) and geometry_tolerance >= 0
    ):
        raise ValueError("Geometry tolerance must be finite and nonnegative")
    geometry = compare_geometry(one, two, width=a.width, height=a.height,
                                max_error=geometry_tolerance)
    if type(channel_tolerance) is not int or not 0 <= channel_tolerance <= 255:
        raise ValueError("Expected tolerance in RGBA channel units")
    sum_absolute, total, unequal, outside, max_delta = 0, a.width * a.height, 0, 0, 0
    bounds = [a.width, a.height, -1, -1]
    alpha = bytearray()
    for i, (p, q) in enumerate(zip(pixels(a), pixels(b), strict=True)):
        channel = tuple(abs(x - y) for x, y in zip(p, q, strict=True))
        delta = max(channel)
        sum_absolute += sum(channel)
        unequal += int(delta != 0)
        max_delta = max(max_delta, delta)
        if delta > channel_tolerance:
            outside += 1
            x, y = i % a.width, i // a.width
            bounds = [min(bounds[0], x), min(bounds[1], y),
                      max(bounds[2], x + 1), max(bounds[3], y + 1)]
        alpha.append(255 if delta > channel_tolerance else 0)
    mask = Image.frombytes("L", a.size, bytes(alpha))
    return {
        "method": "exact integer crops, no resampling/alignment",
        "scope": "local_regression" if one["origin"] == "TradeLab" else "declared_native_capture",
        "parity_certified": False,
        "reference_sha256": ah, "candidate_sha256": bh,
        "reference_crop": one["crop"], "candidate_crop": two["crop"],
        "calibration": cal, "total_pixels": total, "changed_pixels": unequal,
        "changed_pixels_outside_tolerance": outside, "channel_tolerance": channel_tolerance,
        "max_rgba_channel_delta": max_delta, "mae_per_rgba_channel": sum_absolute / (total * 4),
        "difference_bounds": bounds if outside else None,
        "geometry": geometry,
        "diff_mask_pixels_sha256": sha(bytes(alpha)),
    }, mask


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("capture_manifest", type=Path)
    parser.add_argument("--channel-tolerance", type=int, default=0)
    parser.add_argument("--mask", type=Path)
    parser.add_argument("--max-changed", type=int)
    parser.add_argument("--max-geometry-error", type=float)
    args = parser.parse_args()
    if args.max_changed is not None and args.max_changed < 0:
        raise SystemExit("--max-changed must not be negative")
    result, mask = compare(args.capture_manifest, channel_tolerance=args.channel_tolerance,
                           geometry_tolerance=args.max_geometry_error)
    if args.mask:
        with args.mask.open("xb") as handle:
            mask.save(handle, format="PNG")
    print(json.dumps(result, indent=2, ensure_ascii=False, sort_keys=True))
    return int((args.max_changed is not None
                and result["changed_pixels_outside_tolerance"] > args.max_changed)
               or (args.max_geometry_error is not None
                   and result["geometry"]["max_distance_pixels"] > args.max_geometry_error))


if __name__ == "__main__":
    raise SystemExit(main())
