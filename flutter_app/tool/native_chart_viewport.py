"""Verify a *local-only* TradingView Pine Logs viewport receipt.

Does not connect to TradingView, infer a pixel transform, or publish market
data. The capture is explicitly not a candidate for exact pixel parity.
"""
from argparse import ArgumentParser
import csv
from datetime import datetime, timedelta
from decimal import Decimal, InvalidOperation
from hashlib import sha256
from io import BytesIO, StringIO
import json
from pathlib import Path
import re

from PIL import Image

TS = re.compile(r"^[0-9]{13}$")
NUMBER = re.compile(r"^(?:0|[1-9][0-9]*)(?:\.[0-9]{1,12})?$")
IDENTITY = re.compile(r"^[A-Z0-9_]+:[A-Z0-9_.!]+$")
MAX_PRICE = Decimal("1e20")
MAX_JPEG_PIXELS = 4_000_000
MAX_VISIBLE_BARS = 2000
MAX_INPUT_BYTES = 4_000_000
ONE_MS = timedelta(milliseconds=1)
EPOCH = datetime.fromisoformat("1970-01-01T00:00Z")


def hash_bytes(value):
    return sha256(value).hexdigest()


def checked_file(path):
    with path.open("rb") as handle:
        data = handle.read(MAX_INPUT_BYTES + 1)
    if not data or len(data) > MAX_INPUT_BYTES:
        raise ValueError("Missing or oversized native capture file")
    return data


def utc_ms(raw):
    try:
        parsed = datetime.fromisoformat(raw)
    except (TypeError, ValueError):
        raise ValueError("Missing valid platform UTC timestamp") from None
    if parsed.utcoffset() != timedelta():
        raise ValueError("Missing valid platform UTC timestamp")
    return (parsed - EPOCH) // ONE_MS


def parse_meta(message):
    start_at = message.index("OMXV18META|")
    items = message[start_at:].split("|")
    if len(items) != 6 or not IDENTITY.fullmatch(items[1]):
        raise ValueError("Unknown native metadata schema")
    symbol, frame, left, right, tick = items[1:]
    left, right = left.replace(",", ""), right.replace(",", "")
    if not re.fullmatch(r"[1-9][0-9]{0,3}", frame) or not TS.fullmatch(left) or not TS.fullmatch(right):
        raise ValueError("Unsupported native resolution or label time")
    tick = decimal_value(tick)
    if not tick:
        raise ValueError("Tick size must be positive")
    stride = int(frame) * 60_000
    start, end = int(left), int(right)
    if start > end or (end - start) % stride or (end - start) // stride + 1 > MAX_VISIBLE_BARS:
        raise ValueError("Invalid or oversized native pane interval")
    return symbol, frame, start, end, tick


def decimal_value(raw):
    if not NUMBER.fullmatch(raw):
        raise ValueError("Unexpected market value formatting")
    try:
        value = Decimal(raw)
    except InvalidOperation:
        raise ValueError("Unexpected market value") from None
    if not value.is_finite() or not 0 <= value <= MAX_PRICE:
        raise ValueError("Unexpected market value")
    return value


def parse_logs(raw, bound):
    symbol, frame, start, end, tick = bound
    stride = int(frame) * 60_000
    stream = csv.reader(StringIO(raw.decode("utf-8-sig"), newline=""))
    if next(stream, []) != ["Date", "Message"]:
        raise ValueError("Expected original Pine Logs Date,Message export")
    observed, metadata = {}, []
    for row in stream:
        if len(row) != 2:
            raise ValueError("Malformed Pine Logs row")
        date, message = row
        logged = utc_ms(date)
        if message.startswith("OMXV18META|"):
            metadata.append(parse_meta(message))
            continue
        values = message.split("|")
        if (len(values) != 9 or values[0] != "OMXV18" or values[1] != "sealed"
                or not TS.fullmatch(values[2]) or not TS.fullmatch(values[3])):
            raise ValueError("Missing sealed native OHLC record or wrong witness script")
        opening, closing = map(int, values[2:4])
        o, h, lo, c, vol = map(decimal_value, values[4:])
        if (logged != opening or closing - opening != stride or not start <= opening <= end
                or not 0 < lo <= min(o, c) <= max(o, c) <= h
                or any(value % tick for value in (o, h, lo, c))):
            raise ValueError("Native bar does not belong to the calibrated OHLC chronology")
        if opening in observed:
            raise ValueError("Repeated native bar; capture must be deduplicated at source")
        observed[opening] = [opening, closing, *values[4:]]
    if not metadata or set(metadata) != {bound}:
        raise ValueError("Downloaded log history includes another viewport")
    required = list(range(start, end + 1, stride))
    if sorted(observed) != required:
        raise ValueError("Native viewport OHLC coverage is incomplete")
    return [observed[opening] for opening in required], len(metadata)


