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

    def test_app_saves_inactive_plan_and_reopens_without_credentials_or_network(self):
        with TemporaryDirectory() as d, mock.patch(
                "research_model_adapters._send", side_effect=AssertionError), mock.patch(
                "research_model_adapters._key", side_effect=AssertionError), mock.patch(
                "desk_ollama_index.probe_local_ollama",
                return_value={"status": "available", "models": ["test-local:1"]}) as probe:
            root = Path(d) / "store"
            with prepared(root, None, host_performance=True) as bridge:
                initial = bridge.submit("provider_draft_read", {})
                self.assertEqual(initial["revision"], 0)
                self.assertIsNone(initial["model"])
                draft = {"provider": "ollama", "model": "test-local:1", "role": "SCOUT",
                         "planned_tokens": 256, "revision": 0}
                saved = bridge.submit("provider_draft_save", draft)
                self.assertEqual(saved["model"], draft["model"])
                self.assertEqual(saved["role"], "SCOUT")
                self.assertEqual(saved["revision"], 1)
                self.assertEqual(saved["planned_tokens"], 256)
                self.assertEqual(saved["request_token_limit"], 0)
                self.assertIs(saved["inference_allowed"], False)
                with self.assertRaises(BridgeError):
                    bridge.submit("provider_draft_save", draft)
            with prepared(root, None, host_performance=True) as bridge:
                self.assertEqual(saved, bridge.submit("provider_draft_read", {}))
                for bad in (
                    {**draft, "revision": True},
                    {**draft, "revision": 1, "provider": "openai"},
                    {**draft, "revision": 1, "model": "https://localhost/model?bad=1"},
                    {**draft, "revision": 1, "role": "RISK"},
                    {**draft, "revision": 1, "planned_tokens": 4096},
                    {**draft, "revision": 1, "credential": "not part of this protocol"},
                    {**draft, "revision": 1, "inference_allowed": True},
                ):
                    with self.subTest(bad=bad), self.assertRaises(BridgeError):
                        bridge.submit("provider_draft_save", bad)
                self.assertEqual(saved, bridge.submit("provider_draft_read", {}))
        probe.assert_called_once_with()

    def test_only_fresh_worker_evidence_can_update_mapping(self):
        draft = {"provider": "ollama", "model": "test-local:1", "role": "SHILL",
                 "planned_tokens": 128, "revision": 0}
        with TemporaryDirectory() as d, mock.patch("desk_ollama_index.probe_local_ollama") as probe:
            root = Path(d) / "store"
            with prepared(root, None) as bridge:
                with self.assertRaisesRegex(BridgeError, "provider_model_unverified"):
                    bridge.submit("provider_draft_save", draft)
                probe.assert_not_called()
            with prepared(root, None, host_performance=True) as bridge:
                for status, models in (
                    ("unavailable", []), ("noModels", []),
                    ("available", ["unrelated:1"]),
                ):
                    probe.return_value = {"status": status, "models": models}
                    with self.assertRaisesRegex(BridgeError, "provider_model_unverified"):
                        bridge.submit("provider_draft_save", draft)
                    self.assertEqual(bridge.submit("provider_draft_read", {})["revision"], 0)
                before = probe.call_count
                with self.assertRaisesRegex(BridgeError, "invalid_request"):
                    bridge.submit("provider_draft_save", dict(draft, role="RISK"))
                self.assertEqual(probe.call_count, before)
                probe.return_value = {"status": "available", "models": ["test-local:1"]}
                self.assertEqual(bridge.submit("provider_draft_save", draft)["revision"], 1)
                updated = {**draft, "revision": 1, "model": "not-present:1"}
                with self.assertRaisesRegex(BridgeError, "provider_model_unverified"):
                    bridge.submit("provider_draft_save", updated)
                self.assertEqual(bridge.submit("provider_draft_read", {})["model"], "test-local:1")
