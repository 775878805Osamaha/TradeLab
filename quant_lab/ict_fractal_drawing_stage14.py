"""Fractal drawing receipts: native historical geometry; local style/lifecycle/rollback.

The Pine Lines and boxes docs expose coordinate getters, not a complete native
style or mutation tape. Keep those evidence claims separate:
https://www.tradingview.com/pine-script-docs/visuals/lines-and-boxes/
https://www.tradingview.com/pine-script-docs/language/execution-model/
"""
from collections import Counter
from dataclasses import replace
from hashlib import sha256
from time import perf_counter
import argparse
import json
import re
from pathlib import Path

from ict_fractal_drawing_stage13 import DRAWING_SHA, rows, source
from ict_historical_stage13 import BTC, END, HR, MARKET_SHA, START, STEP, _messages, load_market
from pine_drawings import PineDrawingStore
from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_frontend import PineError
from pine_primitives import PineColor
from pine_runtime import Bar, PineRuntime


KINDS = {"line", "box", "label"}
COLORS = {"color", "bgcolor", "border_color", "textcolor", "text_color"}


def opacity_byte(color):
    """RGBA alpha byte, or None for Pine na (absence, not transparent paint)."""
    if color is None:
        return None
    if isinstance(color, str) and re.fullmatch(r"#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?", color):
        rgb = int(color[1:], 16)
        return rgb & 255 if len(color) == 9 else 255
    if isinstance(color, str) and re.fullmatch(r"color\.[a-z]+", color):
        return 255
    raise ValueError("drawing receipt requires a Pine color")


def _renderable(kind, p):
    # Hidden IDs are still part of the lifecycle and are not GC by being hidden.
    if kind == "label":
        return p["x"] is not None and (p["y"] is not None or p["yloc"] != "yloc.price")
    fields = ("x1", "y1", "x2", "y2") if kind == "line" else ("left", "top", "right", "bottom")
    a, b, c, d = (p[n] for n in fields)
    return None not in (a, b, c, d) and (a, b) != (c, d)


class TickDrawingReceipt(PineDrawingStore):
    """Capture this execution's real store mutations without reading a truncated tape."""
    def __init__(self, **limits):
        super().__init__(**limits)
        self.tick_events = None

    def _event(self, action, ref, bar_index, values=None):
        super()._event(action, ref, bar_index, values)
        if self.tick_events is not None:
            self.tick_events.append({"action": action, "id": ref.id, "kind": ref.kind,
                                     "bar_index": bar_index, "values": dict(values or {})})

    def observed_step(self, runtime, bar, **kwargs):
        self.tick_events = []
        try:
            output = runtime.step(bar, **kwargs)
            return output, tuple(self.tick_events)
        finally:
            # No provisional events are emitted after a failed step.
            self.tick_events = None


