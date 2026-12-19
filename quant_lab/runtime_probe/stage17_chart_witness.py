"""Deterministic public OHLC vector for end-to-end Flutter screenshot evidence."""
from hashlib import sha256
import json
import sys

from runtime_probe.contract import encode, execute


SOURCE = """//@version=6
strategy("Stage 17 calibrated chart witness", process_orders_on_close=true)
var line rangeLine = na
var box region = na
if bar_index == 6
    strategy.entry("L", strategy.long, qty=1)
    rangeLine := line.new(6, 140, 39, 140, color=#00bdcc, width=3, style=line.style_dashed)
if bar_index == 12
    region := box.new(12, 134, 31, 123, bgcolor=#8566ec50, border_color=#8566ec)
if bar_index == 16
    label.new(16, 132, "Pine", textcolor=#ffffff, color=#7a28cb)
if bar_index == 29
    strategy.close("L")
plot(ta.sma(close, 5), "SMA5")
"""
START = 1_767_225_600_000
ROWS = []
for index in range(48):
    base = 110.0 + index * .35 + (index % 12 - 6) * .55
    close = base + (1.9 if index % 3 else -2.7)
    opened = round(base, 2)
    close = round(close, 2)
    t = START + 60_000 * index
    ROWS.append([t, t + 60_000, opened, round(max(opened, close) + 1.13, 2),
                 round(min(opened, close) - 1.27, 2), close, 20.0 + index, True])

CONTEXT = {"symbol": "TRDLAB:QA", "timeframe": "1", "mode": "historical",
           "statement_budget": 10_000}
CONFIG = {"width": 760, "height": 480, "axis_width": 61, "ruler_height": 24,
          "bar_width": 13, "right_margin_bars": 2, "price_min": 100,
          "price_max": 145, "timezone": "UTC", "device_pixel_ratio": 1,
          "chart_kind": "hollowCandles", "grid": "fixed-price-and-calendar-time"}


def main():
    result = execute({"version": 1, "script": SOURCE, "inputs": {}, "context": CONTEXT,
                      "updates": ROWS, "response": "events"})
    if not result["ok"]:
        raise SystemExit(str(result["error"]))
    result.pop("timing")
    result["timing"] = {}
    payload = {"version": 1, "fixture_origin": "public_synthetic",
               "config": CONFIG, "context": CONTEXT, "rows": ROWS,
               "data_sha256": sha256(encode(ROWS)).hexdigest(),
               "configuration_sha256": sha256(encode(CONFIG)).hexdigest(),
               "result": result}
    json.dump(payload, sys.stdout, sort_keys=True, separators=(",", ":"), allow_nan=False)
    print()


if __name__ == "__main__":
    main()
