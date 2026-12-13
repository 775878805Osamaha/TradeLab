"""Compare candidate vs. baseline renders of a fixed synthetic chart."""
from pathlib import Path
from PIL import Image, ImageChops
import json
import sys

d = Path(sys.argv[1])
results = {}
for name in ("interval-ar.png", "interval-en.png", "price-display-ar.png", "price-display-en.png"):
    before = d / "before" / name
    after = d / "after" / before.name
    with Image.open(before) as a, Image.open(after) as b:
        a, b = a.convert("RGB"), b.convert("RGB")
        assert a.size == b.size
        dif = ImageChops.difference(a, b)
        red, green, blue = dif.split()
        mask = ImageChops.lighter(ImageChops.lighter(red, green), blue)
        changed = a.width * a.height - mask.histogram()[0]
        bounds = mask.getbbox()
        mask.point(lambda x: 255 if x else 0).save(d / f"diff-{before.name}")
        stack = Image.new("RGB", (a.width * 2, a.height))
        stack.paste(a, (0, 0))
        stack.paste(b, (a.width, 0))
        stack.save(d / f"before-after-{before.name}")
        results[before.name] = {"width": a.width, "height": a.height,
                                "changed_pixels": changed, "bounds": bounds}
assert len(results) == 4, results
(d / "pixel-diff.json").write_text(json.dumps(results, indent=2) + "\n")