class Timeline:
    """Independent reducer for active IDs, alias-independent comparison, and style witnesses."""
    def __init__(self):
        self.active = {}
        self.ordinal = Counter()
        self.high_water = 0

    def fork(self):
        other = type(self)()
        other.active = self.active.copy()
        other.ordinal = self.ordinal.copy()
        other.high_water = self.high_water
        return other

    def apply(self, events, bar_index):
        canonical = []
        for raw in events:
            action, kind, ident = (raw[name] for name in ("action", "kind", "id"))
            payload = dict(raw["values"])
            if (kind not in KINDS or type(ident) is not int or ident <= 0
                    or raw["bar_index"] != bar_index):
                raise ValueError("invalid mutation kind, ID, or tick index")
            parent = None
            if action in {"new", "copy"}:
                if ident <= self.high_water:
                    raise ValueError("drawing ID allocated twice or out of order")
                self.high_water = ident
                if action == "copy":
                    source_record = self.active.get(payload.pop("source_id", None))
                    if source_record is None or source_record[0] != kind or source_record[3] != payload:
                        raise ValueError("copy has no live parent or differs from its fields")
                    parent = source_record[1]
                self.ordinal[kind] += 1
                ord_ = self.ordinal[kind]
                self.active[ident] = (kind, ord_, bar_index, payload)
            else:
                item = self.active.get(ident)
                if item is None or item[0] != kind:
                    raise ValueError("drawing mutation has no matching active ID")
                _, ord_, created, fields = item
                if action in {"delete", "gc"}:
                    if payload:
                        raise ValueError("terminal drawing mutation has style or geometry data")
                    if action == "gc" and ident != next(i for i, r in self.active.items() if r[0] == kind):
                        raise ValueError("GC did not evict the oldest ID of that kind")
                    del self.active[ident]
                elif action == "set":
                    if not payload or not payload.keys() <= fields.keys():
                        raise ValueError("unknown or empty drawing update")
                    self.active[ident] = (kind, ord_, created, {**fields, **payload})
                else:
                    raise ValueError("unknown drawing mutation")
            for key in COLORS & payload.keys():
                opacity_byte(payload[key])
            for key in {"width", "border_width"} & payload.keys():
                if type(payload[key]) is not int or payload[key] < (key == "width"):
                    raise ValueError("invalid stroke width")
            canonical.append((action, kind, ord_, parent, payload))
        return canonical

    def visible(self):
        return [{"id": ident, "kind": kind, "created_at": created, **fields}
                for ident, (kind, _ordinal, created, fields) in self.active.items()
                if _renderable(kind, fields)]

    def checked(self, store):
        if self.visible() != store.visible():
            raise ValueError("incremental lifecycle does not reproduce visible drawing state")
        for kind in KINDS:
            if tuple(ref.id for ref in store.all(kind)) != tuple(
                ident for ident, rec in self.active.items() if rec[0] == kind
            ):
                raise ValueError("hidden/visible drawing identity set disagrees with lifecycle")


def _engine(program, feeds, *, allow_future, inputs=None):
    runtime = PineRuntime(program, feeds=feeds, allow_future=allow_future, chart_symbol=BTC, inputs=inputs,
                          chart_timeframe="5", chart_standard=True, exchange_timezone="Etc/UTC")
    store = TickDrawingReceipt(**runtime.drawing_limits)
    runtime.drawings = store
    runtime.committed_drawings = store.snapshot()
    return runtime, store


def _counter(events, counts, alphas, widths, styles):
    for event in events:
        kind, action, payload = event["kind"], event["action"], event["values"]
        counts[f"{kind}.{action}"] += 1
        for key in COLORS & payload.keys():
            alpha = opacity_byte(payload[key])
            alphas[f"{kind}.{key}.{'na' if alpha is None else alpha}"] += 1
        for key in {"width", "border_width"} & payload.keys():
            widths[f"{kind}.{key}.{payload[key]}"] += 1
        for key in {"style", "border_style"} & payload.keys():
            styles[f"{kind}.{key}.{payload[key]}"] += 1


def _hist(program, feeds, native_drawings, inputs=None):
    if sha256(native_drawings).hexdigest() != DRAWING_SHA:
        raise ValueError("native drawing receipt digest mismatch")
    native = rows(_messages(native_drawings))
    runtime, store = _engine(program, feeds, allow_future=True, inputs=inputs)
    state = Timeline()
    counts, alphas, widths, styles = Counter(), Counter(), Counter(), Counter()
    logs = []
    shape_count = 0
    witnesses = Counter()
    canonical = sha256()
    for i, bar in enumerate(feeds[(BTC, "5")]):
        output, tick = store.observed_step(runtime, bar, dataset_last=False)
        normalized = state.apply(tick, i)
        logs.extend(output.logs)
        if START <= bar.time < END:
            state.checked(store)
            shape_count += len(store.visible())
            _counter(tick, counts, alphas, widths, styles)
            if inputs:
                for event in tick:
                    values = event["values"]
                    if (event["kind"], event["action"]) == ("line", "new") and (
                        values["color"], values["style"], values["width"]
                    ) == ("#11223380", "line.style_dotted", 3):
                        witnesses["line_dotted_width3_alpha128"] += 1
                    if (event["kind"], event["action"]) == ("box", "new") and values["bgcolor"] == "#44556640":
                        witnesses["box_background_alpha64"] += 1
            canonical.update(json.dumps(normalized, sort_keys=True, ensure_ascii=False,
                                        allow_nan=False, separators=(",", ":")).encode())
    candidate = rows(logs)
    if native != candidate:
        first = next(t for t in native if native[t] != candidate[t])
        raise ValueError(f"existing native historical coordinate parity changed on {first}")
    if inputs and (not witnesses["line_dotted_width3_alpha128"] or not witnesses["box_background_alpha64"]):
        raise ValueError("style intervention did not yield both configured witnesses")
    return {"native_geometry_bars": len(native), "local_lifecycle_bars": len(candidate),
            "local_renderable_object_instances": shape_count,
            "mutations_in_target_window": dict(counts), "color_alpha_histogram": dict(alphas),
            "stroke_width_histogram": dict(widths), "style_histogram": dict(styles),
            "configured_style_witnesses": dict(witnesses),
            "local_canonical_style_lifecycle_sha256": canonical.hexdigest(),
            "scope": "native geometry and label text; style/width/opacity/hidden IDs are local evidence only"}


