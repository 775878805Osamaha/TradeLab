"""Reproduce the observer-only Pine sources used for Stage 12 native evidence."""
import argparse
from pathlib import Path

PINE=Path(__file__).with_name("pine")

GOLD='''//@version=6
indicator("AHV12 origin probe")
if barstate.isfirst
    log.info("AHV12ORIGIN|" + str.tostring(time,"#") + "|" + syminfo.tickerid + "|" + timeframe.period)
if barstate.islastconfirmedhistory
    log.info("AHV12END|" + str.tostring(bar_index,"#") + "|" + str.tostring(time_close,"#"))
plot(close, display=display.none)'''

FRACTAL_LOG='''
if barstate.isconfirmed and time >= timestamp("08 Dec 2026 00:00 +0000") and time_close <= timestamp("10 Dec 2026 00:00 +0000")
    string payload12 = ""
    for j = 0 to 15
        if not na(omxAnchor.get(j))
            payload12 += str.tostring(j) + "," + str.tostring(omxAnchor.get(j), "#") + "," + str.tostring(omxLow.get(j), "#.##########") + "," + str.tostring(omxHigh.get(j), "#.##########") + ";"
    log.info("OMXFR12|" + ticker.standard(syminfo.tickerid) + "|" + timeframe.period + "|" + str.tostring(omxFirstLoadedBar,"#") + "|" + str.tostring(time,"#") + "|" + str.tostring(time_close,"#") + "|" + str.tostring(omxErrors.get(0),"#") + "|" + payload12)
'''


def _change(source, replacements):
    for old,new in replacements:
        if source.count(old)!=1:
            raise ValueError(f"pinned probe anchor changed: {old!r}")
        source=source.replace(old,new,1)
    return source


def render(out):
    forever=_change((PINE/"forever_model_capture.pine").read_text(encoding="utf-8"),[
        ('input.string("Auto",      "Timeframe Alignment"', 'input.string("5m-1H",      "Timeframe Alignment"'),
        ('input.bool(true,        "Auto Detect SMT Pair"', 'input.bool(false,        "Auto Detect SMT Pair"'),
        ('input.symbol("ES1!",    "Manual Pair 1"', 'input.symbol("BINANCE:ETHUSDT",    "Manual Pair 1"'),
        ('input.bool(false, "Write historical Pine Logs"', 'input.bool(true, "Write historical Pine Logs"'),
        ('01 Dec 2025 00:00 +0000', '08 Dec 2026 00:00 +0000'),
        ('03 Dec 2025 00:00 +0000', '10 Dec 2026 00:00 +0000'),
        ('Forever Model Capture','Forever Stage12 Historical'),
    ])
    fractal=_change((PINE/"fractal_capture.pine").read_text(encoding="utf-8"),[
        ("openSourceFractal","Fractal Stage12 Bullish"),
        ("input.string('Neutral', 'Bias'", "input.string('Bullish', 'Bias'"),
        ("input.bool(false, 'Enable Projections?'", "input.bool(true, 'Enable Projections?'"),
    ])+FRACTAL_LOG
    out.mkdir(parents=True,exist_ok=True)
    for name,content in {"Forever_Historical":forever,"Fractal_Bullish":fractal,"AHV10_Origin_Probe":GOLD}.items():
        (out/(name+".pine")).write_bytes(content.encode("utf-8"))


if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("output",type=Path)
    render(cli.parse_args().output)
