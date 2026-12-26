"""Public deterministic engine to Flutter chart adapter round-trip fixture."""
import json
from runtime_probe.contract import execute
from runtime_probe.replay_worker import ReplayProtocol

SCRIPT = """//@version=6
strategy("Chart witness", process_orders_on_close=true)
var line trend = na
var label obsolete = na
if bar_index == 0
    strategy.entry("L", strategy.long, qty=1)
    trend := line.new(bar_index, 100, bar_index + 1, 110, color=#2196f380, style=line.style_dashed, width=3)
    obsolete := label.new(bar_index, 100, "obsolete")
if not barstate.isconfirmed
    label.new(bar_index, 100, "intrabar only")
if bar_index == 1
    label.delete(obsolete)
    box.new(time, 120, 210000, 100, xloc=xloc.bar_time, bgcolor=#44556677)
if bar_index == 2
    strategy.close("L")
    line.set_x2(trend, bar_index)
if bar_index == 3
    label.new(time, 119, "witness", xloc=xloc.bar_time)
    label.new(120000, 111, "missing", xloc=xloc.bar_time)
plot(close, "Value")
plot(bar_index == 1 ? na : high, "Value")
"""
rows = [[0, 60000, 101, 110, 100, 105, 0, True],
        [60000, 120000, 105, 112, 103, 108, 4, True],
        [180000, 210000, 110, 120, 105, 115, 6, True],
        [210000, 240000, 113, 125, 105, 119, 9, True]]


# The Flutter-side TradeCandle contract uses double market values.
rows = [r[:2] + [float(x) for x in r[2:7]] + r[7:] for r in rows]

def run(mode, rows, response="events"):

    script = SCRIPT
    if mode == "realtime":
        script = ('\n'.join(line for line in SCRIPT.split('\n')
                            if 'strategy.entry' not in line and 'strategy.close' not in line)
                  .replace('strategy("Chart witness", process_orders_on_close=true)', 'indicator("Chart witness")'))
    result = execute({"version": 1, "script": script, "inputs": {},
                      "context": {"symbol": "TEST:PAIR", "timeframe": "1",
                                  "mode": mode, "statement_budget": 10000},
                      "updates": rows, "response": response})
    if not result["ok"]:
        raise RuntimeError(result)
    return result

def replay_frames():
    session = ReplayProtocol()
    base = {"version": 1, "generation": 0, "command": "open",
            "series": {"symbol": "TEST:PAIR", "timeframe": "1", "rows": rows},
            "scripts": [{"key": "strategy", "source": SCRIPT, "inputs": {},
                         "statement_budget": 10000}],
            "stride": 8, "checkpoints": 2}
    result = session.handle(base)
    if not result["ok"]:
        raise RuntimeError(result)
    generation = result["generation"]
    def send(command, **args):
        result = session.handle(dict(version=1, generation=generation,
                                     command=command, **args))
        if not result["ok"]:
            raise RuntimeError(result)
        return result
    return [send("seek", cursor=3), send("backward"), send("forward")]


def main():
    in_flight = [*rows[-1][:7], False]
    in_flight[5] = 122.0
    print(json.dumps({
        "history": run("historical", rows),
        "script": SCRIPT, "rows": rows,
        "replay": run("replay", rows[:2]),
        "process_replay": replay_frames(),
        "preview": run("realtime", [*rows[:-1], in_flight, rows[-1]]),
        "summary": run("historical", rows, "summary"),
    }, separators=(",", ":"), allow_nan=False))

if __name__ == "__main__":
    main()
