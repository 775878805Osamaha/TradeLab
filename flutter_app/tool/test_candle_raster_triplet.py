import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from PIL import Image, ImageDraw

from candle_raster_triplet import compare, measure
from native_chart_viewport import hash_bytes


class RasterTest(unittest.TestCase):
    def test_independent_components_and_fail_closed_occlusion(self):
        pic = Image.new("RGB", (24, 16), "white")
        pen = ImageDraw.Draw(pic)
        pen.line((5, 2, 5, 12), fill="teal")
        pen.rectangle((3, 5, 7, 8), fill="teal")
        expected, status = measure(pic, (0, 0, 12, 15), {(0, 128, 128)}, [])
        self.assertEqual(status, "body_and_wicks")
        self.assertEqual((expected["body_width"], expected["body_height"],
                          expected["wick_width_top"], expected["outer_top"],
                          expected["outer_bottom"]), (5, 4, 1, 2, 12))
        self.assertEqual(measure(pic, (0, 0, 12, 15), {(0, 128, 128)}, [(4, 2, 6, 3)])[1],
                         "occlusion_intersects_trace")
        pen.point((8, 3), fill="teal")
        self.assertEqual(measure(pic, (0, 0, 12, 15), {(0, 128, 128)}, [])[1],
                         "split_color_run")

    def test_cli_three_captures_and_calibration_guards(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            now = 1764547200000
            market = [[now, now+300000, "100", "106", "99", "102", "4"],
                      [now+300000, now+600000, "102", "110", "99", "101", "4"]]
            canonical = json.dumps(market, separators=(",", ":")).encode()
            (root / "bars.json").write_bytes(canonical)
            cal = dict(symbol="BINANCE:BTCUSDT", timeframe="5", timezone="UTC",
                       theme="dark", price_min=90, price_max=120, price_scale="linear",
                       start_utc="2025-12-01T00:00:00Z", end_utc="2025-12-01T00:10:00Z",
                       pane_width=26, pane_height=17, device_pixel_ratio=1,
                       data_sha256=hash_bytes(canonical), configuration_sha256="a"*64)
            contract = dict(regions={"plot": [0, 0, 22, 15], "price_axis": [22, 0, 26, 15],
                                     "time_axis": [0, 15, 26, 17]},
                            bar_spacing_px=12, price_precision=2, time_alignment_sha256="b"*64,
                            sealed_rows="bars.json", slots=[[0, 10, "up"], [11, 22, "down"]])
            for key, shift, right in (("reference", 0, 7), ("before", 1, 8), ("after", 0, 6)):
                pic = Image.new("RGB", (26, 17), "black")
                pen = ImageDraw.Draw(pic)
                pen.line((5, 2 + shift, 5, 12), fill="teal")
                pen.rectangle((3, 5, right, 8), fill="teal")
                pen.line((16, 2, 16, 12), fill="red")
                pen.rectangle((14, 5, 18, 9), fill="red")
                pic.save(root / f"{key}.png")
                contract[key] = dict(
                    calibration=dict(cal), crop=[0, 0, 26, 17], file=f"{key}.png",
                    sha256=hash_bytes((root / f"{key}.png").read_bytes()),
                    method="TradingView original PNG" if key == "reference" else "TradeLab isolated PNG",
                    overlays_hidden=True, crosshair_hidden=True, up=[[0, 128, 128]],
                    down=[[255, 0, 0]], occlusions=[])
            path = root / "comparison.json"
            path.write_text(json.dumps(contract))
            out = root / "demo"
            proc = subprocess.run([sys.executable, str(Path(__file__).with_name("candle_raster_triplet.py")),
                                   str(path), str(out)], check=True, capture_output=True)
            self.assertEqual(json.loads(proc.stdout)["coverage"], [{"body_and_wicks": 2}]*3)
            report = json.loads((out / "receipt.json").read_bytes())
            self.assertEqual(report["geometry_summary"]["before_delta"]["outer_top"]["max_abs"], 1)
            self.assertEqual(report["geometry_summary"]["after_delta"]["outer_top"]["max_abs"], 0)
            self.assertEqual(len(list(out.glob("*.png"))), 5)
            contract["before"]["calibration"]["theme"] = "light"
            path.write_text(json.dumps(contract))
            with self.assertRaisesRegex(ValueError, "Incompatible"):
                compare(path, root / "mixed")
            contract["before"]["calibration"]["theme"] = "dark"
            contract["before"].update(file="reference.png", sha256=contract["reference"]["sha256"])
            path.write_text(json.dumps(contract))
            with self.assertRaisesRegex(ValueError, "same file"):
                compare(path, root / "self")
            contract["before"].update(file="before.png",
                                      sha256=hash_bytes((root / "before.png").read_bytes()))
            contract["slots"][0][2] = "down"
            path.write_text(json.dumps(contract))
            with self.assertRaisesRegex(ValueError, "Slot direction"):
                compare(path, root / "wrong_slot")


if __name__ == "__main__":
    unittest.main()
