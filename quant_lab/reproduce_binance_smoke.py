"""Reproduce the documented offline audit from three checksum-pinned ZIPs."""
import argparse
from datetime import datetime, timezone
from hashlib import sha256
import json
from pathlib import Path
from zipfile import ZipFile

from breakout_run import encode, run
from market_data import load_dataset
from pipeline import arabic_report, development


ARCHIVES = {
    "BTCUSDT-1h-2025-01": ("monthly","BTCUSDT","1h",
                          "e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118"),
    "BTCUSDT-1m-2025-01-15": ("daily","BTCUSDT","1m",
                             "19da1082d8d1d64b38418ea0d056d3938b71c518da7cc8b7e235b7fa43401f55"),
    "ETHUSDT-1m-2025-01-15": ("daily","ETHUSDT","1m",
                             "a5c930ed3185c58ca3f55d03ac24a08af3666eee8e8e362c7a606794b99d4f2b"),
}


def manifest(stem, raw, extracted_at, *, whole=True):
    period,symbol,frame,_ = ARCHIVES[stem]
    m = {"provider":"binance","symbol":symbol,"timeframe":frame,
         "extracted_at":extracted_at,"sha256":sha256(raw).hexdigest(),
         "format":"binance_klines_csv","timestamp_unit":"us"}
    if whole:
        m["source_uri"]=f"https://data.binance.vision/data/spot/{period}/klines/{symbol}/{frame}/{stem}.zip"
    return m


def prepare(archives, output, extracted_at):
    evidence, data = {},{}
    for stem,(_,_,_,digest) in ARCHIVES.items():
        path=archives/(stem+".zip")
        if path.stat().st_size>250_000 or sha256(path.read_bytes()).hexdigest()!=digest:
            raise ValueError(f"incorrect pinned archive: {path.name}")
        with ZipFile(path) as z:
            [entry] = z.infolist()
            if entry.filename!=stem+".csv" or entry.file_size>300_000:
                raise ValueError("unexpected archive entry")
            raw=z.read(entry)
        name=stem
        if stem=="BTCUSDT-1h-2025-01":
            # Researchers do not receive the final partition in their runtime
            # input. This public archival sampler is NOT confidential holdout.
            name += "-development"
            raw = b"".join(raw.splitlines(keepends=True)[:595])
        m=manifest(stem,raw,extracted_at,whole=name==stem)
        c=output/(name+".csv")
        p=output/(name+".manifest.json")
        c.write_bytes(raw)
        p.write_text(json.dumps(m,indent=2),encoding="utf-8")
        data[stem]=load_dataset(c,p)
        evidence[stem]={"archive_sha256":digest,"verified_input":data[stem].receipt}
    return data,evidence


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("archives",type=Path)
    p.add_argument("new_output_dir",type=Path)
    a=p.parse_args()
    a.new_output_dir.mkdir(exist_ok=False)
    data, receipt=prepare(a.archives,a.new_output_dir,datetime.now(timezone.utc).isoformat())
    report=development(data["BTCUSDT-1h-2025-01"],744)
    report["arabic_report"]=arabic_report(report)
    decisions=run(data["ETHUSDT-1m-2025-01-15"],data["BTCUSDT-1m-2025-01-15"])
    for name,value in (("research",report),("ablation",decisions),("receipts",receipt)):
        with (a.new_output_dir/(name+".json")).open("x",encoding="utf-8") as f:
            json.dump(value,f,ensure_ascii=False,default=encode,indent=2,allow_nan=False)
    print(report["arabic_report"])
    print(json.dumps({k:v["signals"] for k,v in decisions["variants"].items()}))


if __name__=="__main__":
    main()
