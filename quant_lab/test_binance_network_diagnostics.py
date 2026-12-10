from types import SimpleNamespace
import unittest
from unittest.mock import patch
import json

from binance_network_diagnostics import classify, _probe, diagnose


class DiagnoseTest(unittest.TestCase):
    def test_separate_proxy_dns_tcp_connect_tls_and_http(self):
        cases=[
            ({"exitcode":5},"proxy_name_resolution_failure"),
            ({"exitcode":28},"proxy_route_before_connect_response_unlocalized"),
            ({"exitcode":28,"time_connect":0.001},"proxy_tcp_before_connect_response"),
            ({"exitcode":56,"http_connect":403},"proxy_connect_http_failure"),
            ({"exitcode":28,"http_connect":200},"after_proxy_connect_before_tls"),
            ({"exitcode":60,"http_connect":200},"tls_or_certificate_failure"),
            ({"exitcode":28,"http_connect":200,"time_appconnect":0.05},
             "after_tls_before_http_response"),
            ({"http_connect":200,"response_code":451},"https_http_failure"),
        ]
        for source,phase in cases:
            self.assertEqual(classify(source,proxied=True),phase)

    def test_upgrade_is_not_rest_or_proxy_response(self):
        self.assertEqual(classify({"response_code":101,"http_connect":200},proxied=True,
                                   websocket=True),"ws_upgrade_101")
        self.assertEqual(classify({"response_code":200},proxied=False,
                                   websocket=True),"ws_upgrade_not_accepted")
        self.assertEqual(classify({"exitcode":6},proxied=False),"target_name_resolution_failure")

    def test_does_not_emit_curl_raw_url_proxy_or_request_headers(self):
        def runner(args,**kwargs):
            self.assertEqual(args[:2],["curl","-q"])
            self.assertNotIn("--insecure",args)
            self.assertNotIn("--noproxy",args)
            self.assertEqual(args[-1].split("/")[2],"data-stream.binance.vision")
            return SimpleNamespace(returncode=0,stdout=json.dumps({
                "response_code":101,"http_connect":200,"time_total":0.1,
                "url":"private","remote_ip":"private","errormsg":"private",
            }))
        with patch("binance_network_diagnostics._proxy_configured",return_value=True):
            x=_probe("binance_ws",5,runner)
        self.assertEqual(x["phase"],"ws_upgrade_101")
        self.assertNotIn("private",json.dumps(x))
        self.assertEqual(x["timing_ms"]["time_total"],100)

    def test_bounds(self):
        with self.assertRaises(ValueError):
            diagnose(5000)

    def test_http_headers_alone_do_not_certify_snapshot_body(self):
        for exitcode in (18,23,28,63):
            self.assertEqual(classify({"response_code":200,"exitcode":exitcode},
                                      proxied=True),"https_headers_body_unverified")

    def test_depth_matrix_alternates_and_stops_on_restriction(self):
        from binance_network_diagnostics import diagnose_depths
        def fake(name,seconds):
            return {"target":name,"http_status":200,"connect_status":200}
        receipt=diagnose_depths(11,2,probe=fake)
        self.assertEqual([(x["round"],x["target"]) for x in receipt["probes"]],
                         [(1,"btc_depth_1000"),(1,"eth_depth_1000"),
                          (2,"eth_depth_1000"),(2,"btc_depth_1000")])
        blocked=diagnose_depths(11,4,probe=lambda name,_:
                                {"target":name,"http_status":429,"connect_status":200})
        self.assertTrue(blocked["stopped_on_provider_or_proxy_restriction"])
        self.assertEqual(len(blocked["probes"]),1)
