"""Hermetic timezone/calendar schedule witnesses; not native Pine execution."""
from datetime import datetime
import unittest

from pine_frontend import PineError
from pine_runtime import Bar,PineRuntime
from pine_session_clock import session_clock_bar


H=3_600_000
M=60_000


def utc(text):
    return int(datetime.fromisoformat(text).timestamp()*1000)


def chart(stamp,width=H):
    return Bar(stamp,stamp+width,10,10,10,10,1)


def row(engine,stamp,width=H):
    return tuple(value for _,value in engine.step(chart(stamp,width)).plots)


class SessionClockTests(unittest.TestCase):
    def test_documented_short_last_hour_does_not_change_market_candle(self):
        engine=PineRuntime('''//@version=6
indicator("Session clock")
plot(time(timeframe="",session="0900-1130",timezone="UTC"))
plot(time_close("", "0900-1130", "UTC"))
plot(time_close)
''',chart_timeframe="60")
        day=utc("2025-03-07T00:00:00+00:00")
        self.assertEqual(row(engine,day+8*H),(None,None,day+9*H))
        self.assertEqual(row(engine,day+9*H),(day+9*H,day+10*H,day+10*H))
        self.assertEqual(row(engine,day+10*H),(day+10*H,day+11*H,day+11*H))
        self.assertEqual(row(engine,day+11*H),(day+11*H,day+11*H+30*M,day+12*H))
        self.assertEqual(row(engine,day+12*H),(None,None,day+13*H))

    def test_weekday_overnight_uses_end_day_and_ignores_holiday_unknown(self):
        close=H
        session="1700-0400:2"
        # Starts Sunday and is labeled for Monday; Friday -> Saturday does
        # not become Monday. No claim that the venue traded on these days.
        start=utc("2025-03-09T17:00:00+00:00")
        self.assertEqual(session_clock_bar(start,H,H,session,"UTC"),(start,start+close))
        last=start+10*H
        self.assertEqual(session_clock_bar(last,H,H,session,"UTC"),(last,last+close))
        self.assertIsNone(session_clock_bar(last+H,H,H,session,"UTC"))
        self.assertIsNone(session_clock_bar(start-2*24*H,H,H,session,"UTC"))
        split="0900-1130,1300-1545:23456"
        day=utc("2025-03-10T00:00:00+00:00")
        self.assertIsNone(session_clock_bar(day+12*H,H,H,split,"UTC"))
        self.assertEqual(session_clock_bar(day+15*H,H,H,split,"UTC"),(day+15*H,day+15*H+45*M))

    def test_us_dst_only_iana_moves_in_utc_fixed_offset_does_not(self):
        friday=utc("2025-03-07T14:30:00+00:00")
        monday=utc("2025-03-10T13:30:00+00:00")
        def run(timezone):
            engine=PineRuntime('''//@version=5
indicator("Spring transition clock")
plot(time("60","0930-1130:23456"))
plot(time_close("60","0930-1130:23456"))
''',observed_chart=True,exchange_timezone=timezone,chart_timeframe="30")
            return [row(engine,t,30*M) for t in (friday,friday+30*M,monday,monday+30*M)]
        bars=run("America/New_York")
        self.assertEqual(bars,[(friday,friday+H),(friday,friday+H),
                               (monday,monday+H),(monday,monday+H)])
        fixed=run("UTC-05:00")
        self.assertEqual(fixed[:2],bars[:2])
        self.assertEqual(fixed[2:],[(None,None),(None,None)])

    def test_same_ms_calculation_in_historical_replay_and_supplied_observation(self):
        base=utc("2025-06-02T09:00:00+00:00")
        source='''//@version=6
indicator("Schedule only")
plot(time_close("120", "0900-1130:23456", "UTC"))
'''
        for mode in ("historical","replay","realtime"):
            engine=PineRuntime(source,chart_timeframe="60")
            self.assertEqual([engine.step(chart(base+i*H),mode=mode).plots[0][1] for i in range(3)],
                             [base+2*H,base+2*H,base+2*H+30*M])

    def test_spring_nonexistent_and_fall_repeated_boundary_fail_closed(self):
        for time,session in (
            ("2025-03-09T07:00:00+00:00","0230-0400"),
            ("2025-11-02T07:00:00+00:00","0130-0400"),
        ):
            with self.subTest(time=time),self.assertRaisesRegex(ValueError,"DST session boundary"):
                session_clock_bar(utc(time),30*M,H,session,"America/New_York")

    def test_non_admitted_shapes_and_timezones_never_commit(self):
        source='''//@version=6
indicator("Gates")
plot(time_close("60","0930-1100","UTC"))
'''
        stamp=utc("2025-03-07T10:00:00+00:00")
        engine=PineRuntime(source,chart_timeframe="60")
        with self.assertRaisesRegex(PineError,"not aligned"):
            row(engine,stamp)
        self.assertEqual(engine.count,0)
        for requested,zone,diagnostic in (
            ('30',"UTC","aligned intraday"),
            ('1W',"UTC","weeks/months"),
            ('60',"UTC+15","fixed offset"),
        ):
            r=PineRuntime(source.replace('"60"',f'"{requested}"').replace('"UTC"',f'"{zone}"'),
                          chart_timeframe="60")
            with self.subTest(requested=requested,zone=zone), self.assertRaisesRegex(PineError,diagnostic):
                row(r,stamp)
            self.assertEqual(r.count,0)
