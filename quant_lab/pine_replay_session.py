"""Offline causal replay with bounded in-process checkpoints.

A session owns a fixed market universe and immutable source bars. Direct
host code may attach an owner-only durable store; no checkpoint file or path
is accepted from scripts or the wire. A symbol/resolution change must open a
new session with that dataset and an independently chosen cursor.
"""
from collections import deque
from copy import copy, deepcopy
from dataclasses import dataclass
from gc import get_referents
from itertools import islice
from sys import getsizeof
from time import monotonic
from types import FunctionType, MappingProxyType, MethodType, ModuleType
from weakref import ref

from pine_feed_context import RequestContext
from pine_frontend import PineError, compile_pine
from pine_mtf import FixedTimeframeFeed
from pine_runtime import PineRuntime, valid_bar
from pine_session_feed import ObservedTimeframeFeed


def _sealed(feed):
    return type(feed) is FixedTimeframeFeed or (
        type(feed) is ObservedTimeframeFeed and feed._value_prefix is None)


def _backbone(feed):
    return (feed.samples, feed._opens) + ((feed._closes,) if type(feed) is ObservedTimeframeFeed else ())


def _fork_engine(engine):
    """Fork an owned runtime without duplicating frozen feeds/drawing traces."""
    memo = {id(engine.program): engine.program, id(engine._plot_owner): engine._plot_owner}
    for feed in engine.feeds.values():
        memo[id(feed)] = feed
    # Requested raw arrays and transformed Heikin-Ashi rows are fully
    # materialized from the sealed source, never appended to. Reuse them;
    # deepcopy of their records at every anchor otherwise scales with the
    # whole input timeline, even when saving the first few confirmed bars.
    for feed in engine.remote_series.values():
        if _sealed(feed):
            memo[id(feed)] = feed
    for attr in ("drawings", "tables"):
        store = getattr(engine, attr)
        if store is not None:
            memo[id(store)] = store.clone()
            committed = getattr(engine, "committed_" + attr)
            if committed is not None:
                memo[id(committed)] = committed
    for child, feed in engine.remote_contexts.values():
        memo[id(child)] = _fork_engine(child)
        if type(feed) is ObservedTimeframeFeed:
            # A calculated feed owns a mutable value prefix. Only its sealed
            # sample geometry is shared; deepcopy still clones the prefix.
            for backbone in (feed.samples, feed._opens, feed._closes):
                memo[id(backbone)] = backbone
    return deepcopy(engine, memo)


# Budget estimated retained checkpoint state, not active-runtime RSS. The
# frozen source data always owned by the session is excluded. Derived sealed
# feeds retained by one or more checkpoints are accounted for by identity.
_DEFAULT_CACHE_BYTES = 64 * 1024 * 1024


@dataclass(frozen=True)
class _CheckpointWeight:
    exclusive: int
    shared: tuple  # (identity, estimated bytes), never serialized

    @property
    def standalone(self):
        return self.exclusive + sum(size for _, size in self.shared)


def _retained_bytes(weights):
    unique = {}
    total = 0
    for weight in weights:
        total += weight.exclusive
        for identity, size in weight.shared:
            unique[identity] = max(unique.get(identity, 0), size)
    return total + sum(unique.values())