def _inputs_at_sites(program, settings):
    """Resolve source input sites; never edit the script or match blank titles."""
    sites = {}
    for line, row in enumerate(program.splitlines(), 1):
        match = re.match(r"([A-Za-z_][A-Za-z_0-9]*)\s*=\s*(input\.[A-Za-z_]+)\(", row)
        if match and match[1] in settings:
            if match[1] in sites:
                raise ValueError("drawing settings input site is ambiguous")
            sites[match[1]] = f"{line}:{match.start(2) + 1}"
    if sites.keys() != settings.keys():
        raise ValueError("drawing settings input site missing")
    return {site: settings[name] for name, site in sites.items()}


def configured_inputs(program):
    return _inputs_at_sites(program, {
        "stdDevColor": PineColor.hex("#11223380"),
        "stdDevStyle": "Dotted",
        "stdDevWidth": 3,
        "tSpotBullColor": PineColor.hex("#44556640"),
    })


def _chart_revision(bar, amount):
    # Controlled stress scenario, not a broker tick reconstruction. The
    # fractional observations remain inside the final OHLCV envelope.
    blend = lambda v: bar.open + amount * (v - bar.open)
    return replace(bar, high=blend(bar.high), low=blend(bar.low), close=blend(bar.close),
                   volume=bar.volume * amount)


def _hour_preview(prefix, chart_bar):
    start = chart_bar.time - chart_bar.time % HR
    chart_bar_set = [bar for bar in prefix if start <= bar.time < chart_bar.time] + [chart_bar]
    return Bar(start, start + HR, chart_bar_set[0].open, max(b.high for b in chart_bar_set),
               min(b.low for b in chart_bar_set), chart_bar.close, sum(b.volume for b in chart_bar_set))


