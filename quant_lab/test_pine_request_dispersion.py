"""Independent Decimal dispersion oracles for causal runtime requests.

The default closed OHLC fixtures are deterministic, not TradingView data. A
second mode qualifies the same runtime with already-held public Binance rows.
"""
import hashlib
import json
import os
import unittest
from bisect import bisect_right
from decimal import Decimal, localcontext
from math import isclose
from pathlib import Path

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineError, PineRuntime

START = 1764583200000
FIVE = 300_000
FIFTEEN = 900_000
SOURCE = "BINANCE:BTCUSDT"
PEER = "BINANCE:ETHUSDT"
BAD_CLOSE = 9876543.0
KERNELS = ("ta.stdev(close, 3)", "ta.variance(close, 3, false)",
           "ta.dev(close, 3)", "ta.bbw(close, 3, 2)")
NAMES = ("sd", "variance", "deviation", "bandwidth")
NA = (None,) * len(NAMES)
SHA_5 = "1bca1fcd918f2b221d5d9f1123e1ec9008ab8bc547324cadb899fc5c71e9f5e9"
SHA_15 = "7eabe05e86b74f9e591c693d96d1adb634b59ba4295f52a01ef43ba0df7d880e"


def _closed(t, stride, close):
    return Bar(t, t + stride, close + 1, close + 2, close - 2, close, 2.5)


