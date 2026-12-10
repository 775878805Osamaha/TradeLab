import csv
import io
import unittest
from hashlib import sha256
from pathlib import Path

from pine_weighted_ta_receipt import OUTPUT_FIELDS, Probe, compare_receipt

SCRIPT = Path(__file__).with_name("pine") / "conformance" / "weighted_ta_stage12.pine"
T0 = 1764547200000
W = 300000


def csv_bytes(rows):
    out = io.StringIO()
    csv.writer(out).writerows(rows)
    return out.getvalue().encode()


class WeightedNativeReceiptTests(unittest.TestCase):
    def setUp(self):
        self.probe = Probe("BINANCE:BTCUSDT", 5, T0 - 20 * W, T0, T0 + 4 * W)
        self.bars = [
            ["time_ms", "time_close_ms", "close", "volume"],
            *((T0 + k * W, T0 + (k + 1) * W, "10.25", "2.5") for k in range(-12, 4)),
        ]
        # Independent analytical expectations on a constant series. HMA and
        # VWMA equal the price wherever available; sparse HMA emits na
        # at its input gap. Dense MFI sums vanish. The first source
        # after a gap contributes both flows, giving sparse MFI 50.
        # VWAP starts at row 3.
        self.rows = []
        for j in range(4):
            before_anchor = j < 2
            msg = ["OMXTA12", "BINANCE:BTCUSDT", "5", str(self.probe.first_loaded_ms),
                   str(T0+j*W), str(T0+(j+1)*W), str(j == 2).lower(), "10.25",
                   "NaN" if j == 1 else "10.25", "2.5"] + ["10.25"] * 5 + ["NaN"] * 2
            if j == 1:
                msg[14] = "NaN"
            if not before_anchor:
                msg[16] = "50"
            msg += ["NaN" if before_anchor else "10.25"] * 4
            self.rows.append(msg)

    def check(self, mode="csv", **overrides):
        msgs = ["|".join(m) for m in self.rows]
        data = (csv_bytes([["Date", "Message"], *([f"bar {j}", m] for j, m in enumerate(msgs))])
                if mode == "csv" else "\n".join(msgs).encode())
        args = {"probe": self.probe, "raw": data, "bars_csv": csv_bytes(self.bars),
                "script": SCRIPT.read_bytes(), "mode": mode}
        args.update(overrides)
        return compare_receipt(**args)

    def test_matches_44_independent_expected_values_and_records_digests(self):
        report = self.check()
        self.assertTrue(report["matches"])
        self.assertEqual(report["rows"], 4)
        self.assertEqual(report["matched_by_field"], dict.fromkeys(OUTPUT_FIELDS, 4))
        self.assertEqual(report["sha256"]["bars"], sha256(csv_bytes(self.bars)).hexdigest())

    def test_transcription_retains_evidence_class(self):
        report = self.check(mode="transcribed")
        self.assertTrue(report["matches"])
        self.assertEqual(report["mode"], "transcribed")

    def test_highlights_first_native_value_and_na_mask_differences(self):
        self.rows[0][14] = "10.20"
        self.rows[1][16] = "50.0"
        report = self.check()
        self.assertFalse(report["matches"])
        self.assertEqual(report["divergent_by_field"]["mfi_sparse"], 1)
        self.assertEqual(report["first_divergence"]["field"], "hma_sparse")
        self.assertEqual(report["first_divergence"]["time_ms"], T0)
        self.assertEqual(report["first_divergence"]["kind"], "value")
        self.rows[0][14] = "10.25"
        self.rows[1][14] = "10.25"
        masked = self.check()["first_divergence"]
        self.assertEqual((masked["field"], masked["time_ms"], masked["kind"]),
                         ("hma_sparse", T0 + W, "na-mask"))

    def test_rejects_omitted_duplicated_and_reordered_rows(self):
        original = self.rows.copy()
        for broken in [original[:-1], original + original[-1:],
                       [original[1], original[0], *original[2:]]]:
            with self.subTest(length=len(broken)), self.assertRaises(ValueError):
                self.rows = broken
                self.check()

    def test_rejects_wrong_chart_identity_anchor_and_source_volume(self):
        for field, fake in [(1, "BINANCE:ETHUSDT"), (2, "1"), (3, str(T0)), (6, "false"),
                            (7, "10.26"), (8, "NaN"), (9, "2.6")]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                original = self.rows[2][field]
                self.rows[2][field] = fake
                try:
                    self.check()
                finally:
                    self.rows[2][field] = original

    def test_rejects_missing_warmup_gaps_and_wrong_hashes(self):
        for bad in [self.bars[:1] + self.bars[2:], self.bars[:3] + self.bars[4:]]:
            with self.assertRaises(ValueError):
                self.check(bars_csv=csv_bytes(bad))
        for field in ("logs_sha256", "bars_sha256", "script"):
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, "SHA-256"):
                self.check(**{field: b"not pinned" if field == "script" else "0" * 64})

    def test_rejects_unprovable_warmup_suffix_and_accepts_complete_origin(self):
        self.bars[1] = (*self.bars[1][:3], "NaN")
        with self.assertRaisesRegex(ValueError, "warm-up suffix"):
            self.check()
        self.bars[1:1] = [
            (T0 + k * W, T0 + (k + 1) * W, "10.25", "2.5") for k in range(-20, -12)
        ]
        self.assertTrue(self.check()["matches"])

    def test_rejects_nonfinite_and_exponent_not_in_pine_format(self):
        for value in ("Infinity", "-Infinity", "+NaN", "1e8", "1,234", " NaN"):
            self.rows[3][-1] = value
            with self.subTest(value=value), self.assertRaises(ValueError):
                self.check()
