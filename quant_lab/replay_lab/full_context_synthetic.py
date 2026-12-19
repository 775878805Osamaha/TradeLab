"""Standalone synthetic lab: exercise scoped Replay admission without a UI or private input.

The host and operator are trusted local Python code, not a security sandbox.
No network or file-input command exists. Python/Lab timings are not app evidence.
"""
from contextlib import contextmanager
from dataclasses import dataclass
from hashlib import sha256
from hmac import compare_digest, digest
import json
from pathlib import Path
import secrets
from tempfile import TemporaryDirectory
from threading import Lock

from pine_feed_context import FeedAvailability, FeedIdentity, RequestContext
from pine_replay_checkpoint_codec import CheckpointError
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_index_inspection import verify_index
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar

TOTAL_LIMIT = 64 << 20
PACK_LIMIT = 24
BYTES_PER_PACK = 8 << 20
MAX_ROWS = 11481
STRIDE = 18
DISPLAY_WINDOW = 128
_BINDING_FILE = ".prototype_scope_v1"
_DOMAIN = b"TradeLab/Synthetic-Full-Context/v1\0"
_SOURCE = """//@version=6
indicator('Synthetic full context')
peer = request.security('SYNTH:PEER', '1', close)
plot(close + peer)
"""


@dataclass(frozen=True, slots=True)
class SyntheticScope:
    rows: int = 144
    through: int | None = None
    peer_shift: int = 0
    future_shift: int = 0
    future_after: int = 0
    panel_revision: int = 1

    def __post_init__(self):
        if (type(self.rows) is not int or not STRIDE <= self.rows <= MAX_ROWS
                or (self.through is not None and
                    (type(self.through) is not int or not STRIDE <= self.through <= self.rows))
                or type(self.peer_shift) is not int or not 0 <= self.peer_shift <= 1000
                or type(self.future_shift) is not int or not 0 <= self.future_shift <= 1000
                or type(self.future_after) is not int or not 0 <= self.future_after <= self.rows
                or type(self.panel_revision) is not int or not 1 <= self.panel_revision <= 1000):
            raise ValueError("invalid bounded synthetic scope")

    @property
    def authorized_through(self) -> int:
        return self.rows if self.through is None else self.through

    @property
    def targets(self) -> tuple[int, ...]:
        ceiling = self.authorized_through
        return (*range(STRIDE, ceiling, STRIDE), ceiling)

    @property
    def span(self) -> int:
        return (self.rows + PACK_LIMIT - 1) // PACK_LIMIT

    def session(self, *, store=None):
        def bars(base):
            out = []
            for i in range(self.rows):
                value = float(base + i % 29 + (self.future_shift if i >= self.future_after else 0))
                out.append(Bar(i * 60000, (i + 1) * 60000, value, value + 1, value - 1, value, 1.0))
            return tuple(out)

        context = RequestContext(
            "replay", session_id="synthetic-full-context-v1",
            panel_id=f"synthetic-panel-{self.panel_revision}",
            chart_ticker_id="SYNTH:PRIMARY",
            availability={FeedIdentity("SYNTH:PEER", 60000):
                          (FeedAvailability(0, self.rows * 60000, "available"),)},
        )
        return PineReplaySession(
            bars(100), [ReplayScript("synthetic", _SOURCE, {
                "observed_feeds": {("SYNTH:PEER", "1"): bars(400 + self.peer_shift)},
                "statement_budget": 10000,
            })],
            symbol="SYNTH:PRIMARY", timeframe="1", stride=STRIDE,
            max_checkpoints=0, checkpoint_store=store, request_context=context,
        )


def _contract(scope, route):
    return json.dumps({
        "schema": 1, "route": route, "rows": scope.rows,
        "authorized_through": scope.authorized_through, "targets": scope.targets,
        "segment_span": scope.span, "storage_bytes": TOTAL_LIMIT, "packs": PACK_LIMIT,
        "pack_bytes": BYTES_PER_PACK,
    }, sort_keys=True, separators=(",", ":")).encode("ascii")


def _key(key):
    if type(key) is not bytes or len(key) != 32:
        raise ValueError("expected owner-local 256-bit lab key")
    return key


def operator_approval(scope, key):
    """Issuer side of the synthetic harness. Do not expose it to a client."""
    if type(scope) is not SyntheticScope:
        raise ValueError("only synthetic scope is admitted")
    route = scope.session()._provenance_digest(None)
    return digest(_key(key), _DOMAIN + _contract(scope, route), "sha256")


