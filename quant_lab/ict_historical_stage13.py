"""Private same-origin ICT historical parity over independent native feed logs."""
from collections import Counter
from decimal import Decimal
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from time import perf_counter
import argparse
import csv
import io
import json
import resource
from statistics import median

from pine_frontend import PineError
from pine_graph import DEFAULT_PERSISTENT_CELLS, check_cell_budget
from pine_graph_receipt import describe_persistent_graph
from pine_model_audit import log_rows
from pine_runtime import Bar, PineRuntime, valid_bar
from pine_stage12_native_sources import render

BTC, ETH = "BINANCE:BTCUSDT", "BINANCE:ETHUSDT"
ORIGIN, START, END = 1793577600000, 1796688000000, 1796860800000
STEP, HR = 300_000, 3_600_000
MARKET_SHA = "8963a3097c5cf562937809bfbe9a10212c49b8f1962a3f40ac25eeadf7e32fab"
MODELS = {
    "forever": ("Forever_Historical.pine", "74d70162bbcad5207728ba20a3c0f93983931a0d8af29e3ce800651d8645a46d", 180),
    "fractal": ("Fractal_Bullish.pine", "b66494ee485ea0443d2d0a85bcd5af136a8d9163d271a6f1555ee4ccae8b2f0e", 78),
}
SOURCE_HASHES = {
    "forever": "bfe9eb375b970f13ca28d1a51a2072522f5efd5c506a27bd0122d3e02c19fdc8",
    "fractal": "bc2e189b0a0dd2b3af98b8028b9a7d7d630433fd0eb08d17fd0683a23127b8af",
}


def _messages(raw):
    r = csv.DictReader(io.StringIO(raw.decode("utf-8-sig"), newline=""))
    if r.fieldnames != ["Date", "Message"]:
        raise ValueError("expected original TradingView Pine Logs CSV")
    for row in r:
        if set(row) != {"Date", "Message"} or not all(row.values()):
            raise ValueError("bad native log row")
        yield row["Message"]


def _record(s, width):
    fields = s.split(",")
    if len(fields) != 7:
        raise ValueError("bad OHLCV schema")
    item = Bar(int(fields[0]), int(fields[1]), *map(float, fields[2:]))
    if not valid_bar(item) or item.time_close - item.time != width or item.time % width:
        raise ValueError("bad native OHLCV geometry or edges")
    return item