def _checkpoint_weight(engines, rows, limit, measured):
    permanent = set()
    projected, auxiliary = {}, {}
    runtimes = [runtime for _, runtime in engines]
    while runtimes:
        runtime = runtimes.pop()
        permanent.add(id(runtime.program))
        for feed in runtime.feeds.values():
            permanent.add(id(feed))
            permanent.update(map(id, _backbone(feed)))
        for feed in runtime.remote_series.values():
            if _sealed(feed):
                projected[id(feed)] = feed
        for child, feed in runtime.remote_contexts.values():
            runtimes.append(child)
            if type(feed) is ObservedTimeframeFeed:
                auxiliary.update((id(part), part) for part in _backbone(feed))
    # A calculated prefix shares geometry with either a permanent input or one
    # of the sealed derived feeds. Only a distinct geometry needs its own bill.
    for feed in projected.values():
        for part in _backbone(feed):
            auxiliary.pop(id(part), None)
    roots = {key: root for key, root in (projected | auxiliary).items() if key not in permanent}
    # Bill a whole projected bundle as a graph. Independently sizing each
    # field projection would count overlapping timing/price objects several
    # times. Distinct complete bundles remain conservatively separate.
    signature = tuple(sorted(roots))
    for key, (pointers, _) in list(measured.items()):
        if any(pointer() is None for pointer in pointers):
            del measured[key]
    cached = measured.get(signature)
    if cached is None:
        shared_size = _estimate(list(roots.values()), permanent.copy(), limit)
        # Weak identities prevent holding abandoned branches alive. Cache
        # only independently weak-referenceable sealed feed wrappers.
        if shared_size <= limit and all(key in projected for key in roots):
            measured[signature] = (tuple(ref(root) for root in roots.values()), shared_size)
    else:
        shared_size = cached[1]
    shared = ((signature, shared_size),) if roots else ()
    exclusive = (_estimate([engines, rows], permanent | roots.keys(), limit - shared_size)
                 if shared_size <= limit else 0)
    return _CheckpointWeight(exclusive, shared)



def _estimate(pending, seen, limit):
    total = 0
    while pending:
        obj = pending.pop()
        identity = id(obj)
        if identity in seen or isinstance(obj, (type, FunctionType, MethodType, ModuleType)):
            continue
        seen.add(identity)
        total += getsizeof(obj)
        if total > limit:
            return total
        if isinstance(obj, dict):
            pending.extend(obj.keys())
            pending.extend(obj.values())
        elif isinstance(obj, MappingProxyType):
            # Drawing/table COW snapshots frequently wrap backing dictionaries.
            # Charge the actual backing map rather than only the small proxy.
            pending.extend(get_referents(obj))
        elif isinstance(obj, (tuple, list, set, frozenset, deque)):
            pending.extend(obj)
        elif not isinstance(obj, (str, bytes, int, float, complex)):
            state = getattr(obj, "__dict__", None)
            if state is not None:
                pending.append(state)
            for cls in type(obj).__mro__:
                slots = cls.__dict__.get("__slots__", ())
                if isinstance(slots, str):
                    slots = (slots,)
                for name in slots:
                    if name not in {"__dict__", "__weakref__"}:
                        slot = getattr(obj, name, None)
                        if slot is not None:
                            pending.append(slot)
    return total


@dataclass(frozen=True)
class ReplayScript:
    key: str
    source: str
    # Options understood by PineRuntime, including authoritative sealed feeds.
    options: dict | None = None


@dataclass(frozen=True)
class ReplayFrame:
    cursor: int                 # closed bars consumed, zero before first bar
    time_close: int | None
    scripts: tuple              # (key, TickOutput, confirmed strategy receipt)
    processed_bars: int         # actual number of source rows evaluated
    checkpoint_cursor: int | None


@dataclass(frozen=True)
class CheckpointIndexProgress:
    """Host-only counts, never values or outcomes from unrevealed bars."""
    saved: int
    requested: int
    through: int
    processed_bars: int
    bytes_written: int
    reused: int = 0


class ReplayCancelled(PineError):
    pass


