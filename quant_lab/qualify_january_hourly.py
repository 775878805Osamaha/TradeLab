"""January 2025 Binance BTCUSDT H1. Only the development prefix enters parsing."""
from itertools import islice
from datetime import datetime,timezone
from hashlib import sha256
import json,sys,zipfile,resource
from pathlib import Path
from offline_engine_comparison import JAN25_SHA256
from market_data import load_dataset_bytes, BINANCE_FORMAT
from vectorbt_screen import screen
if sha256(Path(sys.argv[1]).read_bytes()).hexdigest()!=JAN25_SHA256:
    raise ValueError("Archive pin mismatch")
with zipfile.ZipFile(sys.argv[1]) as z,z.open("BTCUSDT-1h-2025-01.csv") as f:
    raw=b"".join(islice(f,595))
pin=sha256(raw).hexdigest()
manifest=dict(provider="binance",symbol="BTCUSDT",timeframe="1h",format=BINANCE_FORMAT,
              extracted_at=datetime.now(timezone.utc).isoformat(),sha256=pin,timestamp_unit="us",tick_size="0.01")
data=load_dataset_bytes(raw,json.dumps(manifest).encode())
report=screen(data,study_bars=744,development_sha256=pin)
report.pop("ranking")
report.update(archive_sha256=JAN25_SHA256,peak_rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss)
print(json.dumps(report,indent=2,allow_nan=False))
