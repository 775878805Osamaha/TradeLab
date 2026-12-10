"""Optional acceptance using private pinned AHV and native-origin ICT inputs.

Print only aggregate receipts and hashes. Never write source, feeds, fills,
or raw strategy state. The tested mode pins allow_future=False; the existing
TradingView historical-parity tools keep their separate execution profile.
"""
from argparse import ArgumentParser
from hashlib import sha256
import json
from math import ceil
from pathlib import Path
from random import Random
from resource import RUSAGE_SELF, getrusage
from statistics import median
from tempfile import TemporaryDirectory
from time import perf_counter, process_time

from ahv10_acceptance import checked_bytes, native_inputs
from ahv10_native_extension import load_extension
from ahv10_state_receipt import runtime_fingerprint
from ict_historical_stage13 import BTC, MARKET_SHA, MODELS, SOURCE_HASHES, load_market
from pine_equity_sizing import EquityPercentSizing
from pine_frontend import PineError
from pine_margin import MarginPolicy
from pine_native_strategy_logs import read_native_strategy_logs
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime
from pine_stage12_native_sources import render
from runtime_probe.contract import encode, to_wire


def _digest(tick, receipt, drawings):
    return sha256(encode(to_wire((tick, receipt, drawings)))).hexdigest()


def load_ahv(fixture_dir, extension, source_path, *, input_resolver=native_inputs):
    """Use frozen contexts and native settings, omitting a future viewport."""
    raw = checked_bytes(source_path, "source")
    source = raw.decode()
    workbook = "Native_AHV10_Official_Strategy_Report.xlsx"
    inputs = input_resolver(checked_bytes(fixture_dir / workbook, workbook), source)
    observer = "Native_AHV10_Observer_297.csv"

    def convert(seq):
        return tuple(Bar(v.start, v.end, *map(float, (v.open, v.high, v.low, v.close, v.volume)))
                     for v in seq)

    bars, higher = map(convert, load_extension(fixture_dir, extension, gold=True))
    peer = convert(load_extension(fixture_dir, extension, gold=False)[0])
    meta = read_native_strategy_logs(checked_bytes(fixture_dir / observer, observer),
                expected_edges=[(bar.time, bar.time_close) for bar in bars[5913:6210]])
    profile = {
        "observed_feeds": {(meta.symbol, meta.timeframe): bars, (meta.symbol, "120"): higher,
                           ("OANDA:XAGUSD", "60"): peer},
        "inputs": inputs, "chart_standard": True, "symbol_type": "commodity",
        "exchange_timezone": meta.exchange_timezone, "symbol_mintick": float(meta.tick_size),
        "symbol_pointvalue": float(meta.point_value), "verified_protective_stop_grid": True,
        "diagnostic_equity_sizing": EquityPercentSizing(100, meta.quantity_step),
        "verified_bracket_limit_float_noise": True,
        "margin_policy": MarginPolicy(100, 100, meta.quantity_step, substep_clip="1",
                                      same_node_exit_priority="bracket"),
    }
    return bars, ReplayScript("ahv", source, profile), meta.symbol, meta.timeframe, sha256(raw).hexdigest()


