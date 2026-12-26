from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import tempfile
from unittest import TestCase, mock

import binance_public as b

UTC = timezone.utc
START = datetime(2025, 1, 1, tzinfo=UTC)
NOW = START + timedelta(days=7)


def good_call(resource, query):
    if resource == "time":
        return {"serverTime": b._epoch_ms(NOW)}
    if resource == "exchangeInfo":
        return {"symbols": [{"symbol": "BTCUSDT", "baseAsset": "BTC",
                              "quoteAsset": "USDT", "status": "TRADING",
                              "isSpotTradingAllowed": True}]}
    if resource != "klines":
        raise AssertionError("unexpected request")
    start = query["startTime"]
    n = query["limit"]
    return [
        [start + 60_000 * i, "10.000", "12.000", "8.000", "11.000", "9.000",
         start + 60_000 * (i + 1) - 1, "100.000", 1, "8.000", "88.000", "0"]
        for i in range(n)
    ]


class BinancePublicTests(TestCase):
    def test_paginated_exact_window_and_immutable_audit(self):
        ctr = mock.Mock(side_effect=good_call)
        raw, meta = b._acquire(ctr, "btc/usdt", "1m", START,
                               START + timedelta(minutes=1030), NOW)
        self.assertEqual(meta["symbol"], "BTCUSDT")
        self.assertEqual(meta["source_uri"], f"{b.HOST}/klines")
        self.assertIn(b"10.000", raw)
        self.assertEqual([call.args[1]["limit"] for call in ctr.call_args_list[2:]],
                         [1000, 30])
        with tempfile.TemporaryDirectory() as t:
            dest = Path(t) / "snapshot"
            shot = b._publish(raw, meta, dest)
            self.assertEqual(len(shot.dataset.bars), 1030)
            self.assertEqual(shot.dataset.bars[-1].close_time,
                             START + timedelta(minutes=1030))
            self.assertEqual(json.loads(shot.manifest_path.read_text())["sha256"],
                             shot.dataset.receipt["sha256"])
            self.assertEqual(shot.csv_path.read_bytes(), raw)
            with self.assertRaises(FileExistsError):
                b._publish(raw, meta, dest)

    def test_reject_future_by_provider_even_with_ahead_local_clock(self):
        def response(resource, query):
            return {"serverTime": b._epoch_ms(START)} if resource == "time" else good_call(resource, query)
        with self.assertRaisesRegex(ValueError, "Binance clock"):
            b._acquire(response, "BTCUSDT", "1m", START, START + timedelta(minutes=2), NOW)

    def test_reject_short_page_and_duplicates(self):
        for mutation in (lambda rows: rows[:-1], lambda rows: [rows[0], rows[0]]):
            def response(resource, query):
                rows = good_call(resource, query)
                return mutation(rows) if resource == "klines" else rows
            with self.assertRaises(ValueError):
                b._acquire(response, "BTCUSDT", "1m", START,
                           START + timedelta(minutes=2), NOW)

    def test_reject_derivative_alias_wrong_split_and_calendar_frame(self):
        for symbol, frame in (("BTC/USDT:USDT", "1m"), ("BT/CUSDT", "1m"),
                              ("BTCUSDT", "1M"), ("BTCUSDT", "2m")):
            with self.assertRaises(ValueError):
                b._acquire(good_call, symbol, frame, START,
                           START + timedelta(minutes=2), NOW)

    def test_source_down_never_publishes(self):
        failure = mock.Mock(side_effect=b.PublicDataUnavailable("offline"))
        with tempfile.TemporaryDirectory() as t, mock.patch.object(b, "_transport",
                                                                  return_value=failure):
            dest = Path(t) / "snapshot"
            with self.assertRaises(b.PublicDataUnavailable):
                b.fetch_snapshot("BTCUSDT", "1m", START, START + timedelta(minutes=2), dest)
            self.assertFalse(dest.exists())

    def test_invalid_ohlc_never_publishes(self):
        def response(resource, query):
            got = good_call(resource, query)
            if resource == "klines":
                got[0][2] = "4.000"
            return got
        raw, meta = b._acquire(response, "BTCUSDT", "1m", START,
                               START + timedelta(minutes=2), NOW)
        with tempfile.TemporaryDirectory() as t:
            dest = Path(t) / "snapshot"
            with self.assertRaisesRegex(ValueError, "OHLC"):
                b._publish(raw, meta, dest)
            self.assertFalse(dest.exists())

    def test_optional_accelerator_blocks_before_exchange_construction(self):
        import sys
        with mock.patch.dict(sys.modules, {"orjson": object()}):
            with self.assertRaisesRegex(RuntimeError, "isolated CCXT"):
                b._transport(1000)
        with mock.patch("importlib.util.find_spec", return_value=object()):
            with self.assertRaisesRegex(RuntimeError, "isolated CCXT"):
                b._transport(1000)

    def test_pinned_ccxt_actual_http_boundary_no_keys(self):
        from importlib.util import find_spec
        from urllib.parse import parse_qs, urlsplit
        if find_spec("ccxt") is None:
            self.skipTest("install optional requirements-binance.txt to exercise CCXT")
        import requests

        seen = []

        def send(_session, request, **kwargs):
            url = urlsplit(request.url)
            query = {k: v[0] for k, v in parse_qs(url.query).items()}
            self.assertEqual(request.method, "GET")
            self.assertEqual((url.scheme, url.netloc), ("https", "data-api.binance.vision"))
            self.assertNotIn("signature", query)
            self.assertFalse(any(k.lower() in ("authorization", "x-mbx-apikey") for k in request.headers))
            name = url.path.rsplit("/", 1)[-1]
            seen.append(name)
            if name == "klines":
                self.assertEqual(query["timeZone"], "0")
                self.assertEqual(query["symbol"], "BTCUSDT")
                query = {"startTime": int(query["startTime"]), "limit": int(query["limit"])}
            response = requests.Response()
            response.status_code = 200
            response.headers["Content-Type"] = "application/json"
            response.url, response.request = request.url, request
            response._content = json.dumps(good_call(name, query)).encode()
            return response

        with tempfile.TemporaryDirectory() as t, mock.patch.object(requests.Session, "send", send):
            shot = b.fetch_snapshot("BTC/USDT", "1m", START, START + timedelta(minutes=2),
                                    Path(t) / "out", timeout_ms=1000)
        self.assertEqual(seen, ["time", "exchangeInfo", "klines"])
        self.assertEqual(shot.dataset.receipt["bar_count"], 2)

    def test_transport_retries_only_safe_failures(self):
        from importlib.util import find_spec
        if find_spec("ccxt") is None:
            self.skipTest("optional CCXT not installed")
        import ccxt

        # Socket failure retried with backoff on the same validated route.
        fake = mock.MagicMock()
        fake.urls = {"api": {"public": "original"}}
        fake.publicGetTime.side_effect = [ccxt.NetworkError("offline"),
                                          {"serverTime": 1}]
        with mock.patch.object(ccxt, "binance", return_value=fake), mock.patch.object(b.time, "sleep") as sleep:
            call = b._transport(1000)
            self.assertEqual(call("time", {}), {"serverTime": 1})
            sleep.assert_called_once_with(1)
            self.assertFalse(fake.session.trust_env)
            self.assertEqual(fake.session.max_redirects, 0)

        # Without a valid Retry-After there is no early retry of a throttled IP.
        fake.publicGetTime.reset_mock(side_effect=True)
        fake.publicGetTime.side_effect = ccxt.RateLimitExceeded("busy")
        with mock.patch.object(ccxt, "binance", return_value=fake), mock.patch.object(b.time, "sleep") as sleep:
            with self.assertRaises(b.PublicDataUnavailable):
                b._transport(1000)("time", {})
            self.assertEqual(fake.publicGetTime.call_count, 1)
            sleep.assert_not_called()