def _realtime(program, feeds, live_bars):
    bars = feeds[(BTC, "5")]
    if not 1 <= live_bars <= 96 or len(bars) <= live_bars:
        raise ValueError("invalid controlled realtime window length")
    warm = len(bars) - live_bars
    clean, clean_store = _engine(program, feeds, allow_future=True)
    revised, revised_store = _engine(program, feeds, allow_future=True)
    clean_bank, revised_bank = Timeline(), Timeline()
    for i, bar in enumerate(bars[:warm]):
        for runtime, store, bank in ((clean, clean_store, clean_bank), (revised, revised_store, revised_bank)):
            _, events = store.observed_step(runtime, bar, dataset_last=False)
            bank.apply(events, i)
    clean_bank.checked(clean_store)
    revised_bank.checked(revised_store)

    # Warm-up intentionally uses the archived historical diagnostic semantics.
    # Realtime requests follow an explicit causal observation per revision.
    context = RequestContext("realtime")
    hour = FeedIdentity(BTC, HR)
    provisional_mutations = 0
    final_mutations = Counter()
    alphas, widths, styles = Counter(), Counter(), Counter()
    for i, bar in enumerate(bars[warm:], warm):
        prefix = bars[max(0, i - 11):i]
        for part, elapsed in ((0.0, 1), (0.5, STEP // 2)):
            draft = _chart_revision(bar, part)
            preview = _hour_preview(prefix, draft)
            observation = RequestObservation(bar.time + elapsed, {hour: preview})
            _, events = revised_store.observed_step(revised, draft, mode="realtime", confirmed=False,
                                                  request_context=context, request_observation=observation)
            provisional = revised_bank.fork()
            provisional.apply(events, i)
            provisional.checked(revised_store)
            provisional_mutations += len(events)
        preview = {} if bar.time_close % HR == 0 else {hour: _hour_preview(prefix, bar)}
        observation = RequestObservation(bar.time_close, preview)
        clean_out, clean_tick = clean_store.observed_step(clean, bar, mode="realtime",
                                                           request_context=context, request_observation=observation)
        revised_out, revised_tick = revised_store.observed_step(revised, bar, mode="realtime",
                                                               request_context=context, request_observation=observation)
        if (clean_bank.apply(clean_tick, i) != revised_bank.apply(revised_tick, i)
                or clean_out != revised_out):
            raise ValueError(f"provisional revisions altered committed drawing state or output at {bar.time}")
        clean_bank.checked(clean_store)
        revised_bank.checked(revised_store)
        _counter(revised_tick, final_mutations, alphas, widths, styles)
    return {
        "tested_closes": live_bars, "staged_open_updates": 2 * live_bars,
        "provisional_mutations": provisional_mutations, "committed_mutations": dict(final_mutations),
        "opacity_witnesses": dict(alphas), "width_witnesses": dict(widths), "style_witnesses": dict(styles),
        "scope": "controlled local two-revision-versus-direct-close comparison; no observed native ticks, no TradingView live claim",
    }


def replay_guard(program, feeds):
    runtime, store = _engine(program, feeds, allow_future=False)
    bar = feeds[(BTC, "5")][0]
    try:
        store.observed_step(runtime, bar, mode="replay", dataset_last=False,
                            request_context=RequestContext("replay", "fractal-receipt", "primary"))
    except (PineError, ValueError) as exc:
        if "lookahead" not in str(exc) or "future" not in str(exc) or runtime.count:
            raise
        return {"causal_replay": "blocked by unoffset HTF lookahead_on", "committed_bars": 0}
    raise ValueError("strict Replay unexpectedly accepted the unoffset historical Fractal lookahead")


def run(market, native_drawings, *, historical=True, realtime=0, configured=False):
    if sha256(market).hexdigest() != MARKET_SHA:
        raise ValueError("market fixture digest mismatch")
    feeds = load_market(market)
    program = source()
    started = perf_counter()
    result = {"native_market_sha256": MARKET_SHA, "native_geometry_sha256": DRAWING_SHA,
              "observer_sha256": sha256(program.encode()).hexdigest(),
              "replay_guard": replay_guard(program, feeds)}
    if historical:
        result["historical"] = _hist(program, feeds, native_drawings)
    if configured:
        result["configured_local_styles"] = _hist(program, feeds, native_drawings, configured_inputs(program))
    if realtime:
        result["controlled_local_realtime"] = _realtime(program, feeds, realtime)
    result["elapsed_seconds"] = round(perf_counter() - started, 3)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("market", type=Path)
    parser.add_argument("native_geometry", type=Path)
    parser.add_argument("--realtime", type=int, default=0, help="test N final sealed bars with local staged revisions")
    parser.add_argument("--configured", action="store_true", help="test changed style inputs on the unchanged observer source")
    parser.add_argument("--no-historical", action="store_true")
    args = parser.parse_args()
    if args.no_historical and not (args.realtime or args.configured):
        parser.error("select historical and/or controlled realtime")
    print(json.dumps(run(args.market.read_bytes(), args.native_geometry.read_bytes(),
                         historical=not args.no_historical, realtime=args.realtime, configured=args.configured),
                     indent=2, sort_keys=True))
