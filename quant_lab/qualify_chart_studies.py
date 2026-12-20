"""Run the actual Flutter catalog bodies on a pinned, offline development prefix."""
import ast
import json
import re
import sys
from pathlib import Path
from time import perf_counter

from pine_runtime import Bar, PineRuntime


def catalog_engine(key, *, inputs=None, source="close"):
    catalog = Path(__file__).resolve().parents[1]/"flutter_app/lib/engineering_preview/preview34_indicator_library.dart"
    sections = re.split(r"Preview34Indicator\(\s*'", catalog.read_text())
    matches = [s for s in sections if s.startswith(key + "',")]
    if len(matches) != 1 or 'body: ' not in matches[0]:
        raise ValueError("unknown or ambiguous catalog study")
    section = matches[0].split("\n];")[0]
    body = "".join(ast.literal_eval(q) for q in re.findall(r"'[^']*'",section.split("body: ")[1]))
    if source not in ('close','open','high','low','hl2','hlc3'):
        raise ValueError("invalid chart source")
    body = re.sub(r"\bclose\b", source, body)
    return PineRuntime('//@version=6\nindicator("Test", overlay=true)\n'+body, inputs=inputs)


def run(key, bars, *, inputs=None, source="close"):
    import numpy as np
    engine = catalog_engine(key, inputs=inputs, source=source)
    rows = []
    for i,b in enumerate(bars):
        if (i and b.time!=bars[i-1].close_time or b.volume is None or
                not np.isfinite(b.volume) or b.volume < 0):
            raise ValueError("missing volume or gap")
        tick = engine.step(Bar(int(b.time.timestamp()*1000),int(b.close_time.timestamp()*1000),
                               b.open,b.high,b.low,b.close,b.volume))
        rows.append([v if v is not None else np.nan for _,v in tick.plots])
    return np.asarray(rows)


def qualify(bars):
    import numpy as np
    import talib as ta
    h,l,c,v = [np.array([getattr(b,key) for b in bars]) for key in ("high","low","close","volume")]
    r = ta.RSI(c,14)
    floor = ta.MIN(r,14)
    hi,lo = ta.MAX(h,20),ta.MIN(l,20)
    def weighted(x,n):
        return np.array([np.nan]*(n-1)+[np.average(x[i-n:i],weights=range(1,n+1))
                                         for i in range(n,len(x)+1)])
    def vwap(a,b):
        return np.cumsum((h+l+c)[a:b]*v[a:b]/3)/np.cumsum(v[a:b])
    references = dict(hma=[weighted(2*weighted(c,10)-weighted(c,20),4)],
        donchian=[hi,(hi+lo)/2,lo], rvol=[v/ta.SMA(v,20)],
        mfi=[ta.MFI(h,l,c,v,14)], avwap=[vwap(0,len(c))],
        vwap=[np.concatenate([vwap(i,i+480) for i in range(0,len(c),480)])],
        **{"stoch-rsi":[100*(r-floor)/(ta.MAX(r,14)-floor)]})
    report = {}
    for k,ref in references.items():
        start = perf_counter()
        actual = run(k,bars)
        elapsed = perf_counter()-start
        expected = np.asarray(ref).T
        for n in (12,32,255,480,481):
            np.testing.assert_array_equal(run(k,bars[:n]), actual[:n])
        valid = np.isfinite(expected)
        ok = np.isclose(expected,actual,atol=1e-7,rtol=0,equal_nan=True)
        report[k] = dict(seconds=elapsed, compared=int(valid.sum()),
            differences_after_reference_warmup=int((valid & ~ok).sum()),
            early_outputs=int((~valid & np.isfinite(actual)).sum()),
            first_difference=int(np.where(~ok)[0][0]) if not ok.all() else None,
            final=actual[-1].tolist())
    return report


if __name__ == "__main__":
    from january_risk import development, PIN
    import talib as ta
    bars = development(sys.argv[1])[:600]
    from dataclasses import replace
    for invalid in (bars[:2]+bars[3:6],[replace(bars[0],volume=None)]):
        try:
            run("rvol",invalid)
        except ValueError:
            continue
        raise AssertionError("bad data admitted")
    report = qualify(bars)
    print(json.dumps(dict(archive=PIN, bars=len(bars), ta_lib=ta.__version__,
                          prefix_lengths=[12,32,255,480,481], results=report),
                     allow_nan=False, indent=2))
    if any(r["differences_after_reference_warmup"] for r in report.values()):
        raise SystemExit(1)
