#!/usr/bin/env python3
"""Review matched lossless Android references or same-host Flutter regression captures."""
from __future__ import annotations

import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re

from PIL import Image, ImageChops

SETTINGS = ("viewport_px", "density_milli", "font_scale_milli", "locale", "theme",
            "phone_class", "screen", "state", "symbol", "interval", "timezone",
            "first_open_utc_ms", "last_open_utc_ms", "ohlcv_sha256")
REGION = re.compile(r"^[a-z][a-z0-9_-]{0,39}$")
DIGEST = re.compile(r"^[a-f0-9]{64}$")
TEXT = re.compile(r"^[a-zA-Z0-9_:. /+-]{1,96}$")
MAX_IMAGE_BYTES = 16 * 1024 * 1024


def _metadata(value):
    if not isinstance(value, dict) or set(value) != {"client", "settings", "capture_sha256"}:
        raise ValueError("explicit capture metadata required")
    s = value["settings"]
    if not isinstance(s, dict) or set(s) != set(SETTINGS):
        raise ValueError("match all required capture settings")
    for key in ("density_milli", "font_scale_milli"):
        if type(s[key]) is not int or not 250 <= s[key] <= 10000:
            raise ValueError("invalid capture scale")
    extent = s["viewport_px"]
    if (not isinstance(extent, list) or len(extent) != 2
            or any(type(x) is not int or not 64 <= x <= 6000 for x in extent)
            or extent[0] * extent[1] > 12_000_000):
        raise ValueError("invalid capture viewport")
    if s["theme"] not in ("light", "dark"):
        raise ValueError("invalid theme")
    for field in ("locale", "phone_class", "screen", "state"):
        if type(s[field]) is not str or not TEXT.fullmatch(s[field]):
            raise ValueError("invalid capture label")
    data_keys = ("symbol", "interval", "timezone", "first_open_utc_ms", "last_open_utc_ms",
                 "ohlcv_sha256")
    if any(s[k] is not None for k in data_keys) or s["screen"] == "chart":
        for key in ("symbol", "interval", "timezone"):
            if type(s[key]) is not str or not TEXT.fullmatch(s[key]):
                raise ValueError("matched market context is mandatory")
        first, last = s["first_open_utc_ms"], s["last_open_utc_ms"]
        if type(first) is not int or type(last) is not int or not 0 <= first <= last < 2**53:
            raise ValueError("matched visible range is mandatory")
        if type(s["ohlcv_sha256"]) is not str or not DIGEST.fullmatch(s["ohlcv_sha256"]):
            raise ValueError("matched market input fingerprint is mandatory")
    if type(value["capture_sha256"]) is not str or not DIGEST.fullmatch(value["capture_sha256"]):
        raise ValueError("capture SHA-256 is mandatory")
    return s


def _image(path, expected, size, *, allow_host_alpha=False):
    with Path(path).open("rb") as stream:
        data = stream.read(MAX_IMAGE_BYTES + 1)
    if len(data) > MAX_IMAGE_BYTES or sha256(data).hexdigest() != expected:
        raise ValueError("capture file does not match its fingerprint or size bound")
    with Image.open(BytesIO(data)) as source:
        if source.format != "PNG" or source.size != size or getattr(source, "n_frames", 1) != 1:
            raise ValueError("exact single-frame PNG viewport required; never resize")
        if source.mode not in {"RGB", "RGBA"}:
            raise ValueError("capture must be RGB or opaque RGBA")
        # The diff compares raw channel samples, not color-managed display
        # output. Do not compare across incompatible PNG-declared encodings.
        profile = source.info.get("icc_profile")
        encoding = {
            "icc_sha256": sha256(profile).hexdigest() if profile is not None else None,
            "srgb": source.info.get("srgb"),
            "gamma": source.info.get("gamma"),
            "chromaticity": source.info.get("chromaticity"),
        }
        if source.mode == "RGBA" and source.getchannel("A").getextrema() != (255, 255):
            if not allow_host_alpha:
                raise ValueError("transparent capture is not a raw display image")
            backdrop = Image.new("RGBA", size, (24, 28, 36, 255))
            return Image.alpha_composite(backdrop, source).convert("RGB"), encoding
        return source.convert("RGB"), encoding