class PineReplaySession:
    """Own one causal replay timeline and up to four independent script instances.

    Dataset-last is fixed relative to the supplied series, not the moving
    cursor. In particular, this is not equivalent to calling a historical
    prefix API which marks the last bar of every prefix as dataset-last.
    """

    def __init__(self, bars, scripts, *, symbol, timeframe, stride=128, max_checkpoints=4,
                 request_context=None, checkpoint_cache_bytes=_DEFAULT_CACHE_BYTES,
                 checkpoint_store=None, _omit_intermediate_output=False):
        # Experimental host gate, deliberately not part of script/wire opts.
        if type(_omit_intermediate_output) is not bool:
            raise PineError("invalid Replay intermediate output flag")
        self._omit_intermediate_output = _omit_intermediate_output
        if type(stride) is not int or not 8 <= stride <= 8192:
            raise PineError("Replay checkpoint interval must be in 8..8192")
        if type(max_checkpoints) is not int or not 0 <= max_checkpoints <= 8:
            raise PineError("Replay checkpoint count must be in 0..8")
        if type(checkpoint_cache_bytes) is not int or not 0 <= checkpoint_cache_bytes <= 256 * 1024 * 1024:
            raise PineError("Replay checkpoint cache budget must be in 0..268435456 bytes")
        if type(symbol) is not str or not symbol or type(timeframe) is not str or not timeframe:
            raise PineError("Replay requires a symbol and timeframe")
        bars = tuple(islice(bars, 100_001))
        if not 0 < len(bars) <= 100_000 or any(not valid_bar(b) for b in bars):
            raise PineError("Replay requires 1..100000 valid closed bars")
        if any(a.time_close > b.time for a, b in zip(bars, bars[1:])):
            raise PineError("Replay source bars overlap or are unordered")
        scripts = tuple(islice(scripts, 5))
        if (not 0 < len(scripts) <= 4 or any(type(s) is not ReplayScript or
                type(s.key) is not str or not s.key for s in scripts) or
                len({s.key for s in scripts}) != len(scripts)):
            raise PineError("Replay requires 1..4 unique script keys")
        if request_context is not None and (type(request_context) is not RequestContext or request_context.mode != "replay"):
            raise PineError("a Replay session requires a Replay request context")
        if checkpoint_store is not None:
            from pine_replay_checkpoint_store import ReplayCheckpointStore
            from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
            if type(checkpoint_store) not in (ReplayCheckpointStore, ReplayCheckpointSegmentStore):
                raise PineError("durable Replay requires an owner-only host checkpoint store")
        self._durable = checkpoint_store
        self._provenance = None
        self._restore_status = ("origin", 0)
        self._request_context = request_context
        self._compiled = {}
        self._config = []
        for item in scripts:
            options = deepcopy(item.options or {})
            if not isinstance(options, dict) or any(type(key) is not str or key.startswith("_") or key in {
                    "allow_future", "chart_symbol", "chart_timeframe", "right_visible_bar_time",
                    "persistent_cell_budget", "audit_strategy", "object_mutation_journal"
            } for key in options):
                raise PineError("Replay cannot override session-owned runtime settings")
            if type(item.source) is not str:
                raise PineError("Replay script source must be text")
            if item.source not in self._compiled:
                self._compiled[item.source] = compile_pine(item.source)
            self._config.append((item.key, item.source, options))
        self._bars, self._symbol, self._timeframe = bars, symbol, timeframe
        self._stride, self._limit = stride, max_checkpoints
        self._cache_budget = checkpoint_cache_bytes
        self._checkpoints = {}
        self._checkpoint_weights = {}
        self._sealed_sizes = {}
        # Warm an unstepped seed once. Rewinding before the earliest retained
        # checkpoint must not re-parse or rebuild large immutable feeds.
        self._seed = self._new_engines()
        self._engine = tuple((key, _fork_engine(engine)) for key, engine in self._seed)
        self._cursor, self._rows = 0, ()
        self._position_valid = True
        self._speed, self._next, self._clock_seen = 1.0, None, None

    @property
    def cursor(self):
        return self._cursor

    @property
    def running(self):
        return self._next is not None

    @property
    def length(self):
        return len(self._bars)

    def _new_engines(self):
        return tuple((key, PineRuntime(source, chart_symbol=self._symbol, chart_timeframe=self._timeframe,
                                      audit_strategy=True, allow_future=False,
                                      _program=self._compiled[source], **opts))
                     for key, source, opts in self._config)

    @property
    def checkpoint_cache(self):
        """(retained checkpoint count, estimated bytes, configured byte cap)."""
        return len(self._checkpoints), _retained_bytes(self._checkpoint_weights.values()), self._cache_budget

    def _checkpoint(self, cursor, engines, rows, checkpoints, weights):
        if not self._limit or not self._cache_budget or cursor % self._stride or cursor in checkpoints:
            return
        weight = _checkpoint_weight(engines, rows, self._cache_budget, self._sealed_sizes)
        if weight.standalone > self._cache_budget:
            return
        # Keep old/new anchors spread across the series. Never evict the newest
        # retained anchor when a later candidate still fits by itself.
        keys = sorted((*checkpoints, cursor))
        considered = weights | {cursor: weight}
        while (len(keys) > self._limit or
               _retained_bytes(considered[k] for k in keys) > self._cache_budget):
            idx = min(range(len(keys) - 1), key=lambda i: keys[i + 1] - (keys[i - 1] if i else 0))
            keys.pop(idx)
        if cursor not in keys:
            return
        snapshot = tuple((key, _fork_engine(engine)) for key, engine in engines)
        for victim in set(checkpoints).difference(keys):
            del checkpoints[victim], weights[victim]
        checkpoints[cursor] = (snapshot, rows)
        weights[cursor] = weight

    @property
    def checkpoint_restore_status(self):
        """Most recent published anchor tier and rejected durable entry count."""
        return self._restore_status

    def _provenance_digest(self, cancelled):
        if self._provenance is None:
            from pine_replay_checkpoint import provenance
            self._provenance = provenance(self._bars, self._config, self._symbol, self._timeframe,
                                          self._request_context, cancelled=cancelled)
        return self._provenance

    def persist_checkpoint(self, *, cancelled=None):
        """Flush the current committed position explicitly; return bytes written.

        Disabled by default; the worker exposes it only if the trusted host
        enabled a private store. Rejected moves can never write a checkpoint.
        """
        from pine_replay_checkpoint import capture
        from pine_replay_checkpoint_codec import CheckpointCancelled
        if self._durable is None or not self._position_valid or not self.cursor:
            raise PineError("no committed durable Replay position is available")
        try:
            route = self._provenance_digest(cancelled)
            payload = capture(self.cursor, self._engine, self._rows, cancelled=cancelled)
            return self._durable.put(route, self.cursor, payload, cancelled=cancelled)
        except CheckpointCancelled as exc:
            raise ReplayCancelled("Replay checkpoint save cancelled") from exc

    def prepare_index(self, targets, *, authorized_through, cancelled=None, progress=None,
                      resume=False):
        """Compute closed checkpoints in an independent causal engine.

        The trusted development host must explicitly authorize the prefix.
        This is not a Replay editor command and must never be used to prewarm
        a protected test. Successful checkpoints from before cancellation
        remain individually valid. Resume skips rewriting only exact anchors
        that have passed authentication, provenance, and the full state restore.
        No live cursor, frame, clock, or engine is advanced here and no callback
        receives an evaluated outcome.
        """
        if (self._durable is None or type(authorized_through) is not int
                or not 1 <= authorized_through <= self.length or type(resume) is not bool
                or cancelled is not None and not callable(cancelled)
                or progress is not None and not callable(progress)):
            raise PineError("prewarm requires an owner-authorized prefix and a private store")
        count_limit = getattr(self._durable, "index_limit", self._durable.max_entries)
        targets = tuple(islice(targets, count_limit + 1))
        if (not targets or len(targets) > count_limit
                or any(type(t) is not int or not 1 <= t <= authorized_through for t in targets)
                or any(a >= b for a, b in zip(targets, targets[1:]))):
            raise PineError("prewarm targets must be ordered inside the authorized prefix and disk entry limit")
        if cancelled is not None and cancelled():
            raise ReplayCancelled("Replay index cancelled")
        lab = copy(self)
        lab._engine = tuple((key, _fork_engine(engine)) for key, engine in self._seed)
        lab._cursor, lab._rows, lab._position_valid = 0, (), True
        lab._checkpoints, lab._checkpoint_weights, lab._sealed_sizes = {}, {}, {}
        lab._speed, lab._next, lab._clock_seen = 1.0, None, None
        lab._limit, lab._cache_budget = 0, 0
        lab._restore_status = ("origin", 0)
        evaluated = stored = reused = 0
        for i, target in enumerate(targets, 1):
            frame = lab.seek(target, cancelled=cancelled)
            evaluated += frame.processed_bars
            if (resume and frame.checkpoint_cursor == target and frame.processed_bars == 0 and
                    lab.checkpoint_restore_status == ("disk", 0)):
                reused += 1
            else:
                stored += lab.persist_checkpoint(cancelled=cancelled)
            receipt = CheckpointIndexProgress(i, len(targets), target, evaluated, stored, reused)
            if progress is not None:
                progress(receipt)
        return receipt

    def _best(self, target, cancelled):
        anchor = max((index for index in self._checkpoints if index <= target), default=0)
        current = self.cursor if self._position_valid and self.cursor <= target else 0
        rejected = 0
        if self._durable is not None and target > max(anchor, current):
            from decimal import DecimalException
            from pine_replay_checkpoint import restore
            from pine_replay_checkpoint_codec import CheckpointCancelled
            try:
                route = self._provenance_digest(cancelled)
                for cursor in self._durable.candidates(route, target, cancelled=cancelled, limit=4):
                    if cursor <= max(anchor, current):
                        break
                    try:
                        document = self._durable.get(route, cursor, cancelled=cancelled)
                        # Use the validated, untouched construction seed.
                        # No per-anchor rebuild of the full frozen source.
                        seeds = tuple((key, _fork_engine(engine)) for key, engine in self._seed)
                        engines, rows = restore(document, cursor, seeds, self._bars[cursor - 1],
                                                context=self._request_context,
                                                cancelled=cancelled)
                        return cursor, engines, rows, cursor, ("disk", rejected)
                    except CheckpointCancelled:
                        raise
                    except (OSError, ValueError, TypeError, AttributeError, RecursionError, DecimalException):
                        # Cache damage never prevents a safe rebuild from input.
                        rejected += 1
            except CheckpointCancelled as exc:
                raise ReplayCancelled("Replay checkpoint restore cancelled") from exc
            except (OSError, ValueError, TypeError, AttributeError, RecursionError, DecimalException):
                rejected += 1
        if self._position_valid and anchor <= self.cursor <= target:
            return self.cursor, self._engine, self._rows, None, ("active", rejected)
        if not anchor:
            return 0, tuple((key, _fork_engine(engine)) for key, engine in self._seed), (), 0, ("origin", rejected)
        seeds, rows = self._checkpoints[anchor]
        return anchor, tuple((key, _fork_engine(engine)) for key, engine in seeds), rows, anchor, ("memory", rejected)

    def cursor_at_closed_utc(self, cutoff_ms):
        """Latest admitted bar whose actual close is not after cutoff.

        Search the already frozen series directly, without duplicating the
        timestamp vector or using an interval approximation through gaps.
        """
        if type(cutoff_ms) is not int or not 0 <= cutoff_ms <= 253_402_300_799_999:
            raise PineError("invalid Replay UTC boundary")
        left, right = 0, len(self._bars)
        while left < right:
            middle = (left + right) // 2
            if self._bars[middle].time_close <= cutoff_ms:
                left = middle + 1
            else:
                right = middle
        return left

    def seek_at_closed_utc(self, cutoff_ms, *, cancelled=None, validate_result=None):
        """Use the existing authenticated checkpoint path for this UTC cutoff.

        The session must have been opened with the exact bounded causal inputs.
        Neither passing a timestamp nor finding an older chart page authorizes
        replaying Pine with missing warm-up or companion state.
        """
        target = self.cursor_at_closed_utc(cutoff_ms)
        return self.seek(target, cancelled=cancelled, validate_result=validate_result)

    def seek(self, target, *, cancelled=None, validate_result=None):
        """Commit cursor, output, and admitted checkpoints only after result validation."""
        if type(target) is not int or not 0 <= target <= self.length:
            raise PineError("Replay seek falls outside its source")
        if cancelled is not None and cancelled():
            raise ReplayCancelled("Replay seek cancelled")
        start, engines, rows, restored, restore_status = self._best(target, cancelled)
        checkpoints, weights = self._checkpoints.copy(), self._checkpoint_weights.copy()
        try:
            for index in range(start, target):
                if cancelled is not None and cancelled():
                    raise ReplayCancelled("Replay seek cancelled")
                bar = self._bars[index]
                capture = (not self._omit_intermediate_output or index + 1 == target or
                           (self._limit and self._cache_budget and (index + 1) % self._stride == 0))
                candidate_rows = [] if capture else None
                for key, engine in engines:
                    # The causal viewport ends at the bar being confirmed,
                    # regardless of the eventual seek target or dataset end.
                    engine.chart_meta["chart.right_visible_bar_time"] = bar.time
                    tick = engine.step(bar, mode="replay", dataset_last=index + 1 == self.length,
                                       request_context=self._request_context, _collect_output=bool(capture))
                    if capture:
                        candidate_rows.append((key, tick, engine.last_strategy_receipt))
                if capture:
                    rows = tuple(candidate_rows)
                    self._checkpoint(index + 1, engines, rows, checkpoints, weights)
            frame = ReplayFrame(target, self._bars[target - 1].time_close if target else None,
                                deepcopy(rows), target - start, restored)
            if validate_result is not None:
                validate_result(frame, {key: [] if engine.drawings is None else engine.drawings.visible()
                                        for key, engine in engines})
            if cancelled is not None and cancelled():
                raise ReplayCancelled("Replay seek cancelled")
        except Exception:
            # The published frame remains unchanged. Recovery starts at an
            # owned checkpoint; a runtime half-mutated by failure isn't reused.
            if engines is self._engine:
                self._position_valid = False
            self.pause()
            raise
        self._checkpoints, self._checkpoint_weights = checkpoints, weights
        self._cursor, self._rows, self._engine = target, rows, engines
        self._position_valid = True
        self._restore_status = restore_status
        if target == self.length:
            self.pause()
        return frame

    def forward(self, **kwargs):
        return self.seek(min(self.length, self.cursor + 1), **kwargs)

    def backward(self, **kwargs):
        return self.seek(max(0, self.cursor - 1), **kwargs)

    def _visible(self, key, attr):
        if not self._position_valid:
            self.seek(self.cursor)
        for script, engine in self._engine:
            if script == key:
                store = getattr(engine, attr)
                return [] if store is None else store.visible()
        raise PineError("unknown Replay script key")

    def drawings(self, key):
        return self._visible(key, "drawings")

    def tables(self, key):
        return self._visible(key, "tables")

    def pause(self):
        self._next = None

    def resume(self, *, now=None, speed=1.0):
        if type(speed) not in (int, float) or not .25 <= speed <= 32:
            raise PineError("Replay playback speed must be in 0.25..32")
        self._speed = speed
        t = self._clock(now)
        if self.cursor != self.length:
            self._next = t + 1 / self._speed

    def _clock(self, now):
        from math import isfinite
        t = monotonic() if now is None else now
        if type(t) not in (int, float) or not isfinite(t) or (
                self._clock_seen is not None and t < self._clock_seen):
            raise PineError("Replay playback requires monotonic time")
        self._clock_seen = t
        return t

    def play_due(self, *, now=None, max_steps=32, cancelled=None, validate_result=None):
        if type(max_steps) is not int or not 1 <= max_steps <= 128:
            raise PineError("Replay playback batch must be in 1..128")
        t = self._clock(now)
        if self._next is None or t < self._next:
            return None
        steps = min(max_steps, 1 + int((t - self._next) * self._speed))
        frame = self.seek(min(self.cursor + steps, self.length), cancelled=cancelled,
                          validate_result=validate_result)
        if self._next is not None:
            self._next += steps / self._speed
        return frame
