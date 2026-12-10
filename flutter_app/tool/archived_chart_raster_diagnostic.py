"""Difference evidence for one same-OHLCV *approximate* archived viewport.

Requires independent Flutter captures, one fitted and one unfitted; no scaling,
synthetic reference or automatic image alignment. A retained JPEG reference
can never use this tool as a cross-renderer parity gate.
"""
import argparse
from dataclasses import dataclass
from io import BytesIO
import json
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageStat

from native_chart_viewport import checked_file, hash_bytes

SHA_KEY = "output_sha256"


@dataclass(frozen=True)
class Candidate:
    image: Image.Image
    receipt: dict


def read_png(data):
    with Image.open(BytesIO(data), formats=("PNG",)) as image:
        if image.width < 1 or image.height < 1 or image.width * image.height > 4_000_000:
            raise ValueError("Oversized viewport PNG")
        image.load()
        rgba = image.convert("RGBA")
        if rgba.getchannel("A").getextrema() != (255, 255):
            raise ValueError("Expected fully composited chart pixels")
        return image.convert("RGB")


def read_candidate(path, native, size, fitted):
    raw = checked_file(path)
    receipt = json.loads(checked_file(path.with_name(path.name + ".json")))
    if (
        receipt.get("private_market_data") is not True
        or receipt.get("native_viewport_matched") is not False
        or receipt.get("approximate_ruler_fit") is not fitted
        or receipt.get("source_sha256") != native["normalized_ohlcv_sha256"]
        or receipt.get("candles") != native["row_count"]
        or receipt.get("chart_kind") != "filledCandles"
        or receipt.get("theme") != "light"
        or receipt.get(SHA_KEY) != hash_bytes(raw)
    ):
        raise ValueError("Flutter evidence does not attest the same archived light candlestick fixture")
    picture = read_png(raw)
    if picture.size != size or tuple(receipt.get(key) for key in ("width", "height")) != size:
        raise ValueError("Native and Flutter viewport sizes differ")
    return Candidate(picture, receipt)


def raster_metrics(reference, candidate, box):
    ref, local = reference.crop(box), candidate.crop(box)
    difference = ImageChops.difference(ref, local)
    profiles = difference.histogram()
    samples = ref.width * ref.height
    data = memoryview(difference.tobytes())
    count = sum(bool(data[i] or data[i + 1] or data[i + 2])
                for i in range(0, len(data), 3))
    maximum = [max(i for i in range(256) if profiles[c * 256 + i]) for c in range(3)]
    mean = list(ImageStat.Stat(difference).mean)
    return {
        "pixels": samples,
        "nonzero_rgb_delta_pixels": count,
        "channel_max_absolute_rgb": maximum,
        "channel_mean_absolute_rgb": mean,
        "sample_box": box,
    }, difference


def geometry_overlay(raw, box, ruler):
    image = raw.copy()
    draw = ImageDraw.Draw(image)
    for entry in ruler["candles"]:
        if not entry["inside"]:
            continue
        x, high, low = (round(entry[name]) for name in ("center_x", "high_y", "low_y"))
        if not (box[0] <= x < box[2] and box[1] <= high <= low < box[3]):
            continue
        draw.point((x, high), fill="#2a56ff")
        draw.point((x, low), fill="#ea39b4")
    return image


def compare(validated, fitting, before_path, after_path, output):
    native = json.loads(checked_file(validated / "native-viewport-receipt.json"))
    ruler = json.loads(checked_file(fitting))
    ref = checked_file(validated / "native-viewport-crop.from-jpeg.png")
    if (
        native["market_data_private"] is not True
        or native["exact_pixel_parity_eligible"] is not False
        or native["verified_lossless_native_pixels"] is not False
        or native["derived_png_sha256"] != hash_bytes(ref)
        or ruler["data_sha256"] != native["normalized_ohlcv_sha256"]
        or ruler["pixel_parity_eligible"] is not False
        or ruler["original_photo_sha256"] != native["original_full_jpeg_sha256"]
        or ruler["bars"] != native["row_count"]
    ):
        raise ValueError("Wrong reference lineage")
    image = read_png(ref)
    baseline = read_candidate(before_path, native, image.size, False)
    adjusted = read_candidate(after_path, native, image.size, True)
    box = ruler["plot_box"]
    if (len(box) != 4 or any(type(v) is not int for v in box)
            or not (0 <= box[0] < box[2] <= image.width and 0 <= box[1] < box[3] <= image.height)
            or any(not math.isclose(adjusted.receipt[key], target, abs_tol=1e-7)
                   for key, target in (("plot_width", box[2]), ("plot_height", box[3]), ("bar_spacing", ruler["time_fit"]["slope"])))):
        raise ValueError("Candidate does not implement the declared plot calibration")
    before, _ = raster_metrics(image, baseline.image, box)
    after, heatmap = raster_metrics(image, adjusted.image, box)
    # RGB differences are not summed into a percentage. Separate projected
    # geometry from the visually comparable but ineligible JPEG raster.
    draw = ImageDraw.Draw(heatmap)
    draw.rectangle((0, 0, heatmap.width - 1, heatmap.height - 1), outline="#f2cb67")
    output.mkdir(mode=0o700, exist_ok=False)
    with (output / "archived-after-rgb-heatmap.diagnostic.png").open("xb") as handle:
        heatmap.save(handle, format="PNG")
    with (output / "tradelab-after-ruler-spots.png").open("xb") as handle:
        geometry_overlay(adjusted.image, box, ruler).save(handle, format="PNG")
    result = {
        "gate": "blocked_exact_parity",
        "same_sealed_ohlcv": True,
        "original_native_encoding": "JPEG",
        "native_viewport_matched": False,
        "do_not_claim_pixel_parity": True,
        "scope": "Unregistered same-image-space RGB differences for diagnosis; native overlays and compression are included",
        "reference_hash": hash_bytes(ref),
        "before_hash": baseline.receipt[SHA_KEY],
        "after_hash": adjusted.receipt[SHA_KEY],
        "data_hash": native["normalized_ohlcv_sha256"],
        "before": before,
        "after": after,
    }
    with (output / "raster-diagnostic.json").open("x", encoding="UTF-8") as handle:
        json.dump(result, handle, sort_keys=True, indent=2, allow_nan=False)
        handle.write("\n")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("validated", "fitting", "before", "after", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    print(json.dumps(compare(args.validated, args.fitting, args.before, args.after, args.output), indent=2))


if __name__ == "__main__":
    main()
