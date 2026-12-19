"""Deterministic contracts and optional real CCXT HTTP boundary (no live dependency)."""
from contextlib import redirect_stderr, redirect_stdout
from importlib.util import find_spec
from io import StringIO
import json
from unittest import TestCase, mock
from urllib.parse import parse_qs, urlsplit

import binance_public
import ccxt_public_market as market

NOW = 1_800_000_000_000


def instrument(code="BTCUSDT", base="BTC", quote="USDT", **extra):
    return {"symbol": code, "baseAsset": base, "quoteAsset": quote,
            "status": "TRADING", "isSpotTradingAllowed": True, **extra}


def occupied(**extra):
    return {"symbol": "BTCUSDT", "lastPrice": "109.0", "bidPrice": "108.00000001",
            "askPrice": "108.00000003", "volume": "11.500", "quoteVolume": "9999.999",
            "priceChangePercent": "-0.120", "openTime": NOW - 86_400_000,
            "closeTime": NOW - 100, "count": 81, **extra}


def transport(endpoint, params):
    if endpoint == "exchangeInfo":
        if params.get("symbol"):
            return {"symbols": [instrument()]}
        return {"symbols": [
            instrument("BTCEUR", "BTC", "EUR"),
            instrument("ETHUSDT", "ETH", "USDT"),
            instrument("WBTCUSDT", "WBTC", "USDT"),
            instrument("WTRY", "W", "TRY"),
            instrument("币安人生USDT", "币安人生", "USDT"),
            instrument(),
            {**instrument("BCHUSDT", "BCH", "USDT"), "status": "BREAK"},
            {**instrument("BTCFOO", "BTC", "FOO"), "isSpotTradingAllowed": False},
        ]}
    if endpoint == "ticker24hr" and params == {"symbol": "BTCUSDT", "type": "FULL"}:
        return occupied()
    raise AssertionError(f"Unexpected source route: {endpoint}, {params}")