def compare(reference_path, candidate_path, manifest, output):
    if not isinstance(manifest, dict) or set(manifest) != {"scope", "reference", "candidate", "regions"}:
        raise ValueError("invalid pair manifest")
    scope = manifest["scope"]
    pairs = {"android_reference_review": ("tradingview-android", "tradelab-android"),
             "host_regression": ("tradelab-linux", "tradelab-linux")}
    if type(scope) is not str or scope not in pairs:
        raise ValueError("unknown pair scope")
    ref, candidate = manifest["reference"], manifest["candidate"]
    common = _metadata(ref)
    target = _metadata(candidate)
    if (ref["client"], candidate["client"]) != pairs[scope]:
        raise ValueError("a Linux capture cannot substitute for an Android reference")
    different = [key for key in SETTINGS if common[key] != target[key]]
    if different:
        raise ValueError("capture settings disagree: " + ", ".join(different))
    size = tuple(common["viewport_px"])
    host = scope == "host_regression"
    if not host and ref["capture_sha256"] == candidate["capture_sha256"]:
        raise ValueError("identical capture file cannot establish independent Android observations")
    a, source_encoding = _image(reference_path, ref["capture_sha256"], size,
                                allow_host_alpha=host)
    b, target_encoding = _image(candidate_path, candidate["capture_sha256"], size,
                                allow_host_alpha=host)
    if not host and source_encoding != target_encoding:
        raise ValueError("incompatible PNG color encoding; raw Android pixel comparison unavailable")
    raw = ImageChops.difference(a, b)
    r, g, blue = raw.split()
    maximum = ImageChops.lighter(ImageChops.lighter(r, g), blue)
    bounds = manifest["regions"]
    if not isinstance(bounds, dict) or not 1 <= len(bounds) <= 20 or "full" in bounds:
        raise ValueError("include named rectangles for visible components only")
    results = {}
    for name, box in {**bounds, "full": [0, 0, *size]}.items():
        if (type(name) is not str or not REGION.fullmatch(name) or not isinstance(box, list)
                or len(box) != 4 or any(type(x) is not int for x in box)):
            raise ValueError("invalid component rectangle")
        left, top, right, bottom = box
        if not (0 <= left < right <= size[0] and 0 <= top < bottom <= size[1]):
            raise ValueError("component rectangle outside the viewport")
        hist = maximum.crop(box).histogram()
        n = (right - left) * (bottom - top)
        results[name] = {"bounds_px": box, "pixels": n, "different_pixels": n - hist[0],
                         "pixels_exceeding_8_rgb_levels": sum(hist[9:]),
                         "max_channel_delta_mean": round(sum(i * h for i, h in enumerate(hist)) / n, 6)}
    out = Path(output)
    out.mkdir(parents=True, exist_ok=False)
    heatmap = Image.merge("RGB", (maximum, maximum.point(lambda x: x // 4), Image.new("L", size)))
    raw.save(out / "difference-raw.png")
    heatmap.save(out / "difference-heat.png")
    Image.blend(a, b, .5).save(out / "overlay.png")
    report = {
        "schema": "tradelab.preview.visual-pair.v1", "scope": scope,
        "settings_logically_match": True, "capture_provenance_manually_reviewed": False,
        "reported_png_color_encoding_matches": source_encoding == target_encoding,
        "reported_png_color_encoding": {"reference": source_encoding, "candidate": target_encoding},
        "transparent_host_pixel_background_rgb": [24, 28, 36] if host else None,
        "tradingview_parity_verified": False, "display_timing_verified": False,
        "reference_sha256": ref["capture_sha256"], "candidate_sha256": candidate["capture_sha256"],
        "regions": results,
    }
    (out / "receipt.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("manifest", type=Path)
    cli.add_argument("reference", type=Path)
    cli.add_argument("candidate", type=Path)
    cli.add_argument("new_output_dir", type=Path)
    args = cli.parse_args()
    with args.manifest.open("rb") as stream:
        data = stream.read(32_769)
    if len(data) > 32_768:
        cli.exit(2, "capture metadata exceeds size bound\n")
    return compare(args.reference, args.candidate, json.loads(data), args.new_output_dir)


if __name__ == "__main__":
    main()
