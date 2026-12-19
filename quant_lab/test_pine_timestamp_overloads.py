"""Civil timestamps checked against known UTC instants using actual Pine runs."""
from datetime import datetime
import unittest

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime
from pine_timezone import time_zone


def utc(text):
    value = datetime.fromisoformat(text + "+00:00")
    return int(value.timestamp() * 1000)


def run(source, *, version=6, zone=None, mode="historical"):
    script = f'//@version={version}\nindicator("Civil times")\n{source}\n'
    runtime = PineRuntime(script, exchange_timezone=zone)
    start = utc("2025-01-02T00:00:00")
    return runtime.step(Bar(start, start + 60_000, 1, 1, 1, 1, 1), mode=mode)


class CivilTimestampTests(unittest.TestCase):
    def test_numeric_overloads_default_seconds_named_order_and_exchange_zone(self):
        source = """
plot(timestamp(2025, 1, 1))
plot(timestamp("GMT+0530", 2025, 1, 1, 8, 0, 9))
plot(timestamp(day=2, month=1, year=2025, timezone="UTC-03:30", minute=15))
"""
        for version in (5, 6):
            for mode in ("historical", "replay", "realtime"):
                with self.subTest(version=version, mode=mode):
                    frame = run(source, version=version, zone="Asia/Aden", mode=mode)
                    self.assertEqual([v for _, v in frame.plots], [
                        utc("2024-12-31T21:00:00"), utc("2025-01-01T02:30:09"),
                        utc("2025-01-02T03:45:00"),
                    ])

    def test_known_iana_dst_offsets_and_calendar_normalization(self):
        frame = run("""
plot(timestamp("America/New_York", 2025, 1, 2, 9, 30))
plot(timestamp("America/New_York", 2025, 7, 2, 9, 30))
plot(timestamp("UTC", 2024, 13, 0, 25))
""")
        self.assertEqual([v for _, v in frame.plots], [
            utc("2025-01-02T14:30:00"), utc("2025-07-02T13:30:00"),
            utc("2025-01-01T01:00:00"),
        ])

    def test_literal_default_is_utc_const_and_negative_epoch_keeps_millis(self):
        frame = run("""
const int day = timestamp(dateString="20 Aug 2024")
plot(day)
plot(timestamp("2025-01-02"))
plot(timestamp("1969-12-31T23:59:59.999+00:00"))
plot(timestamp("1 Jan 2025 00:00 +0500"))
""", zone="Asia/Aden")
        self.assertEqual([v for _, v in frame.plots], [
            utc("2024-08-20T00:00:00"), utc("2025-01-02T00:00:00"),
            -1, utc("2024-12-31T19:00:00"),
        ])
        with self.assertRaisesRegex(PineError, "const"):
            run('const int day = timestamp("UTC", 2025, 1, 1)\nplot(day)')

    def test_unsupported_or_ambiguous_civil_inputs_fail_closed(self):
        for call, issue in (
            ('timestamp("America/New_York", 2025, 11, 2, 1, 30)', "ambiguous or nonexistent"),
            ('timestamp("America/New_York", 2025, 3, 9, 2, 30)', "ambiguous or nonexistent"),
            ('timestamp(2025, 1, 1)', "exchange timezone"),
            ('timestamp("UTC", 2025, 1, 1, timezone="UTC")', "duplicate"),
            ('timestamp("UTC", 2025, 1, false)', "integers"),
            ('timestamp("UTC", 2025, day=1)', "missing"),
        ):
            with self.subTest(call=call), self.assertRaisesRegex(PineError, issue):
                run(f"plot({call})")
        for bad in ("../Etc/UTC", "UTC+14:01", "GMT+0060", ["UTC"]):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                time_zone(bad)

    def test_format_defaults_to_exchange_and_uses_documented_unpadded_tokens(self):
        frame = run("""
log.info(str.format_time(4005, "E M/d/y DDD h:m:s.SS a Z"))
log.info(str.format_time(4005, "E M/d/y D h:m:s.S a Z", "UTC0"))
plot(timestamp("UTC0", 1970, 1, 1))
""", zone="Asia/Aden")
        self.assertEqual([v for _, v in frame.plots], [0])
        self.assertEqual(frame.logs, (
            "Thu 1/1/1970 001 3:0:4.05 AM +0300",
            "Thu 1/1/1970 1 0:0:4.5 AM +0000",
        ))
        with self.assertRaisesRegex(PineError, "stronger qualifier"):
            run('simple string labelText = str.format_time(0)\nlog.info(labelText)', zone="Asia/Aden")
        with self.assertRaisesRegex(PineError, "unsupported date-format"):
            run('log.info(str.format_time(0, "MMMMM"))', zone="Asia/Aden")

    def test_format_time_uses_explicit_zone_without_changing_absolute_epoch(self):
        frame = run("""
log.info(str.format_time(123, "EEEE, dd MMMM yyyy HH:mm:ss.SSS Z", "UTC+3"))
log.info(str.format_time(-1, "EEE MMM dd yyyy 'at' HH:mm:ss.SSS", "UTC"))
plot(123)
""")
        self.assertEqual([v for _, v in frame.plots], [123])
        self.assertEqual(frame.logs, (
            "Thursday, 01 January 1970 03:00:00.123 +0300",
            "Wed Dec 31 1969 at 23:59:59.999",
        ))


if __name__ == "__main__":
    unittest.main()
