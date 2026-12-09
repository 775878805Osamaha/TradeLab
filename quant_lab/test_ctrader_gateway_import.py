from datetime import datetime, timedelta, timezone
from decimal import Decimal
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from ctrader_gateway_import import epoch_ms, export, gateway_client


class CTraderTest(unittest.TestCase):
    def setUp(self):
        self.first=datetime(2025,1,7,tzinfo=timezone.utc)
        self.cut=self.first+timedelta(hours=3)
        self.spec={"symbol":"NASDAQ","broker_symbol":"NAS100.demo","account_scope":"demo-a",
                   "server":"broker-demo","timeframe":"1h","tick_size":"0.01","contract_size":"1",
                   "price_basis":"bid","sessions":[[self.first.isoformat(),self.cut.isoformat()]]}
        self.page={"source":"ctrader","accountId":"4135889","symbolId":"17","period":"H1",
                   "hasMore":False,"candles":[{"timestamp":epoch_ms(self.first+timedelta(hours=i)),
                    "open":Decimal("109.23"),"high":Decimal("110.00"),"low":Decimal("105.25"),
                    "close":Decimal("109.50"),"volume":10} for i in range(3)]}
        self.calls=[]
        self.role={"linked":True,"scope":"accounts"}
        self.ambiguous=False

    def mock(self,path,args):
        self.calls.append((path,args))
        if path=="/v1/session":return self.role
        if path=="/v1/accounts":return {"accounts":[{"accountId":"4135889","login":"hidden"}]}
        if path=="/v1/symbols":
            rows=[{"symbolName":"NAS100.demo","symbolId":"17"}]
            return {"accountId":"4135889","symbols":rows+rows if self.ambiguous else rows}
        if path=="/v1/symbol-detail":
            return {"source":"ctrader","accountId":"4135889","symbolId":"17","digits":2}
        return self.page

    def run_export(self,dest):
        return export(self.mock,account="4135889",spec=self.spec,output=dest,now=self.cut)

    def test_authorized_scoped_exact_bars_and_no_account_id_retained(self):
        with TemporaryDirectory() as tmp:
            d=Path(tmp)/"data"
            report=self.run_export(d)
            self.assertEqual(report["bar_count"],3)
            self.assertEqual(report["scope"]["account_scope"],"demo-a")
            self.assertTrue(self.calls[-1][0]=="/v1/candles")
            self.assertEqual(self.calls[-1][1]["to"],epoch_ms(self.cut)-1)
            self.assertNotIn("4135889",json.dumps(report))
            self.assertNotIn("hidden",(d/"receipt.json").read_text())

    def test_fail_closed_on_scope_and_ambiguous_symbols(self):
        with TemporaryDirectory() as tmp:
            d=Path(tmp)/"data"
            self.role={"linked":True,"scope":"trading"}
            with self.assertRaisesRegex(ValueError,"read-only"):
                self.run_export(d)
            self.role={"linked":True,"scope":"accounts"}
            self.ambiguous=True
            with self.assertRaisesRegex(ValueError,"ambiguous"):
                self.run_export(d)
            self.assertFalse(d.exists())

    def test_refuses_partial_missing_mismatched_or_unclosed(self):
        with TemporaryDirectory() as tmp:
            d=Path(tmp)/"data"
            self.page["hasMore"]=True
            with self.assertRaisesRegex(ValueError,"incomplete"):
                self.run_export(d)
            self.page["hasMore"]=False
            self.page["symbolId"]="18"
            with self.assertRaisesRegex(ValueError,"incomplete"):
                self.run_export(d)
            self.page["symbolId"]="17"
            self.page["candles"].pop(1)
            with self.assertRaisesRegex(ValueError,"gap"):
                self.run_export(d)
            self.assertFalse(d.exists())

    def test_no_credential_means_no_gateway_client_or_order_routes(self):
        with self.assertRaisesRegex(ValueError,"existing owner-authorized"):
            gateway_client(None)
        with self.assertRaisesRegex(ValueError,"allowed read-only"):
            gateway_client("a"*64)("/v1/order",{})


if __name__=="__main__":
    unittest.main()
