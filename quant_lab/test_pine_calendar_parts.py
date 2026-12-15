"""True Pine execution checks for exchange-local calendar fields."""
from datetime import datetime
import unittest

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime


def started(utc):
    epoch = int(datetime.fromisoformat(utc + "+00:00").timestamp() * 1000)
    return Bar(epoch, epoch + 3600000, 1, 1, 1, 1, 1)


def read(runtime, candle, mode="historical"):
    return [value for _, value in runtime.step(started(candle), mode=mode).plots]


class CalendarTests(unittest.TestCase):
    def test_exchange_open_components_are_causal_and_support_history(self):
        for version in (5, 6):
            for mode in ("historical", "replay", "realtime"):
                source = f"""//@version={version}
indicator("Civil parts")
const int sunday = dayofweek.sunday
plot(year)
plot(month)
plot(dayofmonth)
plot(dayofweek)
plot(hour)
plot(minute)
plot(second)
plot(dayofweek[1])
plot(second(time=time, timezone="UTC"))
plot(sunday)
"""
                subject = PineRuntime(source, exchange_timezone="Asia/Aden")
                with self.subTest(version=version, mode=mode):
                    self.assertEqual(read(subject, "2025-01-04T20:58:17", mode),
                                     [2025, 1, 4, 7, 23, 58, 17, None, 17, 1])
                    self.assertEqual(read(subject, "2025-01-04T21:58:17", mode),
                                     [2025, 1, 5, 1, 0, 58, 17, 7, 17, 1])

    def test_iana_call_across_dst_with_missing_value_untouched(self):
        source = """//@version=6
indicator("Offset and daylight")
plot(hour(time, "America/New_York"))
plot(hour(time, "UTC-5"))
plot(hour(time[1], "UTC"))
"""
        runtime = PineRuntime(source)
        self.assertEqual(read(runtime, "2025-03-09T06:00:00"), [1, 1, None])
        self.assertEqual(read(runtime, "2025-03-09T07:00:00"), [3, 2, 6])

    def test_existing_hour_binding_is_not_reinterpreted_as_a_calendar_name(self):
        subject = PineRuntime("""//@version=6
indicator("Local hours")
int hour = bar_index + 20
plot(hour)
plot(hour[1])
plot(hour(time, "UTC"))
""")
        self.assertEqual(read(subject, "2025-03-09T06:00:00"), [20, None, 6])
        self.assertEqual(read(subject, "2025-03-09T07:00:00"), [21, 20, 7])

    def test_failed_zone_never_commits(self):
        subject = PineRuntime('//@version=6\nindicator("No assumed venue")\nplot(hour)')
        with self.assertRaisesRegex(PineError, "exchange timezone"):
            read(subject, "2025-03-09T06:00:00")
        self.assertEqual(subject.count, 0)

    def test_confirmed_secondary_calendar_uses_the_supplied_zone_not_chart_zone(self):
        source = """//@version=6
indicator("Explicit secondary timezones")
plot(request.security("EX:REMOTE", "120", hour(time, "Asia/Aden")))
plot(request.security("EX:REMOTE", "120", hour(time=time, timezone="America/New_York")))
"""
        raw = [
            started("2025-01-04T20:00:00"),
            started("2025-01-04T22:00:00"),
            started("2025-01-05T00:00:00"),
        ]
        feed = [Bar(b.time, b.time + 7200000, 1, 1, 1, 1, 1) for b in raw]
        for mode in ("replay", "historical"):
            runtime = PineRuntime(source, feeds={("EX:REMOTE", "120"): feed},
                                  chart_symbol="EX:CHART", chart_timeframe="60",
                                  exchange_timezone="Pacific/Honolulu")
            actual = [read(runtime, day + "T" + hour + ":00:00", mode) for day, hour in [
                ("2025-01-04", "20"), ("2025-01-04", "21"), ("2025-01-04", "22"),
                ("2025-01-04", "23"), ("2025-01-05", "00"),
            ]]
            self.assertEqual(actual, [[None, None], [23, 15], [23, 15], [1, 17], [1, 17]])

    def test_secondary_intrabar_values_keep_integer_type_and_utc_prefix(self):
        body = """//@version=6
indicator("Explicit minute fields")
array<int> stamps = request.security_lower_tf("EX:REMOTE", "1", minute(time, "UTC"))
plot(array.size(stamps))
plot(array.size(stamps) == 0 ? na : array.get(stamps, 0))
"""
        start = started("2025-01-04T20:00:00").time
        one_minute = 60000
        minute_feed = [Bar(start + i * one_minute, start + (i+1) * one_minute,
                           1, 1, 1, 1, 1) for i in range(5, 15)]
        subject = PineRuntime(body, feeds={("EX:REMOTE", "1"): minute_feed},
                             chart_symbol="EX:CHART", chart_timeframe="5",
                             exchange_timezone="Asia/Aden")
        vals = []
        for ix in range(4):
            base = start + ix * 5 * one_minute
            vals.append([v for _,v in subject.step(
                Bar(base, base + 5 * one_minute, 1, 1, 1, 1, 1), mode="replay").plots])
        self.assertEqual(vals, [[0, None], [5, 5], [5, 10], [0, None]])

    def test_remote_clock_without_exchange_metadata_is_not_guessed(self):
        source = """//@version=6
indicator("Remote")
plot(request.security("BINANCE:BTCUSDT", "60", hour(time)))
"""
        with self.assertRaisesRegex(PineError, "remote exchange timezone"):
            PineRuntime(source)


if __name__ == "__main__":
    unittest.main()
