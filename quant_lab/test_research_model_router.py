import concurrent.futures
import json
from pathlib import Path
import subprocess
import sys
import unittest

from research_model_router import (
    Hypothesis, Provider, ResearchRequest, TokenBudget, TransientProviderError,
    offline_baseline, route_hypothesis,
)


class RouterTests(unittest.TestCase):
    def setUp(self):
        self.request = ResearchRequest(100, ("ema", "close"))

    def route(self, providers, budget, **kw):
        return route_hypothesis(self.request, providers, budget, timeout_seconds=2, **kw)

    def test_real_offline_baseline_after_unavailable_adapter(self):
        def unavailable(request, cap, timeout):
            self.assertEqual((request, cap), (self.request, 32))
            self.assertGreater(timeout, 0)
            raise TransientProviderError("sensitive reason")
        budget = TokenBudget(140)
        result = self.route((Provider("first", 80, 32, unavailable),
                             Provider("offline", 60, 32, offline_baseline)), budget)
        self.assertEqual(result.hypothesis, Hypothesis("trend", "ema", 20))
        self.assertEqual(result.status, "unvalidated_suggestion")
        self.assertEqual([a.outcome for a in result.attempts], ["unavailable", "suggestion"])
        self.assertEqual(budget.remaining, 0)
        self.assertNotIn("sensitive", repr(result))

    def test_invalid_outputs_not_accepted_or_refunded(self):
        invalid = (
            b'{"family":"trend","feature":"ema","window":2,"override":true}',
            b'{"family":"trend","feature":"ema","window":2,"window":3}',
            b'{"family":"trend","feature":"ema","window":true}',
            b'{"family":"trend","feature":"ema","window":NaN}',
            b'{"family":"trend","feature":"volume","window":2}',
            b'{"family":"trend","feature":"ema","window":101}',
            b'{"family":"trend","feature":"ema","window":2}' + b" " * 4096,
            b"\xff",
        )
        for body in invalid:
            with self.subTest(body=body[:80]):
                budget = TokenBudget(20)
                p = Provider("test", 20, 10, lambda *_: body)
                result = self.route((p,), budget)
                self.assertIsNone(result.hypothesis)
                self.assertEqual(result.attempts[0].outcome, "invalid_output")
                self.assertEqual(budget.remaining, 0)

    def test_late_response_and_adapter_fault_prevent_fallback(self):
        called = []
        now = [10]
        def late(*_):
            now[0] = 12
            return b'{"family":"trend","feature":"ema","window":2}'
        def fault(*_):
            raise ValueError("unexpected internal diagnostic")
        fallback = Provider("fallback", 70, 32, lambda *_: called.append(True))
        for adapter, status in ((late, "deadline"), (fault, "adapter_fault")):
            now[0] = 10
            budget = TokenBudget(140)
            result = self.route((Provider("first", 70, 32, adapter), fallback),
                                budget, clock=lambda: now[0])
            self.assertEqual(result.status, status)
            self.assertIsNone(result.hypothesis)
            self.assertEqual(budget.remaining, 70)
        self.assertEqual(called, [])

    def test_budget_shared_concurrently(self):
        budget = TokenBudget(640)
        providers = (Provider("offline", 64, 32, offline_baseline),)
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as executor:
            results = list(executor.map(lambda _: self.route(providers, budget), range(40)))
        self.assertEqual(sum(r.hypothesis is not None for r in results), 10)
        self.assertEqual(sum(r.status == "budget_exhausted" for r in results), 30)
        self.assertEqual(budget.remaining, 0)

    def test_configuration_rejected_before_first_provider_call(self):
        called = []
        p = Provider("duplicate", 50, 32, lambda *_: called.append(True))
        budget = TokenBudget(100)
        with self.assertRaises(ValueError):
            self.route((p, p), budget)
        with self.assertRaises(ValueError):
            ResearchRequest(100, ("ema", "instructions"))
        self.assertFalse(called)
        self.assertEqual(budget.remaining, 100)

    def test_owner_cli_reports_offline_not_ai(self):
        py = Path(__file__).with_name("research_model_router.py")
        base = [sys.executable, str(py), "--observations", "80", "--feature", "close"]
        for tokens, code in ((64, 0), (63, 2)):
            run = subprocess.run([*base, "--token-budget", str(tokens)],
                                 capture_output=True, check=False)
            self.assertEqual(run.returncode, code, run.stderr)
            info = json.loads(run.stdout)
            self.assertEqual(info["mode"], "deterministic_offline_no_model")
            self.assertEqual(info["hypothesis"] is not None, code == 0)

if __name__ == "__main__":
    unittest.main()