class SyntheticFullReplayHost:
    """One admitted route and one process-local opaque viewing lease at a time."""

    def __init__(self, *, home: Path, scope: SyntheticScope, key: bytes):
        if type(scope) is not SyntheticScope:
            raise ValueError("only synthetic scope is admitted")
        self._key = _key(key)
        self._scope = scope
        self._home = home
        self._control = Lock()
        self._lease = None
        self._store = None
        self._session = None

    @contextmanager
    def _exclusive(self):
        if not self._control.acquire(blocking=False):
            raise RuntimeError("synthetic Replay host is busy")
        try:
            yield
        finally:
            self._control.release()

    def open(self, approval):
        with self._exclusive():
            if self._lease is not None:
                raise RuntimeError("synthetic Replay lease already active")
            approved = self._scope.session()
            route = approved._provenance_digest(None)
            body = _contract(self._scope, route)
            tag = digest(self._key, _DOMAIN + body, "sha256")
            if type(approval) is not bytes or len(approval) != 32 or not compare_digest(tag, approval):
                raise ValueError("synthetic Replay approval does not match the exact scope")
            # No store access before exact admission. Do not use client paths/keys.
            store = ReplayCheckpointSegmentStore(
                self._home, segment_span=self._scope.span,
                binary_payload=True, compact_binary_delta=True,
                max_bytes=TOTAL_LIMIT, max_entries=PACK_LIMIT, max_file_bytes=BYTES_PER_PACK,
            )
            try:
                with store._locked(None):
                    # Bind the existing local pack seal without serializing it.
                    # A rotated/recreated seal cannot silently admit the old store.
                    seal_binding = sha256(store._key).digest()
                    marker = body + digest(self._key, _DOMAIN + b"pack-seal\0" + body + seal_binding,
                                           "sha256")
                    try:
                        found = store._read(_BINDING_FILE, 32000)
                    except FileNotFoundError:
                        if store._known_packs(None):
                            raise CheckpointError("nonempty Replay store has no prototype scope binding")
                        store._write_atomic(_BINDING_FILE, marker, None)
                    else:
                        if not compare_digest(found, marker):
                            raise CheckpointError("synthetic Replay store scope conflict")
                session = self._scope.session(store=store)
                if not compare_digest(route, session._provenance_digest(None)):
                    raise CheckpointError("synthetic Replay route changed during open")
            except BaseException:
                store.close()
                raise
            self._route, self._store, self._session = route, store, session
            self._lease = object()
            return self._lease

    def _require(self, lease):
        if self._lease is None or lease is not self._lease:
            raise ValueError("invalid or stale synthetic Replay lease")
        return self._session

    def close(self, lease):
        with self._exclusive():
            self._require(lease)
            self._store.close()
            self._lease = self._store = self._session = None

    def prepare(self, lease, *, cancelled=None, progress=None):
        with self._exclusive():
            session = self._require(lease)

            def counts_only(receipt):
                if progress is not None:
                    progress({"saved": receipt.saved, "requested": receipt.requested})

            result = session.prepare_index(
                self._scope.targets, authorized_through=self._scope.authorized_through,
                cancelled=cancelled, progress=counts_only, resume=True,
            )
            return {"saved": result.saved, "requested": result.requested}

    def audit(self, lease, *, cancelled=None):
        with self._exclusive():
            session = self._require(lease)
            ceiling = self._scope.authorized_through
            found = self._store.candidates(self._route, ceiling, cancelled=cancelled)
            checked, rejected = verify_index(session, authorized_through=ceiling, cancelled=cancelled)
            # Independently check exact IDs after verification too. A count
            # alone must not certify another checkpoint set with equal size.
            after = self._store.candidates(self._route, ceiling, cancelled=cancelled)
            return {"checked": checked, "rejected": rejected,
                    "complete": (tuple(sorted(found)) == tuple(sorted(after)) == self._scope.targets
                                 and checked == len(self._scope.targets) and not rejected)}

    def seek(self, lease, cursor, *, cancelled=None, include_volume=False):
        with self._exclusive():
            session = self._require(lease)
            if type(cursor) is not int or not 0 <= cursor <= self._scope.authorized_through:
                raise ValueError("synthetic Replay cursor outside authorized prefix")
            frame = session.seek(cursor, cancelled=cancelled)
            start = max(0, cursor - DISPLAY_WINDOW)
            # The synthetic viewing projection exports only the causally
            # revealed primary rows; no feed, source, picks or index contents.
            rows = [[bar.time, bar.open, bar.high, bar.low, bar.close,
                     *([bar.volume] if include_volume else [])]
                    for bar in session._bars[start:cursor]]
            plot = dict(frame.scripts[0][1].plots).get("Plot") if frame.cursor else None
            tier, rejected = session.checkpoint_restore_status
            return {"cursor": frame.cursor, "rows": rows, "synthetic_plot": plot,
                    "restore_tier": tier, "rejected_anchors": rejected}


def smoke(scope):
    key = secrets.token_bytes(32)
    approval = operator_approval(scope, key)
    with TemporaryDirectory(prefix="tradelab-full-synthetic-") as tmp:
        home = Path(tmp) / "packs"
        host = SyntheticFullReplayHost(home=home, scope=scope, key=key)
        lease = host.open(approval)
        try:
            host.prepare(lease)
            audit = host.audit(lease)
            sample = host.seek(lease, scope.authorized_through)
        finally:
            host.close(lease)
        sizes = [p.stat().st_size for p in home.glob("*.tlp")]
        if (not audit["complete"] or sample["restore_tier"] != "disk"
                or not 1 <= len(sizes) <= PACK_LIMIT or not 1 <= max(sizes) <= BYTES_PER_PACK
                or sum(sizes) > TOTAL_LIMIT):
            raise RuntimeError("synthetic index did not verify and restore within disk limits")
        return audit | {"synthetic": True, "rows": scope.rows,
                        "segment_span": scope.span, "display_rows": len(sample["rows"]),
                        "packs": len(sizes), "pack_bytes": sum(sizes),
                        "max_pack_bytes": max(sizes), "restore_tier": sample["restore_tier"]}


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full-count-shape", action="store_true")
    args = parser.parse_args()
    print(json.dumps(smoke(SyntheticScope(MAX_ROWS if args.full_count_shape else 144)),
                     sort_keys=True))
