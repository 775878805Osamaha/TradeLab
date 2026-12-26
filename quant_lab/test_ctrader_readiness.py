import unittest

from ctrader_readiness import diagnose, public_get


class CTraderReadinessTest(unittest.TestCase):
    def test_anonymous_probe_never_verifies_broker_session(self):
        calls = []
        def get(path):
            calls.append(path)
            return {
                "/healthz": (200, dict(status="ok", configured=True,
                                       authEnabled=True, flutterOAuthSupported=True,
                                       secret="never output")),
                "/v1/session": (401, {"error": "session_expired", "secret": "never output"}),
            }[path]
        result = diagnose(get)
        self.assertEqual(calls, ["/healthz", "/v1/session"])
        self.assertEqual(result, dict(gateway_ready=True, health_status=200,
                                     anonymous_access_rejected=True,
                                     anonymous_session_status=401,
                                     broker_read_only_session_verified=False))

    def test_bad_flags_or_unexpected_session_response_are_not_success(self):
        result = diagnose(lambda path: (200, dict(status="ok", configured=True,
                                                   authEnabled="true", flutterOAuthSupported=True))
                          if path == "/healthz" else (200, {"linked": True, "scope": "accounts"}))
        self.assertFalse(result["gateway_ready"])
        self.assertFalse(result["anonymous_access_rejected"])
        self.assertFalse(result["broker_read_only_session_verified"])

    def test_account_and_arbitrary_routes_not_supported(self):
        for route in ("/v1/accounts", "/auth/ctrader/start", "https://example.test/healthz"):
            with self.assertRaises(ValueError):
                public_get(route)
