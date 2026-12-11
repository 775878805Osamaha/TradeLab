"""Diagnostic full-view/region deltas on fixed native and host Flutter PNGs."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
from statistics import median

from PIL import Image, ImageChops

VIEW = (977, 942)
ZONES = {
    "full_png": (0, 0, *VIEW),
    "plot_with_native_volume_and_latest_legend": (10, 28, 897, 854),
    "central_plot_excluding_volume_and_latest_legend": (11, 107, 893, 617),
    "price_ruler_excluding_comments": (897, 28, 966, 854),
    "time_ruler": (11, 855, 897, 881),
}


def load(path):
    with Image.open(path, formats=("PNG",)) as source:
        if source.size != VIEW or source.mode not in ("RGB", "RGBA"):
            raise ValueError(f"Native/host capture lacks the exact registered dimensions: {path.name}")
        return source.convert("RGB")


def delta(a, b, rect):
    raw = ImageChops.difference(a.crop(rect), b.crop(rect)).tobytes()
    n = len(raw) // 3
    return {"pixels": n, "exact_rgb_matches": sum(
        raw[i] == raw[i+1] == raw[i+2] == 0 for i in range(0, len(raw), 3)),
        "mean_absolute_channel_delta": sum(raw)/(3*n)}


def ruler_grid(im, tone):
    # The native dotted neutral palette has isolated nearby occlusions if
    # crossed by a body. Detect a sufficiently extended line independently.
    p = im.load()
    neutral = (tone, tone, tone)
    horizontal = [y for y in range(75, 618)
                  if sum(p[x, y] == neutral for x in range(20, 871)) >= 120]
    vertical = [x for x in range(33, 871)
                if sum(p[x, y] == neutral for y in range(115, 620)) >= 75]
    return horizontal, vertical


def axis_match(native, local):
    if not native:
        raise ValueError("Missing observed native reference grid")
    offsets = [min(abs(n-x) for x in local) for n in native] if local else []
    return {"native_grid_positions": native, "candidate_grid_positions": local,
            "native_with_candidate_within_1px": sum(n <= 1 for n in offsets),
            "median_nearest_px": median(offsets) if offsets else None,
            "max_nearest_px": max(offsets) if offsets else None}


def main(folder):
    report = {"scope": "actual native PNG versus isolated Linux Flutter pane; not pixel parity",
              "captures": {}}
    for name in ("A-dark", "A-light", "B-dark", "B-light"):
        path = folder / f"TradingView-zoom{name}.png"
        source_sha = sha256(path.read_bytes()).hexdigest()
        calibration = json.loads((folder / f"{name}-calibration.json").read_bytes())
        if source_sha != calibration["reference_sha256"]:
            raise ValueError(f"Native fingerprint mismatch: {name}")
        source = load(path)
        tone = 48 if name.endswith("dark") else 211
        target_rows, target_cols = ruler_grid(source, tone)
        case = {}
        for label in ("baseline", "calendar"):
            path = folder / f"TradeLab-{name}-{label}.png"
            local = load(path)
            rows, cols = ruler_grid(local, tone)
            case[label] = {"sha256": sha256(path.read_bytes()).hexdigest(),
                           "regions": {k: delta(source, local, b) for k, b in ZONES.items()},
                           "ruler_grid_y": axis_match(target_rows, rows),
                           "ruler_grid_x": axis_match(target_cols, cols)}
            # Magenta scales exact maximum RGB deviation per pixel. This
            # deliberately preserves unmatched header/volume/label regions.
            d = ImageChops.difference(source, local)
            gray = ImageChops.lighter(ImageChops.lighter(*d.split()[:2]), d.split()[2])
            tint = Image.merge("RGB", (gray, Image.new("L", VIEW), gray))
            with (folder / f"diff-{name}-{label}.png").open("xb") as output:
                tint.save(output, format="PNG")
        report["captures"][name] = case
    before = load(folder / "TradeLab-gesture-before-inspection.png")
    after = load(folder / "TradeLab-gesture-inspected.png")
    bounds = ImageChops.difference(before, after).getbbox()
    if bounds is None or not (10 <= bounds[0] < bounds[2] <= 897 and 28 <= bounds[1] < bounds[3] <= 854):
        raise ValueError("The inspected image did not confine its changes to the actual plot")
    report["controlled_crosshair"] = {"changed_bounds": bounds,
        **delta(before, after, ZONES["plot_with_native_volume_and_latest_legend"]),
        "ruler_pixels_unchanged": (delta(before, after, ZONES["price_ruler_excluding_comments"])["mean_absolute_channel_delta"] == 0 and
                                   delta(before, after, ZONES["time_ruler"])["mean_absolute_channel_delta"] == 0)}
    return report


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder", type=Path)
    print(json.dumps(main(p.parse_args().folder), sort_keys=True, indent=2))