def load_market(raw, origin=ORIGIN, end=END):
    """Parse complete and aligned independent native chart/peer/request feeds."""
    if type(origin) is not int or type(end) is not int or end <= origin or origin % HR or end % HR:
        raise ValueError("expected a fixed aligned UTC range")
    rows = iter(_messages(raw))
    header = ["MD13META", BTC, "5", str(origin), ETH, "Etc/UTC", "0.01"]
    if next(rows, "").split("|") != header:
        raise ValueError("native market metadata or origin mismatch")
    btc5, eth5, btc60, eth60 = [], [], {}, {}
    for msg in rows:
        fields = msg.split("|")
        if fields[0] == "MD13END":
            if fields != ["MD13END", str((end-origin)//STEP), str(end)] or next(rows, None) is not None:
                raise ValueError("native market terminal receipt mismatch")
            break
        if not (fields[0] == "MD13" and (len(fields) == 3 or
                (len(fields) == 2 and origin+(len(btc5)+1)*STEP == end))):
            raise ValueError("bad native market row packing")
        for chunk in fields[1:]:
            x = chunk.split("/")
            if len(x) != 4:
                raise ValueError("bad native market channels")
            a, b, c, d = (_record(v,w) for v,w in zip(x,(STEP,STEP,HR,HR)))
            t = origin + len(btc5)*STEP
            if not (t < end and a.time == b.time == t and c.time == d.time == t-t%HR):
                raise ValueError("native market contains a gap, duplicate or unaligned requested candle")
            for dictionary, value in ((btc60,c),(eth60,d)):
                if dictionary.setdefault(value.time,value) != value:
                    raise ValueError("inconsistent native sealed hourly OHLCV")
            btc5.append(a)
            eth5.append(b)
    else:
        raise ValueError("native capture missing terminal receipt")
    if len(btc5) != (end-origin)//STEP:
        raise ValueError("native market candle count mismatch")
    for five, hourly in ((btc5,btc60),(eth5,eth60)):
        for i,h in enumerate(hourly.values()):
            block=five[i*12:(i+1)*12]
            if (h.open,h.high,h.low,h.close)!=(block[0].open,max(b.high for b in block),
                    min(b.low for b in block),block[-1].close) or abs(h.volume-sum(b.volume for b in block)) > max(1e-7,1e-12*h.volume):
                raise ValueError(f"native sealed hour disagrees with independent 5m aggregation at {h.time}")
    return {(BTC,"5"):btc5,(ETH,"5"):eth5,(BTC,"60"):list(btc60.values()),(ETH,"60"):list(eth60.values())}


def events(messages, model):
    out={}
    for msg in messages:
        x=msg.split("|")
        if model=="forever":
            if x[:4] != ["OMXICT1","forever",BTC,"5m"] or len(x)!=7:
                raise ValueError("wrong Forever event channel")
            t=int(x[4]); edge=int(x[5])
            parsed=log_rows([msg])[(t,"OMXICT1")]
        else:
            if len(x)!=8 or x[:4]!=["OMXFR12",BTC,"5",str(ORIGIN)] or x[6]!="0":
                raise ValueError("wrong Fractal event channel, origin or observer error")
            t=int(x[4]); edge=int(x[5]); parsed=[]
            slots=set()
            for word in x[7].split(";"):
                if not word: continue
                k,a,lo,hi=word.split(",")
                slot=int(k)
                if not 0<=slot<16 or slot in slots:
                    raise ValueError("bad Fractal event slot")
                slots.add(slot)
                parsed.append((slot & 1, slot//2, int(a), Decimal(lo), Decimal(hi)))
        if t in out or not START<=t<END or (t-START)%STEP or edge!=t+STEP:
            raise ValueError("bad event candle edge or duplicate")
        if any(not lo.is_finite() or not hi.is_finite() or lo>hi or anchor>t
               for _,_,anchor,lo,hi in parsed):
            raise ValueError("bad event anchor or levels")
        out[t]=parsed
    if list(out)!=list(range(START,END,STEP)):
        raise ValueError("event series not full ordered window")
    return out


def differences(ref, got):
    if ref.keys()!=got.keys():
        raise ValueError("comparison requires identical bar grid")
    exact=extra=missing=0
    first=None
    order_only=0
    for t in ref:
        a,b=ref[t],got[t]
        a_count,b_count=Counter(a),Counter(b)
        exact+=sum((a_count & b_count).values())
        extra+=sum((b_count-a_count).values())
        missing+=sum((a_count-b_count).values())
        if a!=b:
            if first is None:
                first={"time":t,"reference":a,"local":b}
            order_only+=a_count==b_count
    return dict(exact=exact, extra=extra, missing=missing, order_only=order_only,
                first_difference=first, passed=first is None)


def verify_forever_origin(original, repeated):
    """Prove the repeat's observed first-loaded candle and unchanged ordered events."""
    if sha256(original).hexdigest()!=MODELS["forever"][1]:
        raise ValueError("pinned original Forever reference changed")
    candidate=list(_messages(repeated))
    if not candidate or candidate[0]!=f"F13ORIGIN|{BTC}|5|{ORIGIN}|{ETH}|60":
        raise ValueError("native Forever first bar or peer conflict")
    result=differences(events(_messages(original),"forever"),events(candidate[1:],"forever"))
    if not result["passed"] or result["exact"]!=MODELS["forever"][2]:
        raise ValueError("native Forever repeat did not reproduce its original tuples")
    return {**result,"native_origin_ms":ORIGIN,"repeat_sha256":sha256(repeated).hexdigest()}


def run(market, native, model, *, profile=False, graph_cell_budget=None,
        graph_journal=False, compact_storage=False, indexed_graph=False,
        pack_graph_leaves=False, on_graph_receipt=None):
    if type(graph_journal) is not bool:
        raise ValueError("graph_journal must be bool")
    if type(compact_storage) is not bool:
        raise ValueError("compact_storage must be bool")
    if type(indexed_graph) is not bool or indexed_graph and not graph_journal:
        raise ValueError("incremental graph validation requires graph journal")
    if type(pack_graph_leaves) is not bool or pack_graph_leaves and not indexed_graph:
        raise ValueError("pack_graph_leaves requires indexed_graph and bool")
    if on_graph_receipt is not None and (model != "forever" or not callable(on_graph_receipt)):
        raise ValueError("graph receipt callback requires Forever and a callable")
    if graph_cell_budget is not None and model != "forever":
        raise ValueError("graph override only allowed for the isolated pinned Forever replay")
    budget = (DEFAULT_PERSISTENT_CELLS if graph_cell_budget is None
              else check_cell_budget(graph_cell_budget))
    name, ref_hash, expected_count=MODELS[model]
    if sha256(native).hexdigest()!=ref_hash:
        raise ValueError("pinned native event reference changed")
    if sha256(market).hexdigest()!=MARKET_SHA:
        raise ValueError("pinned native market input changed")
    feeds=load_market(market)
    ref=events(_messages(native),model)
    if sum(map(len,ref.values()))!=expected_count:
        raise ValueError("unexpected native event count")
    with TemporaryDirectory() as d:
        render(Path(d))
        source=(Path(d)/name).read_bytes()
    if sha256(source).hexdigest()!=SOURCE_HASHES[model]:
        raise ValueError("pinned native observer changed")
    compile_started=perf_counter()
    engine=PineRuntime(source.decode(),feeds=feeds,allow_future=True,chart_symbol=BTC,chart_timeframe="5",
                       chart_standard=True,symbol_mintick=.01,symbol_pointvalue=1,
                       exchange_timezone="Etc/UTC",statement_budget=100_000 if model=="forever" else 10_000,
                       persistent_cell_budget=budget, object_mutation_journal=graph_journal,
                       compact_object_storage=compact_storage, incremental_graph_validation=indexed_graph,
                       compact_graph_leaf_packets=pack_graph_leaves)
    setup_seconds=perf_counter()-compile_started
    logs=[]
    samples=[]
    snapshots=[]
    statements=[]
    graph_peak=None
    cached_walks=0
    reused_packets=reshaped_packets=0
    begin=perf_counter()
    graph_guard_crossed=False

    def graph_receipt(label):
        if on_graph_receipt is not None:
            elapsed = perf_counter() - begin
            rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
            state = describe_persistent_graph(engine.persistent, cell_budget=budget)
            on_graph_receipt(dict(label=label, committed_bars=engine.count,
                                  elapsed_seconds=elapsed, peak_process_rss_kib_linux=rss, **state))

    for i, chart in enumerate(feeds[(BTC,"5")]):
        sampled=profile and i%128==0
        engine.measure_operations=sampled or model=="forever"
        if sampled:
            started=perf_counter()
        try:
            r=engine.step(chart,mode="historical",dataset_last=False)
        except PineError as exc:
            if model != "forever":
                raise
            graph_receipt("last-committed")
            raise PineError(f"Forever candle {i} at {chart.time}; graph cap {budget}, "
                            f"prior committed peak {graph_peak}; {exc}") from exc
        if engine.measure_operations:
            ops = engine.last_operation_counts
            cached_walks+=bool(ops.get("journal_reused_graph_validation"))
            reused_packets+=ops.get("indexed_graph_reused_nodes",0)
            reshaped_packets+=ops.get("indexed_graph_reshaped_nodes",0)
            if graph_peak is None or ops["persistent_graph_cells"] > graph_peak["cells"]:
                graph_peak=dict(cells=ops["persistent_graph_cells"],
                                references=ops["persistent_graph_references"],
                                candle_index=i, open_ms=chart.time)
        if sampled:
            samples.append((perf_counter()-started)*1000)
            snapshots.append(engine.last_operation_counts["root_snapshot_seconds"]*1000)
            statements.append(engine.last_operation_counts["statements_charged"])
        logs.extend(r.logs)
        if on_graph_receipt is not None:
            if engine.count % 1024 == 0:
                graph_receipt("checkpoint")
            if not graph_guard_crossed and ops["persistent_graph_cells"] > DEFAULT_PERSISTENT_CELLS:
                graph_guard_crossed=True
                graph_receipt("first-above-app-limit")
    graph_receipt("completed")
    got=events(logs,model)
    receipt=dict(model=model, origin=ORIGIN, committed_bars=engine.count, compared_bars=len(ref),
                source_sha256=SOURCE_HASHES[model], native_event_sha256=ref_hash,
                native_market_sha256=sha256(market).hexdigest(),
                feed_counts={f"{s}/{f}":len(b) for (s,f),b in feeds.items()},
                local_event_sha256=sha256("\n".join(logs).encode()).hexdigest(),
                elapsed_seconds=round(perf_counter()-begin,3), **differences(ref,got))
    if model == "forever":
        receipt["persistent_graph"] = {"cell_budget":budget,
            "explicit_budget":graph_cell_budget is not None, "peak_committed":graph_peak}
    if compact_storage:
        receipt["compact_object_storage"]=True
    if graph_journal:
        receipt["object_mutation_journal"]={"enabled":True,"cached_graph_walks_observed":cached_walks}
    if indexed_graph:
        receipt["incremental_graph_validation"]={"observed_reused_packets":reused_packets,
                                                "observed_reshaped_packets":reshaped_packets,
                                                "compact_leaf_packets":pack_graph_leaves}
    if samples:
        values=sorted(samples)
        receipt["sampled_performance"]={
            "sample_every_bars":128, "samples":len(samples), "setup_seconds":round(setup_seconds,6),
            "step_median_ms":round(median(samples),6), "step_p95_ms":round(values[int(.95*(len(values)-1))],6),
            "step_p99_ms":round(values[int(.99*(len(values)-1))],6),
            "root_snapshot_median_ms":round(median(snapshots),6),
            "root_snapshot_fraction_of_sampled_wall":round(sum(snapshots)/sum(samples),6),
            "maximum_sampled_statements":max(statements), "peak_process_rss_kib_linux":resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        }
    return receipt


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("model",choices=MODELS)
    p.add_argument("market",type=Path)
    p.add_argument("native",type=Path)
    p.add_argument("--profile",action="store_true")
    p.add_argument("--graph-journal",action="store_true",help="opt-in shallow mutation transactions; graph limits remain enforced")
    p.add_argument("--indexed-graph",action="store_true",help="experimental transactional reachability index; requires --graph-journal")
    p.add_argument("--pack-graph-leaves",action="store_true",
                   help="experimental packed scalar-only adjacency packets; requires --indexed-graph")
    p.add_argument("--compact-storage",action="store_true",help="opt into fixed-layout UDT backing storage")
    p.add_argument("--graph-receipts",type=Path,
                   help="write structural receipts to a new private JSONL file (affects profiling)")
    p.add_argument("--origin-repeat",type=Path,help="also verify dedicated native origin capture for Forever")
    p.add_argument("--graph-cell-budget",type=int,
                   help="explicit bounded persistent graph cap for isolated offline Forever parity only")
    a=p.parse_args()
    if a.indexed_graph and not a.graph_journal:
        p.error("--indexed-graph requires --graph-journal")
    if a.pack_graph_leaves and not a.indexed_graph:
        p.error("--pack-graph-leaves requires --indexed-graph")
    if a.origin_repeat is not None and a.model!="forever":
        p.error("--origin-repeat is for Forever only")
    if a.graph_cell_budget is not None:
        if a.model != "forever":
            p.error("--graph-cell-budget is for Forever only")
        try:
            check_cell_budget(a.graph_cell_budget)
        except PineError as exc:
            p.error(str(exc))
    if a.graph_receipts is not None and a.model != "forever":
        p.error("--graph-receipts is for Forever only")
    native=a.native.read_bytes()
    origin=verify_forever_origin(native,a.origin_repeat.read_bytes()) if a.origin_repeat else None
    def run_selected(callback=None):
        return run(a.market.read_bytes(),native,a.model,profile=a.profile,
                   graph_cell_budget=a.graph_cell_budget,graph_journal=a.graph_journal,
                   compact_storage=a.compact_storage,indexed_graph=a.indexed_graph,
                   pack_graph_leaves=a.pack_graph_leaves,on_graph_receipt=callback)
    if a.graph_receipts is not None:
        with a.graph_receipts.open("x", encoding="utf-8") as output:
            def log_graph(row):
                output.write(json.dumps(row, sort_keys=True)+"\n")
                output.flush()
            result=run_selected(log_graph)
    else:
        result=run_selected()
    if origin is not None:
        result["native_origin_proof"]=origin
    print(json.dumps(result,indent=2,default=str))
    raise SystemExit(not result["passed"])
