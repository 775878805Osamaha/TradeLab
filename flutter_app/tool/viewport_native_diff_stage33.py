"""Full native PNG vs actual isolated host chart; no rescaling or exclusions."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
from statistics import median

from PIL import Image, ImageChops

from viewport_native_diff_stage32 import VIEW, axis_match, delta, load, ruler_grid

REGIONS = {
    "all": (0, 0, *VIEW),
    "frame_and_attribution_top": (0, 0, 977, 27),
    "legend": (11, 31, 894, 65),
    "plot_and_volume": (11, 28, 894, 854),
    "central_candle_grid": (11, 107, 893, 617),
    "lower_plot_volume_and_lows": (11, 640, 894, 854),
    "price_labels_and_chips": (896, 28, 966, 854),
    "time_labels": (11, 855, 895, 881),
    "attribution_footer": (0, 883, 977, 942),
}

def metrics(native, local):
    return {k: delta(native, local, b) for k, b in REGIONS.items()}

def native_slots(im, cal):
    # Sample three interior x-columns to resist an occluding wick or grid dot.
    # Only chromatic low-saturation volume fills are accepted; candle bodies,
    # neutral grid and background cannot supply a volume bar.
    dark = cal["theme"] == "dark"
    palettes = ((19, 83, 77), (120, 42, 40)) if dark else (
        (146, 210, 204), (247, 169, 167),
    )
    def matches(c):
        return any(max(abs(a - b) for a, b in zip(c, tone)) <= 3 for tone in palettes)
    fits = []
    for i in range(cal["candles_across_plot"]):
        center = cal["first_center_x"] + i * cal["bar_spacing_px"]
        cols = [x for x in range(round(center) - 4, round(center) + 5, 2)
                if 11 <= x < 894]
        top_votes = [y for y in range(640, 854)
                     if sum(matches(im.getpixel((x, y))) for x in cols) >= 3]
        fits.append(min(top_votes) if top_votes else None)
    return fits

def heatmap(a, b, path):
    channels = ImageChops.difference(a, b).split()
    gray = ImageChops.lighter(ImageChops.lighter(*channels[:2]), channels[2])
    with path.open("xb") as f:
        Image.merge("RGB", (gray, Image.new("L", VIEW), gray)).save(f, format="PNG")

def main(folder, hi_dpr, compact=None):
    report = {"scope": "original PNGs versus fully rendered isolated Linux Flutter; no device timing",
              "dpr1_shape": VIEW, "reference_dpr2_available": False, "cases": {}}
    for name in ("A-dark", "A-light", "B-dark", "B-light"):
        path = folder / f"TradingView-zoom{name}.png"
        original = load(path)
        provenance = json.loads((folder / f"{name}-calibration.json").read_bytes())
        if sha256(path.read_bytes()).hexdigest() != provenance["reference_sha256"]:
            raise ValueError(f"Wrong original PNG: {name}")
        cal = provenance["viewport"]
        old = load(folder / f"TradeLab-{name}-calendar.png")
        new = load(folder / f"TradeLab-{name}-chrome.png")
        if ImageChops.difference(old.crop(REGIONS["central_candle_grid"]),
                                 new.crop(REGIONS["central_candle_grid"])).getbbox() is not None:
            raise ValueError(f"Changed calibrated central candle/grid pixels: {name}")
        palette = 48 if cal["theme"] == "dark" else 211
        y_native, x_native = ruler_grid(original, palette)
        y_new, x_new = ruler_grid(new, palette)
        expected, actual = native_slots(original, cal), native_slots(new, cal)
        errors = [abs(x-y) for x, y in zip(expected, actual)
                  if x is not None and y is not None]
        for kind, candidate in (("before", old), ("after", new)):
            heatmap(original, candidate, folder / f"diff-{name}-{kind}.png")
        dpr2 = hi_dpr / f"TradeLab-{name}-chrome.png"
        with Image.open(dpr2, formats=("PNG",)) as taller:
            if taller.size != tuple(v * 2 for v in VIEW):
                raise ValueError(f"Wrong 2x output: {dpr2.name}")
        report["cases"][name] = {
            "before": metrics(original, old), "after": metrics(original, new),
            "central_candle_grid_change": False,
            "price_grid": axis_match(y_native, y_new), "time_grid": axis_match(x_native, x_new),
            "volume_top": {"expected_bars": len(expected), "measured": len(errors),
                           "missing": [i for i, (x, y) in enumerate(zip(expected, actual))
                                       if x is None or y is None],
                           "median_abs_px": median(errors) if errors else None,
                           "max_abs_px": max(errors) if errors else None,
                           "within_one_px": sum(e <= 1 for e in errors)},
            "dpr2_local_only_sha256": sha256(dpr2.read_bytes()).hexdigest()}
    if compact is not None:
        report["compact_2x_local_only"] = {}
        for name in report["cases"]:
            path = compact / f"TradeLab-{name}-chrome.png"
            with Image.open(path, formats=("PNG",)) as image:
                if image.size != (786, 1520):
                    raise ValueError(f"Wrong compact 2× output: {path.name}")
            report["compact_2x_local_only"][name] = sha256(path.read_bytes()).hexdigest()
    before = load(folder / "TradeLab-gesture-before-inspection.png")
    after = load(folder / "TradeLab-gesture-inspected.png")
    report["crosshair_same_transform"] = {
        region: delta(before, after, REGIONS[region])
        for region in ("central_candle_grid", "price_labels_and_chips", "time_labels",
                       "attribution_footer")}
    drawing_plot = (10, 72, 897, 897)
    report["drawing_raster_changes"] = {}
    for a, b in (("empty", "created"), ("created", "selected"),
                 ("selected", "edited"), ("empty", "deleted")):
        r = delta(load(folder / f"TradeLab-drawing-{a}.png"),
                  load(folder / f"TradeLab-drawing-{b}.png"), drawing_plot)
        changed = r["pixels"] - r["exact_rgb_matches"]
        if (changed == 0) != (b == "deleted"):
            raise ValueError(f"Unexpected drawing raster at {a}->{b}: {changed}")
        report["drawing_raster_changes"][f"{a}_to_{b}"] = changed
    return report

if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder", type=Path)
    p.add_argument("hi_dpr", type=Path)
    p.add_argument("--compact", type=Path)
    args = p.parse_args()
    print(json.dumps(main(args.folder, args.hi_dpr, args.compact), sort_keys=True, indent=2))
