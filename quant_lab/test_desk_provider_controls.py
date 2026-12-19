"""App can inspect real adapter contracts without reading a key or calling out."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, mock

from desk_agent_bridge import BridgeError, prepared
from desk_provider_controls import provider_status
from research_model_adapters import _ENDPOINTS


class DeskProviderControlsTest(TestCase):
    def test_adapter_projection_never_sends_or_uses_credentials(self):
        with mock.patch("research_model_adapters._key", side_effect=AssertionError), \
                mock.patch("research_model_adapters._send", side_effect=AssertionError):
            status = provider_status()
        self.assertEqual(set(status["providers"]), set(_ENDPOINTS))
        self.assertEqual(status["providers"]["ollama"], "local_unverified")
        self.assertEqual(set(status["providers"].values()),
                         {"local_unverified", "remote_disabled"})
        self.assertIs(status["inference_allowed"], False)
        self.assertIs(status["credential_inputs_allowed"], False)
        self.assertEqual(status["request_token_limit"], 0)

    def test_actual_desk_dispatch_can_check_without_history_and_rejects_inputs(self):
        with TemporaryDirectory() as d, prepared(Path(d) / "store", None) as bridge:
            self.assertEqual(bridge.submit("provider_status", {}), provider_status())
            for op, args in (("provider_status", {"key": "invalid"}),
                             ("provider_status", {"authorize": True}),
                             ("provider_inference", {"provider": "ollama"})):
                with self.assertRaises(BridgeError):
                    bridge.submit(op, args)