def read_calibrated_capture(source_dir, output_dir):
    raw_path = source_dir / "native-viewport-logs.csv"
    full_path = source_dir / "native-viewport-full.private.jpg"
    meta_path = source_dir / "native-capture.json"
    logs, full = checked_file(raw_path), checked_file(full_path)
    evidence = checked_file(meta_path)
    enclosing = json.loads(evidence)
    if enclosing.get("full_jpeg_sha256") != hash_bytes(full) or enclosing.get("log_sha256") != hash_bytes(logs):
        raise ValueError("Original screenshot or log bytes differ")
    if not re.search(r"\b[0-9]{2}:[0-9]{2}:[0-9]{2} UTC$", enclosing.get("utc_control", "")):
        raise ValueError("Missing UTC chart ruler evidence")
    before, after = (parse_meta(enclosing[key]) for key in ("before_meta", "after_meta"))
    if before != after:
        raise ValueError("Visible viewport changed around the screenshot")
    rows, seen_meta = parse_logs(logs, before)
    clip = enclosing["clip"]
    if set(clip) != {"x", "y", "width", "height"} or any(type(v) is not int for v in clip.values()):
        raise ValueError("Expected an exact integer viewport crop")
    x, y, w, h = (clip[k] for k in ("x", "y", "width", "height"))
    with Image.open(BytesIO(full), formats=("JPEG",)) as image:
        if image.width * image.height > MAX_JPEG_PIXELS or not (
            0 <= x < x + w <= image.width and 0 <= y < y + h <= image.height
        ):
            raise ValueError("Viewport crop is outside the original screenshot")
        cropped = image.crop((x, y, x + w, y + h)).convert("RGB")
        full_shape = image.size
    output_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    # This PNG is a crop of the decoded original JPEG, not an original PNG
    # capture. Do not silently count compression differences as renderer bugs.
    with (output_dir / "native-viewport-crop.from-jpeg.png").open("xb") as handle:
        cropped.save(handle, format="PNG")
    symbol, timeframe, start, end, tick = before
    canonical = json.dumps(rows, ensure_ascii=True, separators=(",", ":")).encode("ascii")
    receipt = {"verified": "same native viewport timestamps and all sealed OHLCV bars",
               "market_data_private": True, "source": "TradingView Pine Logs UI",
               "symbol": symbol, "resolution_minutes": int(timeframe), "timezone": "UTC",
               "first_open_ms": start, "last_open_ms": end, "last_close_ms": rows[-1][1],
               "tick_size": str(tick), "row_count": len(rows), "metadata_messages": seen_meta,
               "raw_audit_sha256": hash_bytes(evidence), "raw_logs_sha256": hash_bytes(logs),
               "normalized_ohlcv_sha256": hash_bytes(canonical),
               "original_full_jpeg_sha256": hash_bytes(full), "original_full_dimensions": full_shape,
               "crop_css_pixels": clip, "derived_png_sha256":
                   hash_bytes((output_dir / "native-viewport-crop.from-jpeg.png").read_bytes()),
               "verified_exact_price_scale": False, "verified_lossless_native_pixels": False,
               "exact_pixel_parity_eligible": False,
               "unverified": ["price-axis bounds and sub-pixel transforms",
                              "Control labels and preexisting strategy marks behind the crop",
                              "Lossless native pixels"],}
    candidate = {"version": 1, "fixture_origin": "private_tradingview_viewport",
                 "images_matched": False, "viewport_matched": False,
                 "market_symbol": symbol, "resolution_minutes": int(timeframe),
                 "native_dimensions": [w, h], "rows": rows,
                 "data_sha256": receipt["normalized_ohlcv_sha256"]}
    for file, data in (("native-viewport-receipt.json", receipt),
                       ("private-candidate-render-input.json", candidate)):
        with (output_dir / file).open("x", encoding="utf-8") as handle:
            json.dump(data, handle, sort_keys=True, indent=2)
            handle.write("\n")
    return receipt


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("source_dir", type=Path)
    parser.add_argument("output_dir", type=Path)
    args = parser.parse_args()
    print(json.dumps(read_calibrated_capture(args.source_dir, args.output_dir), indent=2))


if __name__ == "__main__":
    main()
