import unittest
from unittest.mock import patch
from urllib.error import HTTPError

from public_intelligence import (_depth, _events, _parse, _perps, _request, capture,
                                 depth_is_fresh)


class PublicTests(unittest.TestCase):
    def test_requests_and_limits(self):
        for name in ("sign", "order", "withdraw", "https://example.com"):
            with self.assertRaises(ValueError):
                _request(name, None)
        for token in ("", "1&key=2", "-1", "123/456"):
            with self.assertRaises(ValueError):
                _request("outcome_depth", token)
        with patch("public_intelligence.build_opener") as opener:
            call = opener.return_value.open
            call.side_effect = HTTPError("https://example.org", 429, "", {}, None)
            with self.assertRaisesRegex(RuntimeError, "rate limited"):
                capture("events")
            call.assert_called_once()
            call.side_effect = TimeoutError
            with self.assertRaises(TimeoutError):
                capture("btc_depth")

    def test_outcome_identity_and_price(self):
        event = dict(active=True, closed=False, question="fixture", updatedAt="2026-01-01T00:00:00Z",
                     outcomes='["A","B"]', outcomePrices='["0.4","0.6"]', id="1",
                     volume="0", liquidity="20", clobTokenIds='["111","222"]')
        row = list(_events([event]))[0]
        self.assertEqual(row["outcomes"][1]["contract_price"], "0.6")
        for modified in (dict(closed=True), dict(outcomePrices='["2","0"]'),
                         dict(clobTokenIds='["111","111"]'), dict(outcomes='["A"]')):
            with self.assertRaises(ValueError):
                list(_events([{**event, **modified}]))
        with self.assertRaises(ValueError):
            _parse('{"market":1,"market":2}')

    def test_perpetual_alignment(self):
        context = dict(funding="-0.001", openInterest="10", markPx="25", dayNtlVlm="30")
        assets = dict(universe=[dict(name="X", isDelisted=True), dict(name="Y")])
        with self.assertRaises(ValueError):
            list(_perps([assets,[context]]))
        self.assertEqual(list(_perps([assets,[{},context]]))[0]["asset"],"Y")

    def test_book_depth_is_not_executable(self):
        payload = dict(coin="BTC", time=1000,
                       levels=[[dict(px="2",sz="1")],[dict(px="3",sz="2")]])
        row = _depth("btc_depth", payload, None)
        report = dict(rows=[row], received_ms=1100, query="btc_depth")
        self.assertTrue(depth_is_fresh(report, 1150))
        self.assertFalse(depth_is_fresh(report, 900))
        self.assertFalse(depth_is_fresh(report, 6001))
        payload["levels"].reverse()
        with self.assertRaises(ValueError):
            _depth("btc_depth", payload, None)
        with self.assertRaises(ValueError):
            _depth("outcome_depth", dict(asset_id="123"), "124")
