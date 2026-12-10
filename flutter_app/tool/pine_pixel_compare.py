"""Compare existing calibrated screenshots, never resize or auto-align them.

Run with Pillow in an isolated QA environment, not as an app dependency.
This compares pixels in the declared crops. It does not certify UI parity.
"""
from argparse import ArgumentParser
import hashlib
import json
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


def read_image(descriptor, manifest_dir):
    path = (manifest_dir / descriptor["file"]).resolve(strict=True)
    with path.open("rb") as handle:
        digest = hashlib.file_digest(handle, "sha256").hexdigest()
        if digest != descriptor["sha256"]:
            raise ValueError("PNG fingerprint differs from the capture receipt")
        handle.seek(0)
        with Image.open(handle, formats=("PNG",)) as image:
            if image.width * image.height > MAX_PIXELS:
                raise ValueError("Image exceeds pixel evidence limit")
            if getattr(image, "n_frames", 1) != 1 or image.mode not in ("RGB", "RGBA"):
                raise ValueError("Expected single-frame RGB(A) PNG")
            crop = descriptor["crop"]
            if (not isinstance(crop, list) or len(crop) != 4
                    or any(type(v) is not int for v in crop)):
                raise ValueError("Explicit integer pixel crop required")
            x0, y0, x1, y1 = crop
            if not (0 <= x0 < x1 <= image.width and 0 <= y0 < y1 <= image.height):
                raise ValueError("Crop is outside the captured screenshot")
            return image.crop(crop).convert("RGBA"), digest


def compare(manifest_path, *, channel_tolerance):
    manifest_path = Path(manifest_path)
    spec = json.loads(manifest_path.read_text(encoding="utf-8"))
    one, two = (spec[k] for k in ("reference", "candidate"))
    if set(one["calibration"]) != CALIBRATION_KEYS or one["calibration"] != two["calibration"]:
        raise ValueError("Capture receipts must declare identical calibrations")
    cal = one["calibration"]
    for digest_field in ("data_sha256", "configuration_sha256"):
        digest = cal[digest_field]
        if (not isinstance(digest, str) or len(digest) != 64
                or any(d not in "0123456789abcdef" for d in digest)):
            raise ValueError("Capture receipt has an invalid configuration or data fingerprint")
    if one["origin"] not in ("TradeLab", "TradingView") or two["origin"] != "TradeLab":
        raise ValueError("Capture origin must distinguish native reference from local regression")
    a, ah = read_image(one, manifest_path.parent)
    b, bh = read_image(two, manifest_path.parent)
    declared = (cal["pane_width"], cal["pane_height"])
    if a.size != b.size or a.size != declared:
        raise ValueError("Calibrated pane sizes differ; resampling is forbidden")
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
        "diff_mask_pixels_sha256": sha(bytes(alpha)),
    }, mask


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("capture_manifest", type=Path)
    parser.add_argument("--channel-tolerance", type=int, default=0)
    parser.add_argument("--mask", type=Path)
    parser.add_argument("--max-changed", type=int)
    args = parser.parse_args()
    if args.max_changed is not None and args.max_changed < 0:
        raise SystemExit("--max-changed must not be negative")
    result, mask = compare(args.capture_manifest, channel_tolerance=args.channel_tolerance)
    if args.mask:
        with args.mask.open("xb") as handle:
            mask.save(handle, format="PNG")
    print(json.dumps(result, indent=2, ensure_ascii=False, sort_keys=True))
    return int(args.max_changed is not None
               and result["changed_pixels_outside_tolerance"] > args.max_changed)


if __name__ == "__main__":
    raise SystemExit(main())
