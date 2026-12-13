from pathlib import Path
from PIL import Image, ImageChops
import hashlib
import json
import sys
root = Path(sys.argv[1])
expected = {f"{screen}-{locale}.png" for screen in ("chart", "picker", "watchlist") for locale in ("en", "ar")}
for side in ("before", "after"):
    actual = {image.name for image in (root / side).glob("*.png")}
    if actual != expected:
        raise SystemExit(f"{side}: unexpected witness set (missing {sorted(expected - actual)}, extra {sorted(actual - expected)})")
records = {}
for before in sorted((root/'before').glob('*.png')):
    after = root/'after'/before.name
    a = Image.open(before).convert('RGB')
    b = Image.open(after).convert('RGB')
    if a.size != b.size:
        raise ValueError(f'sizes differ on {before.name}')
    changed = ImageChops.difference(a,b).point(lambda c: 255 if c else 0).convert('L').point(lambda c: 255 if c else 0)
    dims = [*a.size]
    total = dims[0] * dims[1]
    count = changed.histogram()[255]
    mask = Image.new('RGB', a.size, (15,18,24))
    mask.paste((241,78,103), (0,0,*a.size), changed)
    mask.save(root/('pixel-diff-'+before.name))
    strip = Image.new('RGB', (3*dims[0]+16,dims[1]), (125,125,125))
    for index, image in enumerate((a,b,mask)):
        strip.paste(image,(index*(dims[0]+8),0))
    strip.save(root/('comparison-'+before.name))
    records[before.name] = {
        'canvas': dims, 'changed_pixels': count,
        'changed_percent': round(100*count/total, 4),
        'changed_bbox': changed.getbbox(),
        'before_sha256': hashlib.sha256(before.read_bytes()).hexdigest(),
        'after_sha256': hashlib.sha256(after.read_bytes()).hexdigest(),
    }
(root/'pixel-diff-summary.json').write_text(json.dumps(records, indent=2)+'\n')
