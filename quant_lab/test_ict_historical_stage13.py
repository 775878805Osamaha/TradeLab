import csv
import io
import unittest
from decimal import Decimal

from ict_historical_stage13 import BTC, ETH, HR, START, END, STEP, differences, events, load_market


def csv_log(lines):
    data = io.StringIO()
    writer = csv.writer(data)
    writer.writerow(("Date","Message"))
    for line in lines:
        writer.writerow(("visible native date",line))
    return data.getvalue().encode()


def market():
    messages=[f"MD13META|{BTC}|5|0|{ETH}|Etc/UTC|0.01"]
    hour=f"0,{HR},10,12,8,10,12"
    rows=[]
    for j in range(12):
        t=j*STEP
        short=f"{t},{t+STEP},10,12,8,10,1"
        rows.append("/".join((short,short,hour,hour)))
    messages.extend("MD13|"+a+"|"+b for a,b in zip(rows[::2],rows[1::2]))
    return messages+["MD13END|12|3600000"]


class Stage13MarketTest(unittest.TestCase):
    def test_complete_aligned_multi_asset_capture(self):
        results=load_market(csv_log(market()),0,HR)
        self.assertEqual([len(results[k]) for k in ((BTC,"5"),(ETH,"5"),(BTC,"60"),(ETH,"60"))],
                         [12,12,1,1])

    def test_refuse_shifted_origin_dropped_row_and_terminal_mismatch(self):
        data=market()
        mutant=data.copy()
        mutant[0]=mutant[0].replace("|5|0|","|5|300000|")
        with self.assertRaisesRegex(ValueError,"metadata or origin"):
            load_market(csv_log(mutant),0,HR)
        with self.assertRaisesRegex(ValueError,"gap|duplicate"):
            load_market(csv_log(data[:2]+data[3:]),0,HR)
        with self.assertRaisesRegex(ValueError,"terminal"):
            load_market(csv_log(data[:-1]),0,HR)

    def test_refuse_revised_hour_even_with_valid_candle_geometry(self):
        data=market()
        data[1]=data[1].replace(f"0,{HR},10,12,8,10,12",f"0,{HR},10,13,8,10,12",1)
        with self.assertRaisesRegex(ValueError,"inconsistent native sealed hourly"):
            load_market(csv_log(data),0,HR)

    def test_refuse_hourly_aggregation_disagreement(self):
        data=[x.replace(f"0,{HR},10,12,8,10,12",f"0,{HR},10,13,8,10,12") for x in market()]
        with self.assertRaisesRegex(ValueError,"aggregation"):
            load_market(csv_log(data),0,HR)

    def test_compare_retains_multiplicity_and_order(self):
        a=("SMT","bullish",0,Decimal(1),Decimal(2))
        b=("ORDER_BLOCK","bullish",0,Decimal(1),Decimal(1))
        result=differences({1:[a,a,b],2:[]},{1:[a,b,a],2:[a]})
        self.assertEqual((result["exact"],result["missing"],result["extra"],result["order_only"]),(3,0,1,1))
        self.assertEqual(result["first_difference"]["time"],1)
        self.assertFalse(result["passed"])

    def test_refuse_fractal_duplicate_slots_or_wrong_origin(self):
        origin=1793577600000
        line=lambda t:f"OMXFR12|{BTC}|5|{origin}|{t}|{t+STEP}|0|"
        ref=[line(t) for t in range(START,END,STEP)]
        self.assertEqual(len(events(ref,"fractal")),576)
        dup=ref.copy()
        dup[0]+=f"0,{START},1,1;0,{START},1,1"
        with self.assertRaisesRegex(ValueError,"slot"):
            events(dup,"fractal")
        with self.assertRaisesRegex(ValueError,"complete|full"):
            events(ref[1:],"fractal")


if __name__=="__main__":
    unittest.main()
