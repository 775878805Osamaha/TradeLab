"""Loopback HTTP and offline adapter contracts, never paid vendor calls."""
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import threading
import sqlite3
from contextlib import closing
import unittest
from unittest.mock import patch

import research_model_adapters as adapters
from research_host_budget import WorkerBudget
from research_model_router import ResearchRequest, TokenBudget, route_hypothesis


_REQUEST = ResearchRequest(80, ("close", "ema"))
_HYPOTHESIS = '{"family":"trend","feature":"ema","window":14}'


def provider(kind, **kwargs):
    return adapters.build_model_provider(kind, "research-example:1", reservation_tokens=200,
                                         max_output_tokens=50, **kwargs)


class AdaptersTest(unittest.TestCase):
    def test_roles_require_explicit_remote_opt_in_and_fixed_endpoints(self):
        for kind, endpoint in adapters._ENDPOINTS.items():
            if kind == "ollama":
                continue
            with self.subTest(kind=kind):
                self.assertEqual(adapters.configured_provider_status(
                    kind, "research-example:1", env={endpoint.secret_name: "synthetic"}),
                    "remote_disabled")
                with self.assertRaisesRegex(ValueError, "not authorized"):
                    provider(kind, env={endpoint.secret_name: "synthetic"})
                with patch.object(adapters, "_send") as send:
                    result = route_hypothesis(_REQUEST, (provider(
                        kind, authorized_remote=True, env={}),), TokenBudget(200),
                        timeout_seconds=1)
                    self.assertEqual(result.attempts[0].outcome, "unavailable")
                    send.assert_not_called()
        with self.assertRaises(ValueError):
            provider("https://invalid.example")
        self.assertEqual(adapters.configured_provider_status("ollama", "model:small"),
                         "local_unverified")

    def test_vendor_wire_contracts_and_invalid_action_outputs(self):
        for kind, endpoint in adapters._ENDPOINTS.items():
            if kind == "ollama":
                continue
            wire = ({"content": [{"type": "text", "text": _HYPOTHESIS}],
                     "stop_reason": "end_turn"} if kind == "claude" else
                    {"choices": [{"finish_reason": "stop",
                                  "message": {"content": _HYPOTHESIS}}]})
            with self.subTest(kind=kind), patch.object(adapters, "_send", return_value=wire) as send:
                target = provider(kind, authorized_remote=True, env={
                    endpoint.secret_name: "synthetic"})
                status = adapters.configured_provider_status(
                    kind, "research-example:1", authorized_remote=True,
                    env={endpoint.secret_name: "synthetic"})
                self.assertEqual(status, "configured_unverified")
                self.assertEqual(target.request(_REQUEST, 50, 1), _HYPOTHESIS.encode())
                _, headers, payload, _ = send.call_args.args
                self.assertEqual(headers.get("x-api-key") if kind == "claude"
                                 else headers.get("Authorization"),
                                 "synthetic" if kind == "claude" else "Bearer synthetic")
                self.assertEqual(set(payload), {"model", "messages", (
                    "max_completion_tokens" if endpoint.wire == "openai" else "max_tokens")})
                self.assertNotIn("synthetic", str(payload))
                self.assertIn("close, ema", payload["messages"][0]["content"])
        with patch.object(adapters, "_send", return_value={"choices": [{
                "finish_reason": "stop", "message": {"content": _HYPOTHESIS,
                                                      "tool_calls": [{"id": "no"}]}}]}):
            result = route_hypothesis(_REQUEST, (provider(
                "openai", authorized_remote=True, env={"OPENAI_API_KEY": "synthetic"}),),
                TokenBudget(200), timeout_seconds=1)
            self.assertEqual(result.attempts[0].outcome, "invalid_output")

    def test_loopback_real_http_and_no_redirect(self):
        requests = []

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_POST(self):
                payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                requests.append((self.path, payload, self.headers.get("Authorization")))
                response, extra, body = self.server.answer
                self.send_response(response)
                for name, value in extra.items():
                    self.send_header(name, value)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                if body:
                    self.wfile.write(body)

        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                server.answer = (200, {}, json.dumps(
                    {"message": {"content": _HYPOTHESIS}, "done": True}).encode())
                with patch.object(adapters, "_LOCAL_PORT", server.server_port):
                    local = provider("ollama", env={})
                    result = route_hypothesis(_REQUEST, (local,), TokenBudget(200),
                                              timeout_seconds=2)
                    self.assertEqual(result.hypothesis.window, 14)
                    self.assertEqual(requests[0][0], "/api/chat")
                    self.assertIsNone(requests[0][2])
                    self.assertEqual(requests[0][1]["options"], {"num_predict": 50})
                    server.answer = (307, {"Location": "http://127.0.0.1/"
                                           "verify-redirect-rejected"}, b"")
                    result = route_hypothesis(_REQUEST, (local,), TokenBudget(200),
                                              timeout_seconds=2)
                    self.assertEqual(result.attempts[0].outcome, "unavailable")
                    self.assertEqual(len(requests), 2)
                    server.answer = (200, {"Content-Length": "100000"}, b"")
                    result = route_hypothesis(_REQUEST, (local,), TokenBudget(200),
                                              timeout_seconds=2)
                    self.assertEqual(result.attempts[0].outcome, "invalid_output")
            finally:
                server.shutdown()
                thread.join()

    def test_durable_budget_brief_contention_then_permanent_lock(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "budget.sqlite"
            budget = WorkerBudget(path, "contention", 300)
            with closing(sqlite3.connect(path)) as blocker, ThreadPoolExecutor(1) as pool:
                blocker.execute("BEGIN IMMEDIATE")
                started = threading.Event()

                def reserve():
                    started.set()
                    return budget.reserve(10)

                debit = pool.submit(reserve)
                self.assertTrue(started.wait(2))
                try:
                    with self.assertRaises(TimeoutError):
                        debit.result(timeout=0.12)
                finally:
                    blocker.rollback()
                self.assertTrue(debit.result(timeout=2))
                self.assertEqual(budget.remaining, 290)
                blocker.execute("BEGIN IMMEDIATE")
                with patch.object(adapters, "_send") as send:
                    result = route_hypothesis(_REQUEST, (provider("ollama", env={}),),
                                              budget, timeout_seconds=3)
                    self.assertEqual(result.attempts[0].outcome, "budget_skipped")
                    send.assert_not_called()
                blocker.rollback()
            self.assertEqual(adapters.PersistentTokenBudget(path, "contention", 300).remaining, 290)

    def test_durable_budget_atomic_no_reset_and_usable_with_router(self):
        self.check_budget(adapters.PersistentTokenBudget)

    def test_host_budget_atomic_no_reset_and_usable_with_router(self):
        self.check_budget(WorkerBudget)

    def check_budget(self, budget_type):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "budget.sqlite"
            budget_type(path, "day-one", 100)
            instances = [budget_type(path, "day-one", 100) for _ in range(5)]
            with ThreadPoolExecutor(max_workers=5) as executor:
                debits = list(executor.map(lambda n: instances[n % 5].reserve(10), range(20)))
            self.assertEqual(sum(debits), 10)
            reopened = budget_type(path, "day-one", 100)
            self.assertEqual(reopened.remaining, 0)
            with self.assertRaisesRegex(ValueError, "immutable"):
                budget_type(path, "day-one", 101)
            with patch.object(adapters, "_send") as send:
                result = route_hypothesis(_REQUEST, (provider("ollama", env={}),), reopened,
                                          timeout_seconds=2)
                self.assertEqual(result.attempts[0].outcome, "budget_skipped")
                send.assert_not_called()


if __name__ == "__main__":
    unittest.main()
