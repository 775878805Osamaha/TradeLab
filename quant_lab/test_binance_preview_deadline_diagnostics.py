"""Sanitized Preview probes without making network requests."""
from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
from urllib.parse import parse_qs, urlsplit
import unittest

from binance_preview_deadline_diagnostics import (
    BODY_LIMIT, HOST, SYMBOLS, _status, _url, deadline_budget, probe, trial,
)


_TRACE = b"""12:00:00.000000 * Host PRIVATE_PROXY_ADDR:8000 was resolved.
12:00:00.000010 *   Trying PRIVATE_PROXY_ADDR:8000...
12:00:00.001000 > CONNECT data-api.binance.vision:443 HTTP/1.1
12:00:07.101000 < HTTP/1.1 200 OK
12:00:07.103000 * TLSv1.3 (OUT), TLS handshake, Client hello (1):
12:00:07.109000 * SSL connection using SECRET_TLS_DIAGNOSTIC_VALUE
12:00:07.110000 > GET /api/v3/ticker/24hr?symbol=BTCUSDT HTTP/2
"""


def fixture(symbol, ms):
    return {"symbol": symbol, "lastPrice": "42.0", "closeTime": ms,
            "priceChangePercent": "-0.22"}


class PreviewDeadlineTests(unittest.TestCase):
    def test_one_fixed_host_budget_and_phase_attribution(self):
        def runner(args, **kwargs):
            self.assertEqual(args[args.index("--max-time") + 1], "8")
            self.assertEqual(args[args.index("--connect-timeout") + 1], "8")
            self.assertEqual(args[args.index("--max-filesize") + 1], str(BODY_LIMIT))
            self.assertNotIn("--location", args)
            self.assertNotIn("--retry", args)
            self.assertEqual(urlsplit(args[-1]).hostname, HOST)
            return subprocess.CompletedProcess(args, 28, b'{"response_code":0,"http_connect":200,'
                b'"time_connect":0.001,"time_appconnect":7.109,"time_total":8.001}', _TRACE)
        r = probe((SYMBOLS[0],), runner=runner)
        self.assertEqual(r["outcome"], "unverified_transport")
        self.assertEqual(r["transport"]["phase"], "after_tls_before_http_response")
        timings = r["transport"]["phase_durations_ms"]
        self.assertEqual(timings["proxy_connect_request_to_reply_ms"], 7100.0)
        self.assertEqual(timings["tls_client_hello_to_negotiated_ms"], 6.0)
        self.assertIsNone(timings["target_get_to_headers_ms"])
        for secret in ("PRIVATE_PROXY", "SECRET_TLS_DIAGNOSTIC_VALUE"):
            self.assertNotIn(secret, json.dumps(r))

    def test_fixed_pair_control_checks_envelope_and_freshness(self):
        u = _url(SYMBOLS)
        self.assertEqual(parse_qs(urlsplit(u).query), {"symbols": ['["BTCUSDT","ETHUSDT"]']})
        with self.assertRaises(ValueError):
            _url(("BTCUSDT", "BTCUSDT"))

        def runner(args, **kwargs):
            now = int(datetime.now(timezone.utc).timestamp() * 1000)
            Path(args[args.index("--output") + 1]).write_text(json.dumps(
                [fixture(s, now - 200) for s in reversed(SYMBOLS)]))
            return subprocess.CompletedProcess(args, 0,
                b'{"response_code":200,"http_connect":200,"time_total":7.431}', _TRACE)
        r = trial(batch=True, request=lambda symbols: probe(symbols, runner=runner))
        self.assertEqual(r["verified_symbols"], list(SYMBOLS))
        self.assertEqual(len(r["rows"]), 1)
        self.assertNotIn("lastPrice", json.dumps(r))

    def test_denial_and_explicit_wait_are_not_followed_by_control(self):
        for status, tunnel, retry in ((451, 200, b""), (0, 407, b""), (503, 200, b"30")):
            with self.subTest(status=status, tunnel=tunnel, retry=retry):
                calls = []
                def runner(args, **kwargs):
                    calls.append(args)
                    meta = json.dumps({"response_code": status, "http_connect": tunnel}).encode()
                    return subprocess.CompletedProcess(args, 0, meta + b"\n" + retry, b"")
                r = trial(batch=True, request=lambda symbols: probe(symbols, runner=runner))
                self.assertEqual(r["verified_symbols"], [])
                self.assertTrue(r["restriction_observed_stop"])
                self.assertEqual(len(calls), 1)

    def test_timeout_phase_and_redaction(self):
        from binance_attributed_research import project_curl

        timeout = b"12:00:08.001000 * Operation timed out after 8001 milliseconds PRIVATE_SECRET\n"
        completed_tunnel = project_curl(28, b"{}", _TRACE + timeout)
        self.assertNotIn("PRIVATE_SECRET", json.dumps(completed_tunnel))
        budget = deadline_budget(completed_tunnel)
        self.assertTrue(budget["connect_reply_over_5s_observed"])
        self.assertEqual(budget["right_censored_wait"], {
            "phase": "target_headers", "observed_wait_lower_bound_ms": 891.0,
        })
        no_reply = project_curl(28, b"{}", b"\n".join(_TRACE.splitlines()[:3]) + b"\n" + timeout)
        budget = deadline_budget(no_reply)
        self.assertFalse(budget["connect_reply_over_5s_observed"])
        self.assertEqual(budget["right_censored_wait"], {
            "phase": "connect_reply", "observed_wait_lower_bound_ms": 8000.0,
        })
        self.assertIsNone(deadline_budget(project_curl(28, b"{}", _TRACE)))

    def test_five_second_target_does_not_mistake_missing_body_for_recovery(self):
        from binance_preview_deadline_diagnostics import recovery_target_evidence
        for total, score in ((4999, "fresh_under_target"), (5000, "fresh_over_target"),
                             (float("nan"), "unverified"), (False, "unverified")):
            receipt = recovery_target_evidence("verified_fresh",
                {"timing_ms": {"time_total": total}}, None)
            self.assertEqual(receipt["score"], score)
        row = {"phase_durations_ms": {"proxy_connect_request_to_reply_ms": 7758.123}}
        self.assertEqual(recovery_target_evidence("unverified_transport", row, None)["score"],
                         "connect_consumed_target")
        for phase, score in (("target_headers", "unverified"), ("connect_reply", "connect_consumed_target")):
            budget = {"right_censored_wait": {"phase": phase, "observed_wait_lower_bound_ms": 6000}}
            self.assertEqual(recovery_target_evidence("unverified_transport", {}, budget)["score"], score)
        self.assertEqual(recovery_target_evidence("restriction_observed_stop", row, None)["score"],
                         "restriction_stop")

    def test_price_authority_and_limits_reject_bad_values(self):
        now = 1760000000000
        rows = [fixture(s, now) for s in SYMBOLS]
        cases = [([rows[0]], "envelope_mismatch"), ([rows[0], rows[0]], "envelope_mismatch"),
                 ([rows[0], rows[1] | {"lastPrice": True}], "invalid_stats"),
                 ([rows[0], rows[1] | {"lastPrice": "Infinity"}], "invalid_stats"),
                 ([rows[0], rows[1] | {"closeTime": now + 5_001}], "stale_or_future"),
                 ([rows[0], rows[1] | {"closeTime": now - 90_001}], "stale_or_future")]
        for body, outcome in cases:
            self.assertEqual(_status(json.dumps(body).encode(), SYMBOLS, now)[0], outcome)
        self.assertEqual(_status(b'{"symbol":"BTCUSDT","symbol":"ETHUSDT"}',
                                 (SYMBOLS[0],), now)[0], "invalid_stats")
        self.assertEqual(_status(b" " * (BODY_LIMIT + 1), SYMBOLS, now)[0], "oversize")


if __name__ == "__main__":
    unittest.main()
