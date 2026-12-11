"""Generate a synthetic Pine v5/v6 chart wire witness; no exchange/reference data."""
import json
import sys

from runtime_probe.contract import execute


def main():
    updates = [
        [i * 60000, (i + 1) * 60000, 100 + i, 104 + i, 95 + i,
         (103 if i % 2 else 97) + i, 1, True]
        for i in range(25)
    ]

    def run(script):
        return execute(dict(
            version=1, script=script, updates=updates, inputs={}, response="events",
            context=dict(symbol="SYNTH:QA", timeframe="1",
                         mode="historical", statement_budget=1000),
        ))

    result = {
        "v5": run('//@version=5\nindicator("QA", overlay=true)\nplot(close, color=color.red)'),
        "v6": run('''//@version=6
indicator("QA", overlay=true)
plot(ta.ema(close,20), title="EMA", color=close>open ? color.rgb(245,0,210) : (bar_index == 24 ? na : color.new(color.blue,50)))
plot(10, title="Default")
plot(9, title="same")
plot(9, title="same", color=color.green)'''),
    }
    json.dump(result, sys.stdout)


if __name__ == "__main__":
    main()
