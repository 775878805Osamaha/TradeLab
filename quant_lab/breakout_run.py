"""Run audited Binance Spot M1 breakout hypotheses, without simulated fills."""
import argparse
from dataclasses import asdict
from datetime import datetime
from decimal import Decimal
import json
from pathlib import Path

from breakout import BreakoutConfig, MinuteBar, ablate
from market_data import load_dataset


def run(asset, btc):
    def checked(data):
        r = data.receipt
        if (r["provider"],r["timeframe"],r["scope"].get("market")) != ("binance","1m","spot"):
            raise ValueError("only audited Binance Spot 1m data are supported")
        return [MinuteBar(b.time,b.open,b.high,b.low,b.close,b.volume) for b in data.bars]
    if btc.receipt["symbol"] != "BTCUSDT" or asset.receipt["symbol"] == "BTCUSDT":
        raise ValueError("use BTCUSDT as the distinct reference market")
    config=BreakoutConfig()
    evaluations=ablate(checked(asset),checked(btc),
                      as_of=min(asset.bars[-1].close_time,btc.bars[-1].close_time),config=config)
    return {"stage":"candidate_signals_only","asset":asset.receipt,"btc":btc.receipt,
            "config":asdict(config),"approval":False,"paper_connected":False,"live_trading":False,
            "variants":{k:{"signals":len(group),"events":[asdict(s) for s in group]}
                        for k,group in evaluations.items()}}


def encode(value):
    if isinstance(value,(Decimal,datetime)):
        return str(value) if isinstance(value,Decimal) else value.isoformat()
    raise TypeError(type(value).__name__)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for field in ("asset_csv","asset_manifest","btc_csv","btc_manifest"):
        parser.add_argument(field,type=Path)
    parser.add_argument("--output",required=True,type=Path)
    args=parser.parse_args()
    try:
        result=run(load_dataset(args.asset_csv,args.asset_manifest),
                   load_dataset(args.btc_csv,args.btc_manifest))
        with args.output.open("x",encoding="utf-8") as out:
            out.write(json.dumps(result,ensure_ascii=False,allow_nan=False,default=encode,indent=2)+"\n")
        print(json.dumps({k:r["signals"] for k,r in result["variants"].items()},sort_keys=True))
    except (OSError,ValueError) as e:
        parser.error(str(e))


if __name__=="__main__":
    main()