def run_ahv(fixture_dir, extension, source_path, *, cold_only=False, progress=None, trace=False):
    bars, script, symbol, timeframe, source_sha = load_ahv(fixture_dir, extension, source_path)
    report = {"runtime_fingerprint": runtime_fingerprint(), "source_sha256": source_sha,
              "rows": len(bars), "execution": "causal_replay", "future_viewport_override": False}
    if cold_only:
        session = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe, max_checkpoints=0)
        samples, outputs = [], sha256()
        for _ in range(60):
            frame = session.forward()
            _, tick, receipt = frame.scripts[0]
            outputs.update(_digest(tick, receipt, session.drawings(script.key)).encode())
            start = perf_counter()
            session.seek(0)
            samples.append(perf_counter() - start)
        return report | _latency(samples) | {"cold_seek_count": len(samples),
                  "output_sha256": outputs.hexdigest(), "peak_rss_kib": getrusage(RUSAGE_SELF).ru_maxrss}

    model = PineRuntime(script.source, chart_symbol=symbol, chart_timeframe=timeframe,
                        audit_strategy=True, allow_future=False, **script.options)
    start, start_cpu = perf_counter(), process_time()
    reference, closes, fills = {}, 0, 0
    for i, bar in enumerate(bars, 1):
        model.chart_meta["chart.right_visible_bar_time"] = bar.time
        tick = model.step(bar, mode="replay", dataset_last=i == len(bars))
        receipt = model.last_strategy_receipt
        reference[i] = _digest(tick, receipt, model.drawings.visible() if model.drawings else [])
        closes += len(receipt.post_fill.new_closed)
        fills += len(receipt.post_fill.fills)
        if progress and not i % 1000:
            progress(f"oracle: {i}/{len(bars)}")
    wall, cpu = perf_counter() - start, process_time() - start_cpu
    del model
    rng = Random(167)
    targets = list(range(1, 129)) + [256, 255, 300, 1200, 1193, 3200, 3199, 6000,
                                     5999, 8200, 8193, 10000, 9997, len(bars)]
    targets.extend(rng.randrange(len(bars) - 100, len(bars) + 1) for _ in range(28))
    session = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe,
                                 stride=256, max_checkpoints=8)
    start, start_cpu = perf_counter(), process_time()
    samples, seeks, processed = [], [], 0
    for t in targets:
        prior = session.cursor
        lap = perf_counter()
        frame = session.seek(t)
        samples.append(perf_counter() - lap)
        _, tick, receipt = frame.scripts[0]
        candidate = _digest(tick, receipt, session.drawings(script.key))
        if candidate != reference[t]:
            raise ValueError(f"checkpoint output differs from uninterrupted causal Replay at cursor {t}")
        processed += frame.processed_bars
        if trace:
            # Only bar ordinals/measurement metadata, never output or prices.
            seeks.append({"prior_cursor": prior, "target": t,
                          "start_cursor": t - frame.processed_bars,
                          "checkpoint_cursor": frame.checkpoint_cursor,
                          "processed_bars": frame.processed_bars,
                          "elapsed_ms": 1000 * samples[-1],
                          "cache": list(session.checkpoint_cache)})
        if progress and t >= 300 and len(samples) <= 142:
            progress(f"checkpoint comparisons: {len(samples)}/{len(targets)}")
    return report | _latency(samples) | ({"seek_trace": seeks} if trace else {}) | {
        "comparison_scope": "checkpointed against uninterrupted causal runtime; not native Replay",
        "closed_operations": closes, "fills": fills, "checkpoint_comparisons": len(targets),
        "matches": len(targets), "processed_bars_for_seeks": processed,
        "oracle_wall_seconds": wall, "oracle_cpu_seconds": cpu,
        "seek_wall_seconds": perf_counter() - start, "seek_cpu_seconds": process_time() - start_cpu,
        "oracle_output_sha256": sha256("".join(reference.values()).encode()).hexdigest(),
        "checkpoint_cache": session.checkpoint_cache, "peak_rss_kib": getrusage(RUSAGE_SELF).ru_maxrss,
    }


def _latency(samples):
    times = sorted(samples)
    return {"median_ms": 1000 * median(times), "p95_ms": 1000 * times[ceil(.95 * len(times)) - 1],
            "p99_ms": 1000 * times[ceil(.99 * len(times)) - 1]}


def run_ict(market):
    if sha256(market).hexdigest() != MARKET_SHA:
        raise ValueError("pinned native market input changed")
    feeds = load_market(market)
    bars = feeds[BTC, "5"]
    ends = {}
    with TemporaryDirectory() as temp:
        path = Path(temp)
        render(path)
        for model in MODELS:
            raw = (path / MODELS[model][0]).read_bytes()
            digest = sha256(raw).hexdigest()
            if digest != SOURCE_HASHES[model]:
                raise ValueError("pinned native observer changed")
            opts = dict(feeds=feeds, chart_standard=True, symbol_mintick=.01, symbol_pointvalue=1,
                        exchange_timezone="Etc/UTC", statement_budget=100_000 if model=="forever" else 10_000)
            session = PineReplaySession(bars, [ReplayScript(model, raw.decode(), opts)],
                                        symbol=BTC, timeframe="5")
            try:
                session.forward()
            except PineError as err:
                if session.cursor or "unoffset higher-timeframe lookahead" not in str(err):
                    raise
                ends[model] = {"source_sha256": digest, "rows_available": len(bars),
                               "committed_cursor": session.cursor, "reason": str(err)}
            else:
                raise ValueError("expected an explicit causal lookahead rejection to match the baseline")
    return {"runtime_fingerprint": runtime_fingerprint(), "market_sha256": MARKET_SHA, "rejected": ends}


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    ahv = commands.add_parser("ahv")
    for name in ("fixtures", "extension", "source"):
        ahv.add_argument(name, type=Path)
    ahv.add_argument("--cold-only", action="store_true", help="profile seek-to-zero using real frozen feeds")
    ahv.add_argument("--trace", action="store_true", help="include per-seek ordinals, elapsed time and checkpoint use")
    ict = commands.add_parser("ict")
    ict.add_argument("market", type=Path)
    args = parser.parse_args()
    if args.command == "ahv":
        import sys
        result = run_ahv(args.fixtures, args.extension, args.source, cold_only=args.cold_only, trace=args.trace,
                         progress=lambda line: print(line, file=sys.stderr, flush=True))
    else:
        result = run_ict(args.market.read_bytes())
    print(json.dumps(result, indent=2, sort_keys=True))
