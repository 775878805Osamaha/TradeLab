import csv
import io
import unittest
from tradingview_reference import AH, OHLCV, BOOL, INT, BROKER, TRADE, STATS, import_logs, import_table, compare


def logs(messages):
    out=io.StringIO()
    writer=csv.writer(out)
    writer.writerow(["Date","Message"])
    for message in messages:
        writer.writerow(["2026-01-02T00:00:00Z",message])
    return out.getvalue().encode("utf-8-sig")


def ah(stamp):
    return "AHV10_CAPTURE_V1|"+"|".join(str(stamp) if k=="time" else "false" if k in BOOL else "0" if k in INT else "100.000000000000001" for k in AH)


def table(fields, rows):
    out=io.StringIO()
    writer=csv.writer(out)
    writer.writerow(fields)
    writer.writerows(rows)
    return out.getvalue().encode()


class ReferenceTest(unittest.TestCase):
    def test_ah_all_fields_and_first_per_layer(self):
        r=import_logs(logs([ah(1000),ah(2000),ah(3000)]))
        a=import_logs(logs([ah(1000),ah(2000),ah(3000)]))
        self.assertEqual(len(r["rows"][0]),27)
        self.assertTrue(compare(r,a)["passed"])
        a["rows"][0]["haO"]="100.000000001000001"
        self.assertTrue(compare(r,a)["passed"])
        a["rows"][1]["haO"]="100.000000001000002"
        a["rows"][2]["haO"]="999"
        a["rows"][0]["armed"]=True
        a["rows"][2]["buy"]=True
        d=compare(r,a)["layers"]
        self.assertEqual(d["HA"]["identity"],2000)
        self.assertEqual(d["zone"]["field"],"armed")
        self.assertEqual(d["signal"]["identity"],3000)
        self.assertEqual(d["trend"]["status"],"match")

    def test_ohlcv_schema_and_no_old_fixture_fallback(self):
        message=ah(1000)
        parts=message.split("|")
        self.assertEqual(len(parts),28)
        parts[2:7]=["123.456789012345","124","122","123.75","17.5"]
        r=import_logs(logs(["|".join(parts)]))
        self.assertEqual(r["capture_format"],"ohlcv27")
        self.assertEqual([r["rows"][0][k] for k in OHLCV],parts[2:7])
        a=import_logs(logs(["|".join(parts)]))
        a["rows"][0]["open"]="123"
        self.assertEqual(compare(r,a)["layers"]["source"]["field"],"open")
        for invalid in (parts[:2]+parts[7:], parts[:2]+["NaN"]+parts[3:],
                        parts[:3]+["120"]+parts[4:], parts[:6]+["-1"]+parts[7:]):
            with self.assertRaises(ValueError):
                import_logs(logs(["|".join(invalid)]))
        parts[6]="NaN"
        self.assertIsNone(import_logs(logs(["|".join(parts)]))["rows"][0]["volume"])

    def test_strict_time_na_and_bool(self):
        r=import_logs(logs([ah(1000),ah(2000)]))
        a=import_logs(logs([ah(1000),ah(2000)]))
        a["rows"][0]["haO"]=None
        a["rows"][0]["armed"]=0
        self.assertEqual(compare(r,a)["layers"]["HA"]["status"],"different")
        self.assertEqual(compare(r,a)["layers"]["zone"]["status"],"different")
        a["rows"]=a["rows"][:1]
        self.assertEqual(compare(r,a)["layers"]["trend"]["status"],"blocked")
        for rows in [[ah(1000),ah(1000)],[ah(2000),ah(1000)],[ah(1000)+"|1"],[ah(1000).replace("false","0",1)]]:
            with self.assertRaises(ValueError):
                import_logs(logs(rows))

    def test_all_broker_modes_exact_unrounded(self):
        messages=[]
        for i in range(12):
            messages.extend([
                f"TLBROKER1|ORDER|{i}|{2*i}|{1000+2*i}|0.001|100|99.98975",
                f"TLBROKER1|BAR|{2*i}|{1000+2*i}|100|101|99|100|0|{i}",
                f"TLBROKER1|EXIT|{i}|{2*i}|{2*i}|{2*i+1}|100|99.98975|100|99.99|1",
                f"TLBROKER1|BAR|{2*i+1}|{1001+2*i}|100|101|99|100|0|{i+1}",
            ])
        r=import_logs(logs(messages))
        self.assertEqual(r["completed_modes"],list(range(12)))
        self.assertEqual(r["records"]["ORDER"][0]["requested"],"99.98975")
        self.assertTrue(compare(r,r)["passed"])
        partial=import_logs(logs(messages[:4]))
        self.assertFalse(compare(partial,partial)["passed"])
        self.assertEqual(len(partial["missing_modes"]),11)
        with self.assertRaises(ValueError):
            import_logs(logs(messages[1:]))

    def test_trade_ledger_and_stats(self):
        r=import_table(table(TRADE,[[1,1000,2000,100,101,1,1],[2,3000,4000,101,99,-1,2]]),"trades")
        a=import_table(table(TRADE,[[1,1000,2000,100,101,1,1],[2,3000,4000,101,99,-1,3]]),"trades")
        self.assertEqual(compare(r,a)["layers"]["trades"]["field"],"profit")
        s=import_table(table(STATS,[[2,2,0,0,3,3,0,"NaN",100,0]]),"stats")
        self.assertTrue(compare(s,s)["passed"])


if __name__=="__main__":
    unittest.main()
