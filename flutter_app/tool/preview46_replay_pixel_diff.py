"""Before/after pixels for identical synthetic Replay at cursor 129, not TV."""
import json
from pathlib import Path
import sys

from PIL import Image, ImageChops

def main():
    root = Path(sys.argv[1])
    with Image.open(root / 'replay-before.png') as a, Image.open(root / 'replay-after.png') as b:
        if a.size != (360, 720) or b.size != a.size:
            raise ValueError("Both captures must be from the configured 360×720 preview")
        a, b = a.convert('RGB'), b.convert('RGB')
        diff = ImageChops.difference(a, b)
        bounds = diff.getbbox()
        if bounds is None:
            raise ValueError("Expected different Replay chrome")
        diff.point(lambda channel: 255 if channel else 0).save(root / 'replay-diff.png')
        stacked = Image.new('RGB', (720, 720))
        stacked.paste(a, (0, 0))
        stacked.paste(b, (360, 0))
        stacked.save(root / 'replay-side-by-side.png')
        view = getattr(diff, 'get_flattened_data', diff.getdata)()
        metrics = {"width": 360, "height": 720, "different_pixels": sum(
            pixel != (0, 0, 0) for pixel in view), "difference_bounds": bounds,
            "cursor": 129, "scope": "synthetic real stdio worker; headless Flutter/Linux"}
        (root / 'pixels.json').write_text(json.dumps(metrics, indent=2) + '\n')

if __name__ == '__main__':
    main()
