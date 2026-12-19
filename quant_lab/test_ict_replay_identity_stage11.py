"""Synthetic parser checks; native evidence is opt-in and stored privately."""
import csv
import io
import unittest

from ict_replay_feed_intervention import summarize_effect
from ict_replay_identity_report import receipt

BTC = "BINANCE:BTCUSDT"
ETH = "BINANCE:ETHUSDT"


def encode(*messages):
    buffer = io.StringIO()
    w = csv.writer(buffer)
    w.writerow(["Date", "Message"])
    for msg in messages:
        w.writerow(["2025-11-26T14:00:00.000-00:00", msg])
    return buffer.getvalue().encode()


def paired():
    main = "|".join(["OMXID1", "300000", "600000", "false", "true", "true", BTC, ETH, "0",
                     "1,234.5", "true", "1234.5", "true", "1234.5", "true", "1234.5",
                     "false", "NaN", "1250", "1210", *(["NaN"]*8), "0", "0"])
    return main, "OMXID2|300000|true|true|false|NaN|false"


class IdentityTests(unittest.TestCase):
    def test_identity_and_duplicates(self):
        x, y = paired()
        r = receipt(encode(x, y, x, y), BTC, ETH, operator_mode="all-charts")
        self.assertEqual(r["distinct_confirmed_replay_bars"], 1)
        self.assertEqual(r["counts"]["replay_updates"], 2)
        for k in ("plain_self_exact", "peer_same_tf_missing", "self_ltf_empty",
                  "peer_htf_previous_pair_missing", "dynamic_matches_selected_static_request"):
            self.assertEqual(r["counts"][k], 2)

    def test_truncated_or_wrong_symbol_cant_pass(self):
        x, y = paired()
        for bad in (encode(x), encode(y, x), encode(x, y.replace("300000", "301000"))):
            with self.assertRaises(ValueError):
                receipt(bad, BTC, ETH)
        with self.assertRaisesRegex(ValueError, "wrong chart"):
            receipt(encode(x, y), ETH, BTC)

    def test_event_intervention_reports_lost_reference_separately(self):
        k = (0, "OMXICT1")
        needed = ("SMT", "bull", 1, 1, 2)
        extra = ("SMT", "bull", 2, 1, 2)
        assert needed != extra
        r = summarize_effect({k: [needed]}, {k: [needed, extra]}, {k: []})
        self.assertEqual(r["baseline_exact_reference_removed"], {"SMT": 1})
        self.assertEqual(r["baseline_extras_removed"], {"SMT": 1})
        with self.assertRaisesRegex(ValueError, "grids must match"):
            summarize_effect({k: []}, {k: []}, {})

class PinnedNativeObserverTests(unittest.TestCase):
    def test_build_preserves_everything_except_three_input_defaults(self):
        import ict_forever_native_stage11 as observer
        source=(observer.Path(observer.__file__).parent/"pine"/"forever_model_capture.pine").read_bytes()
        captured=observer.build(source)
        self.assertTrue(captured.endswith(observer.APPENDIX))
        model=captured[:-len(observer.APPENDIX)]
        for old, new in observer.BINDINGS:
            model=model.replace(new, old, 1)
        self.assertEqual(model, source.decode().replace("\r\n","\n"))
        with self.assertRaisesRegex(ValueError, "differs from the pinned source"):
            observer.build(source+b"\n")
