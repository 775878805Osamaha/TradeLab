from pathlib import Path
import re
p=Path(__file__).resolve().parents[2]/"docs/references/pine_broker_fractional_tick_capture_v1.pine"
s=p.read_text(encoding="utf-8")
calls=[line for line in s.splitlines() if re.search(r"\b(?:plot\w*|hline|fill|bgcolor|table\.\w+)\s*\(",line) and not line.lstrip().startswith("//")]
assert len(calls)==1 and all(line==line.lstrip() for line in calls)
assert s.startswith("//@version=6\n")
print("TLBROKER1_SCOPE",len(calls),"global visual line; actual TradingView compile required")