class CcxtMarketTests(TestCase):
    def setUp(self):
        self.clock = mock.patch.object(market.time, "time_ns", return_value=NOW * 1_000_000)
        self.clock.start()
        self.addCleanup(self.clock.stop)

    def adapter(self, call=transport):
        with mock.patch.object(binance_public, "_transport", return_value=call):
            return market.BinanceSpotPublicAdapter(timeout_ms=1000)

    def test_discovery_only_active_spot_and_scoped_count(self):
        api = self.adapter()
        results = api.discover("btc", quote_asset="usdt", limit=1)
        self.assertEqual(results["active_count"], 5)
        self.assertEqual(results["unsupported_identity_count"], 1)
        self.assertEqual(results["matched_count"], 2)
        self.assertIn({"asset": "TRY", "market_count": 1}, results["quote_categories"])
        self.assertEqual(api.discover("W/TRY")["markets"][0]["symbol"], "WTRY")
        self.assertEqual(results["markets"], [{
            "base": "BTC", "pair": "BTC/USDT", "quote": "USDT", "symbol": "BTCUSDT",
            "venue": "binance", "market_type": "spot",
        }])
        self.assertEqual(api.discover("btc/eur")["markets"][0]["symbol"], "BTCEUR")
        self.assertEqual(api.discover("BCHUSDT")["matched_count"], 0)
        with self.assertRaises(ValueError):
            api.discover(limit=True)

    def test_quote_exact_decimal_and_provenance(self):
        call = mock.Mock(side_effect=transport)
        data = self.adapter(call).quote(" btc/usdt ")
        self.assertEqual(call.call_args_list, [
            mock.call("exchangeInfo", {"symbol": "BTCUSDT", "showPermissionSets": "false"}),
            mock.call("ticker24hr", {"symbol": "BTCUSDT", "type": "FULL"}),
        ])
        self.assertEqual(data["market"]["pair"], "BTC/USDT")
        self.assertEqual(data["source"], f"{binance_public.HOST}/ticker/24hr")
        self.assertEqual(data["status"], "snapshot")
        self.assertEqual(data["observed_at_ms"], NOW)
        self.assertEqual(data["window_close_ms"], NOW-100)
        self.assertEqual(data["last_price"], "109.0")
        self.assertEqual(data["bid_price"], "108.00000001")
        self.assertEqual(data["ask_price"], "108.00000003")
        self.assertEqual(data["spread_quote"], "0.00000002")
        self.assertEqual(data["base_volume_24h"], "11.500")
        self.assertEqual(data["quote_volume_24h"], "9999.999")
        self.assertEqual(data["change_percent_24h"], "-0.120")

    def test_stale_or_empty_book_is_not_synthesized(self):
        pair = market.SpotMarket("BTCUSDT", "BTC", "USDT")
        q = market._quote(occupied(bidPrice="0", closeTime=NOW - 180_000), pair, NOW)
        self.assertEqual(q["status"], "stale")
        self.assertEqual(q["quality_flags"], ["stale_rolling_window", "incomplete_book"])
        self.assertIsNone(q["spread_quote"])
        self.assertIsNone(q["bid_price"])
        crossed = market._quote(occupied(bidPrice="110"), pair, NOW)
        self.assertIsNone(crossed["spread_quote"])
        self.assertIn("book_crossed", crossed["quality_flags"])
        empty = market._quote(occupied(count=0, lastPrice="0", volume="0", quoteVolume="0"), pair, NOW)
        self.assertEqual(empty["status"], "no_trades")
        self.assertIsNone(empty["last_price"])
        self.assertIsNone(empty["change_percent_24h"])

    def test_reject_wrong_identity_venue_or_bad_source_values(self):
        pair = market.SpotMarket("BTCUSDT", "BTC", "USDT")
        for poison in [{"symbol": "ETHUSDT"}, {"lastPrice": "NaN"}, {"count": False},
                       {"volume": "-1"}, {"quoteVolume": 500}, {"closeTime": NOW + 30_001},
                       {"lastPrice": "1e99999"}]:
            with self.subTest(poison=poison), self.assertRaises(ValueError):
                market._quote(occupied(**poison), pair, NOW)
        with self.assertRaisesRegex(ValueError, "ambiguous"):
            market._markets({"symbols": [instrument(), instrument()]})
        call = mock.Mock(side_effect=transport)
        for symbol in ("BTC/USDT:USDT", "BT/CUSDT", "BТCUSDT"):
            with self.assertRaises(ValueError):
                self.adapter(call).quote(symbol)
        self.assertNotIn("ticker24hr", [x.args[0] for x in call.call_args_list])

    def test_cli_no_output_for_connection_failure_or_unadmitted_venue(self):
        out, err = StringIO(), StringIO()
        failed = mock.Mock(side_effect=binance_public.PublicDataUnavailable("source timeout"))
        with mock.patch.object(binance_public, "_transport", return_value=failed), redirect_stderr(err), redirect_stdout(out):
            with self.assertRaises(SystemExit) as e:
                market.main(["quote", "BTCUSDT"])
            self.assertEqual(e.exception.code, 2)
            with self.assertRaises(SystemExit) as e:
                market.main(["--exchange", "kraken", "discover"])
            self.assertEqual(e.exception.code, 2)
            self.assertIn("source timeout", err.getvalue())
            self.assertEqual(out.getvalue(), "")

    def test_actual_pinned_ccxt_requests_only_public_get(self):
        if find_spec("ccxt") is None:
            self.skipTest("install optional requirements-binance.txt to exercise CCXT")
        import requests

        seen = []

        def send(session, request, **_):
            url = urlsplit(request.url)
            self.assertEqual((url.scheme, url.netloc, request.method),
                             ("https", "data-api.binance.vision", "GET"))
            self.assertIs(session.trust_env, False)
            self.assertEqual(session.max_redirects, 0)
            self.assertFalse({"authorization", "x-mbx-apikey"} & {k.lower() for k in request.headers})
            query = {key: value[0] for key, value in parse_qs(url.query).items()}
            self.assertFalse({"signature", "apiKey"} & query.keys())
            endpoint = "ticker24hr" if url.path == "/api/v3/ticker/24hr" else url.path.rsplit("/", 1)[-1]
            seen.append(endpoint)
            result = requests.Response()
            result.status_code = 200
            result.headers["Content-Type"] = "application/json"
            result.url, result.request = request.url, request
            result._content = json.dumps(transport(endpoint, query)).encode()
            return result

        with mock.patch.object(requests.Session, "send", send):
            api = market.BinanceSpotPublicAdapter(timeout_ms=1000)
            self.assertGreater(api.discover("BTC")["matched_count"], 0)
            self.assertEqual(api.quote("BTCUSDT")["status"], "snapshot")
        self.assertEqual(seen, ["exchangeInfo", "exchangeInfo", "ticker24hr"])