def _cases(count=24):
    # Alternate moves (not an affine arithmetic progression), plus bars before
    # and after the narrower chart prefix. Prices never come from a future row.
    def rows(stride, n, base):
        return tuple(_closed(START + i * stride, stride,
                             base + ((i * i * 11 + i * 7) % 43) / 4)
                     for i in range(n))
    return (rows(FIVE, count, 100), rows(FIFTEEN, count // 3, 100),
            rows(FIVE, count + 6, 200), rows(FIFTEEN, count // 3 + 3, 200))


def _series(provider, index):
    if index < 2:
        return NA
    with localcontext() as ctx:
        ctx.prec = 55
        window = [Decimal(str(bar.close)) for bar in provider[index - 2:index + 1]]
        mean = sum(window) / Decimal(3)
        distances = [x - mean for x in window]
        ss = sum(d ** 2 for d in distances)
        sd = (ss / Decimal(3)).sqrt()
        return tuple(map(float, (sd, ss / Decimal(2),
                            sum(abs(d) for d in distances) / Decimal(3),
                            Decimal(4) * sd / mean)))


def _higher_source(version):
    expressions = ", ".join(f"{expr}[1]" for expr in KERNELS)
    requests = []
    for suffix, gaps in (("f", "off"), ("p", "on")):
        names = ", ".join(f"{name}{suffix}" for name in NAMES)
        requests.append(f'[{names}] = request.security("{PEER}", "15", [{expressions}], '
                        f'gaps=barmerge.gaps_{gaps}, lookahead=barmerge.lookahead_on)')
        requests.extend(f"plot({name}{suffix})" for name in NAMES)
    return f'//@version={version}\nindicator("Confirmed dispersion")\n' + "\n".join(requests)


def _lower_source(version):
    expressions = ", ".join((*KERNELS, "time_close"))
    names = (*NAMES, "closes")
    body = [f'//@version={version}', 'indicator("Sealed intrabar dispersion")',
            f'[{", ".join(names)}] = request.security_lower_tf("{PEER}", "5", [{expressions}])']
    body.extend(f"plot(array.size({name}))" for name in names)
    for pos in range(3):
        body.extend(f"plot(array.size({name}) > {pos} ? array.get({name}, {pos}) : na)"
                    for name in names)
    body.append(f'plot(close == {BAD_CLOSE} ? "invalid plotted value" : 0)')
    return "\n".join(body)


def _runtime(version, *, lower, provider):
    return PineRuntime(_lower_source(version) if lower else _higher_source(version),
                       chart_symbol=SOURCE, chart_timeframe="15" if lower else "5",
                       feeds={(PEER, "5" if lower else "15"): provider})


def _values(frame):
    return tuple(value for _, value in frame.plots)


def _higher_expected(provider, chart):
    index = bisect_right([bar.time_close for bar in provider], chart.time) - 1
    values = _series(provider, index)
    return (*values, *(values if chart.time % FIFTEEN == 0 else NA))


def _lower_expected(provider, chart, asof):
    rows = [i for i, bar in enumerate(provider)
            if chart.time <= bar.time and bar.time_close <= asof]
    result = [len(rows)] * 5
    for j in range(3):
        if j >= len(rows):
            result.extend([None] * 5)
        else:
            i = rows[j]
            result.extend((*_series(provider, i), provider[i].time_close))
    return (*result, 0)


def _live(engine, candle, provider, stride, asof, *, confirmed=False):
    # A poisoned active print must never enter a calculation for sealed rows.
    active = {FeedIdentity(PEER, stride): _closed(row.time, stride, 9_000_000)
              for row in provider if row.time <= asof < row.time_close}
    return engine.step(candle, mode="realtime", confirmed=confirmed,
                       request_context=RequestContext("realtime"),
                       request_observation=RequestObservation(asof, active))


def _receipt(path, checksum, expected_interval):
    data = Path(path).read_bytes()
    if hashlib.sha256(data).hexdigest() != checksum:
        raise ValueError("Unrecognized public fixture SHA-256")
    entry = json.loads(data)
    if (entry.get("provider"), entry.get("interval")) != ("Binance Spot", expected_interval):
        raise ValueError("Unexpected provider and interval")
    stride = FIVE if expected_interval == "5m" else FIFTEEN
    def extract(symbol):
        source = entry["series"][symbol]
        if len(source) != 80:
            raise ValueError("Unexpected fixture length")
        result = []
        for i, row in enumerate(source):
            if len(row) != 7 or row[0] != entry["startUtcMs"] + i * stride or                     row[0] % stride or row[1] != row[0] + stride:
                raise ValueError("Unverified UTC grid")
            o, h, low, c, v = (Decimal(value) for value in row[2:])
            if not all(value.is_finite() for value in (o, h, low, c, v)) or not (
                    0 < low <= min(o, c) <= max(o, c) <= h and v >= 0):
                raise ValueError("Invalid public candle")
            result.append(Bar(row[0], row[1], *map(float, (o, h, low, c, v))))
        if result[-1].time_close != entry["endUtcMs"]:
            raise ValueError("Unverified fixture cutoff")
        return tuple(result)
    return extract("BTCUSDT"), extract("ETHUSDT")


class RequestedDispersionTests(unittest.TestCase):
    def verify_values(self, frame, expected):
        actual = _values(frame)
        self.assertEqual(len(actual), len(expected))
        for i, (a, e) in enumerate(zip(actual, expected)):
            if e is None:
                self.assertIsNone(a, i)
            elif isinstance(e, int):
                self.assertEqual(a, e, i)
            else:
                self.assertTrue(isclose(a, e, rel_tol=4e-12, abs_tol=3e-13),
                                f"field {i}: {a!r} != Decimal oracle {e!r}")

    def _verify_higher(self, version, chart, provider):
        historical = _runtime(version, lower=False, provider=provider)
        realtime = _runtime(version, lower=False, provider=provider)
        for candle in chart:
            with self.subTest(version=version, chart_utc=candle.time):
                expected = _higher_expected(provider, candle)
                self.verify_values(historical.step(candle), expected)
                self.verify_values(
                    _live(realtime, candle, provider, FIFTEEN, candle.time + 1),
                    expected)
                self.verify_values(
                    _live(realtime, candle, provider, FIFTEEN, candle.time_close, confirmed=True),
                    expected)
                eligible = sum(bar.time_close <= candle.time for bar in provider)
                self.assertTrue(all(child.count == eligible
                                    for child, _ in realtime.remote_contexts.values()))

    def _verify_lower(self, version, chart, provider):
        historical = _runtime(version, lower=True, provider=provider)
        realtime = _runtime(version, lower=True, provider=provider)
        for candle in chart:
            with self.subTest(version=version, chart_utc=candle.time):
                self.verify_values(historical.step(candle),
                                   _lower_expected(provider, candle, candle.time_close))
                for asof in (candle.time, candle.time + FIVE, candle.time + 2 * FIVE - 1,
                             candle.time + 2 * FIVE, candle.time_close):
                    self.verify_values(_live(realtime, candle, provider, FIVE, asof,
                                             confirmed=asof == candle.time_close),
                                       _lower_expected(provider, candle, asof))
                    eligible = sum(bar.time_close <= asof for bar in provider)
                    self.assertTrue(all(child.count == eligible
                                        for child, _ in realtime.remote_contexts.values()))

    def test_confirmed_higher_gaps_off_and_on_both_pine_versions(self):
        chart, _, _, provider = _cases()
        for version in (5, 6):
            self._verify_higher(version, chart, provider)

    def test_v5_v6_lower_array_alignment_warmup_and_realtime_cutoffs(self):
        _, chart, provider, _ = _cases()
        for version in (5, 6):
            self._verify_lower(version, chart, provider)

    def test_lower_failure_rollback_and_durable_replay_for_both_versions(self):
        _, chart, provider, _ = _cases()
        for version in (5, 6):
            def fresh():
                return _runtime(version, lower=True, provider=provider)
            run, clean = fresh(), fresh()
            for candle in chart[:3]:
                end = candle.time_close
                self.assertEqual(_live(run, candle, provider, FIVE, end, confirmed=True),
                                 _live(clean, candle, provider, FIVE, end, confirmed=True))
            probe = chart[3]
            asof = probe.time + 2 * FIVE
            expected = _live(clean, probe, provider, FIVE, asof)
            poisoned = _closed(probe.time, FIFTEEN, BAD_CLOSE)
            with self.assertRaisesRegex(PineError, "plot|numeric"):
                _live(run, poisoned, provider, FIVE, asof)
            self.assertEqual(_live(run, probe, provider, FIVE, asof), expected)
            self.assertEqual(
                _live(run, probe, provider, FIVE, probe.time_close, confirmed=True),
                _live(clean, probe, provider, FIVE, probe.time_close, confirmed=True))

            def replay_step(engine, candle):
                engine.chart_meta["chart.right_visible_bar_time"] = candle.time
                return engine.step(candle, mode="replay")

            replay = fresh()
            for candle in chart[:4]:
                last = replay_step(replay, candle)
            payload = capture(4, (("dispersion", replay),),
                              (("dispersion", last, None),))
            resumed = fresh()
            restore(payload, 4, (("dispersion", resumed),), chart[3])
            for candle in chart[4:]:
                forward = replay_step(resumed, candle)
                self.assertEqual(forward, replay_step(replay, candle))
                self.verify_values(forward, _lower_expected(provider, candle, candle.time_close))

    def test_higher_failure_rollback_keeps_confirmed_child_and_durable_replay(self):
        chart, _, _, provider = _cases()
        for version in (5, 6):
            def make():
                source = (_higher_source(version) +
                          f'\nplot(close == {BAD_CLOSE} ? "invalid plotted value" : 0)')
                return PineRuntime(source, chart_symbol=SOURCE, chart_timeframe="5",
                                   feeds={(PEER, "15"): provider})
            def replay_step(engine, candle):
                engine.chart_meta["chart.right_visible_bar_time"] = candle.time
                return engine.step(candle, mode="replay")
            run, clean, replay = make(), make(), make()
            for candle in chart[:9]:
                end = candle.time_close
                self.assertEqual(_live(run, candle, provider, FIFTEEN, end, confirmed=True),
                                 _live(clean, candle, provider, FIFTEEN, end, confirmed=True))
                last = replay_step(replay, candle)
            # The next 5m primary bar opens exactly on a 15m edge. The third
            # sealed remote bar is eligible but the active next bar is not.
            probe = chart[9]
            asof = probe.time + 1
            poisoned = _closed(probe.time, FIVE, BAD_CLOSE)
            with self.assertRaisesRegex(PineError, "plot|numeric"):
                _live(run, poisoned, provider, FIFTEEN, asof)
            self.assertEqual(_live(run, probe, provider, FIFTEEN, asof),
                             _live(clean, probe, provider, FIFTEEN, asof))
            payload = capture(9, (("dispersion", replay),),
                              (("dispersion", last, None),))
            resumed = make()
            restore(payload, 9, (("dispersion", resumed),), chart[8])
            for candle in chart[9:]:
                forward = replay_step(resumed, candle)
                self.assertEqual(forward, replay_step(replay, candle))
                self.verify_values(forward, (*_higher_expected(provider, candle), 0))

    def test_unoffset_lookahead_stays_rejected_for_every_kernel(self):
        chart, _, _, provider = _cases()
        for version in (5, 6):
            for kernel in KERNELS:
                source = (f'//@version={version}\nindicator("Reject developing dispersion")\n'
                          f'plot(request.security("{PEER}", "15", {kernel}, '
                          'lookahead=barmerge.lookahead_on))')
                engine = PineRuntime(source, chart_symbol=SOURCE, chart_timeframe="5",
                                     feeds={(PEER, "15"): provider})
                with self.subTest(version=version, kernel=kernel):
                    with self.assertRaisesRegex(PineError, "future data|offset"):
                        engine.step(chart[0])
                    with self.assertRaisesRegex(PineError, "unoffset|positive confirmed offset"):
                        _live(engine, chart[0], provider, FIFTEEN, chart[0].time + 1)

    def test_actual_held_public_binance_fixture(self):
        path5 = os.environ.get("TRADELAB_DISPERSION_REQUEST_PUBLIC_5M")
        path15 = os.environ.get("TRADELAB_DISPERSION_REQUEST_PUBLIC_15M")
        if not path5 and not path15:
            self.skipTest("Already-held public Binance paired receipts not supplied")
        self.assertTrue(path5 and path15, "Both public artifacts are required")
        chart5, source5 = _receipt(path5, SHA_5, "5m")
        chart15, source15 = _receipt(path15, SHA_15, "15m")
        # Warm up the 5m lower kernels on actual earlier sealed rows; restrict
        # the chart to complete available 15m intervals inside both archives.
        lower_chart = tuple(bar for bar in chart15
                            if chart5[0].time <= bar.time and bar.time_close <= chart5[-1].time_close)
        self.assertEqual(len(lower_chart), 26)
        for version in (5, 6):
            self._verify_higher(version, chart5, source15)
            self._verify_lower(version, lower_chart, source5)


if __name__ == "__main__":
    unittest.main()
