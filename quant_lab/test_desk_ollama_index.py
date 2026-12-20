import http.client
import json
import unittest
from unittest.mock import MagicMock, patch

from desk_agent_bridge import BridgeError, DeskBridge
from desk_ollama_index import probe_local_ollama


class OllamaIndexTest(unittest.TestCase):
    def check_response(self, body, *, status=200, headers=None, length=None):
        with patch("http.client.HTTPConnection") as factory:
            conn = factory.return_value
            response = conn.getresponse.return_value.__enter__.return_value
            response.status, response.length = status, length
            response.getheader.side_effect = lambda key, fallback="": (
                (headers or {"Content-Type": "application/json"}).get(key, fallback)
            )
            response.read.return_value = body
            result = probe_local_ollama()
            factory.assert_called_once_with("127.0.0.1", 11434, timeout=2.5)
            conn.request.assert_called_once_with("GET", "/api/tags", headers={
                "Accept": "application/json", "Accept-Encoding": "identity", "Connection": "close",
            })
            conn.close.assert_called_once()
            self.assertFalse(result["inference_allowed"])
            return result

    def test_discovery_is_read_only_and_sanitizes_the_list(self):
        result = self.check_response(json.dumps({"models": [
            {"name": "z:7b", "details": {"secret": "not returned"}},
            {"name": "a"}, {"name": "a"}
        ]}).encode())
        self.assertEqual(result["models"], ["a", "z:7b"])
        self.assertEqual(result["status"], "available")
        self.assertEqual(self.check_response(b'{"models":[]}')["status"], "noModels")

    def test_fail_closed(self):
        for body, kwargs, expected in [
            (b"", {"status": 302}, "rejected"),
            (b"", {"length": 65537}, "invalid"),
            (b"x" * 65537, {}, "invalid"),
            (b'{"models":[{"name":"invalid\\n"}]}', {}, "invalid"),
            (b'{"models":[]}', {"headers": {"Content-Type": "text/html"}}, "invalid"),
            (b'{"models":[]}', {"headers": {"Content-Encoding": "gzip"}}, "invalid"),
            (b'{"models":[]}', {"headers": {"Content-Type": "application/json", "Content-Encoding": "gzip"}}, "invalid"),
        ]:
            with self.subTest(status=expected, kwargs=kwargs):
                result = self.check_response(body, **kwargs)
                self.assertEqual(result["status"], expected)
                self.assertEqual(result["models"], [])

    def test_unavailable_and_timeout_do_not_return_errors_from_host(self):
        for error, status in [(TimeoutError("private"), "timeout"), (
            ConnectionRefusedError("private"), "unavailable")]:
            with patch("http.client.HTTPConnection") as factory:
                factory.return_value.connect.side_effect = error
                result = probe_local_ollama()
                self.assertEqual(result["status"], status)
                self.assertNotIn("private", str(result))

    def test_desktop_worker_has_no_request_parameters(self):
        native = DeskBridge(MagicMock(), None, "synthetic_test")
        desktop = DeskBridge(MagicMock(), None, "synthetic_test", host_performance=True)
        with patch("desk_ollama_index.probe_local_ollama", return_value={"test": True}) as probe:
            with self.assertRaisesRegex(BridgeError, "invalid_request"):
                native.submit("provider_ollama_index", {})
            with self.assertRaisesRegex(BridgeError, "invalid_request"):
                desktop.submit("provider_ollama_index", {"url": "bad"})
            self.assertEqual(desktop.submit("provider_ollama_index", {}), {"test": True})
            probe.assert_called_once_with()
