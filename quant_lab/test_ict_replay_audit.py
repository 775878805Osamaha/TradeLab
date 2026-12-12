import csv
from datetime import datetime, timedelta
import io
import unittest

from engine_compare import TraceError
from ict_replay_audit import audit


BEGIN = datetime.fromisoformat("2025-12-01T00:00:00+00:00")
STEP = timedelta(minutes=5)


def _ms(dt):
    return str(int(dt.timestamp()) * 1000)


def records(model="forever", *, elapsed=10, core=None, aux=None, errors="0"):
    for index in range(elapsed // 5):
        opened = BEGIN + index * STEP
        prefix = [model, "BINANCE:BTCUSDT", "5m", _ms(opened), _ms(opened + STEP)]
        day = opened.isoformat()[:-6] + ".000-00:00"
        yield (day, "|".join(["OMXICT1", *prefix, (core or {}).get(index, "")]))
        if model == "fractal":
            yield (day, "|".join(["OMXICTX1", *prefix, _ms(BEGIN - STEP),
                                  errors, (aux or {}).get(index, "")]))


def raw(rows):
    stream = io.StringIO(newline="")
    writer = csv.writer(stream)
    writer.writerow(["Date", "Message"])
    writer.writerows(rows)
    return stream.getvalue().encode()


def check(first, repeat, model="forever"):
    return audit(raw(first), raw(repeat), model=model, symbol="BINANCE:BTCUSDT", frame="5m",
                 start=BEGIN.isoformat(), end=(BEGIN + 2 * STEP).isoformat())


class ReplayAuditTests(unittest.TestCase):
    def test_counts_empty_candles_and_lacks_forever_telemetry(self):
        result = check(records(), records())
        self.assertEqual(result["candles"], 2)
        self.assertEqual(result["first"]["no_event_candles"], 2)
        self.assertIsNone(result["first"]["capture_errors"])
        self.assertIsNone(result["first"]["first_loaded_utc"])
        self.assertFalse(result["tradelab_parity_verified"])
        self.assertFalse(result["live_no_repaint_verified"])

    def test_detects_first_difference_and_preserves_event_multiplicity(self):
        event = "FVG,bearish," + _ms(BEGIN) + ",1,2"
        other = "LIQUIDITY_SWEEP,bullish," + _ms(BEGIN) + ",2,2"
        result = check(records(core={0: f"{event};{other}", 1: f"{event};{event}"}),
                       records(core={0: f"{other};{event}", 1: event}))
        self.assertEqual(result["status"], "different")
        self.assertEqual(result["order_only_candles"], 1)
        self.assertEqual(result["changed_candles"], 1)
        self.assertEqual(result["first_difference"]["open"], "2025-12-01T00:05:00.000000Z")
        self.assertEqual(len(result["first_difference"]["channels"]["OMXICT1"]["first_only"]), 1)

    def test_distinguishes_missing_core_and_aux_rows(self):
        good = list(records("fractal"))
        for index, channel in [(0, "OMXICT1"), (1, "OMXICTX1")]:
            with self.subTest(channel=channel):
                with self.assertRaisesRegex(TraceError, "missing " + channel):
                    check(good, good[:index] + good[index + 1:], "fractal")
                with self.assertRaisesRegex(TraceError, "duplicate " + channel):
                    check(good, good + [good[index]], "fractal")

    def test_rejects_wrong_close_envelope_and_future_anchor(self):
        good = list(records())
        day, message = good[0]
        variants = [
            ("2025-12-01T00:05:00Z", message),
            (day, message.replace(_ms(BEGIN + STEP), _ms(BEGIN + 2 * STEP))),
            (day, message + "FVG,bearish," + _ms(BEGIN + 2 * STEP) + ",1,2"),
        ]
        for row in variants:
            with self.subTest(row=row), self.assertRaises(TraceError):
                check(good, [row, good[1]])

    def test_fractal_aborts_on_capture_errors(self):
        with self.assertRaisesRegex(TraceError, "capture errors"):
            check(records("fractal"), records("fractal", errors="1"), "fractal")

    def test_fractal_audits_auxiliary_events_but_not_first_loaded_provenance(self):
        good = list(records("fractal"))
        repeat = [(day, message.replace(_ms(BEGIN - STEP), _ms(BEGIN - 2 * STEP)))
                  for day, message in good]
        result = check(good, repeat, "fractal")
        self.assertEqual(result["status"], "scoped_native_agreement")
        self.assertNotEqual(result["first"]["first_loaded_utc"], result["repeat"]["first_loaded_utc"])
        self.assertEqual(result["repeat"]["capture_errors"], 0)
        result = check(good, records("fractal", aux={1: f"EARLY_CISD,bearish,{_ms(BEGIN)},1,2"}),
                       "fractal")
        self.assertIn("OMXICTX1", result["first_difference"]["channels"])


if __name__ == "__main__":
    unittest.main()
