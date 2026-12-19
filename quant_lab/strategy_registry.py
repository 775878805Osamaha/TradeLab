"""Owner-local immutable Pine research registry. No executor or model access."""
from hashlib import sha256
import json
import math
import re

_NAME = re.compile(r"[a-z][a-z0-9_-]{0,47}\Z")
_SHA = re.compile(r"[a-f0-9]{64}\Z")
SOURCE_LIMIT = 32 * 1024
MAX_REVISIONS = 256


def _match(pattern, value, label):
    if type(value) is not str or not pattern.fullmatch(value):
        raise ValueError(f"invalid {label}")
    return value


def _canonical(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True,
                      separators=(",", ":"), allow_nan=False).encode("utf-8")


def _digest(value):
    return sha256(_canonical(value)).hexdigest()


def _revision_id(strategy_id, parent, source, settings):
    return _digest({"namespace": "tradelab.strategy.v1", "strategy_id": strategy_id,
                    "parent": parent, "source": source, "settings": settings})


def _parameters(parameters):
    if type(parameters) is not dict or len(parameters) > 32:
        raise ValueError("invalid parameter set")
    clean = {}
    for key, value in parameters.items():
        _match(_NAME, key, "parameter name")
        if not (
            type(value) is bool
            or type(value) is int and -(2**53) < value < 2**53
            or type(value) is float and math.isfinite(value)
            or type(value) is str and len(value.encode("utf-8")) <= 128
        ):
            raise ValueError("invalid scalar parameter")
        clean[key] = value
    return clean


class StrategyRegistry:
    """Use the existing owner's research SQLite and verified artifact store.

    Freezing never compiles or executes source. This slice exposes DRAFT only;
    no caller-supplied attestation can promote it or activate paper orders.
    """
    def __init__(self, lab, *, existing_only=False):
        self._lab = lab
        self._queue = lab.queue
        if existing_only:
            return
        with self._queue._transaction() as db:
            db.execute("""CREATE TABLE IF NOT EXISTS strategy_revisions_v1 (
                revision_sha256 TEXT PRIMARY KEY,
                strategy_id TEXT NOT NULL,
                version INTEGER NOT NULL,
                parent_sha256 TEXT,
                source_sha256 TEXT NOT NULL,
                settings_json TEXT NOT NULL,
                state TEXT NOT NULL DEFAULT 'DRAFT' CHECK (state = 'DRAFT'),
                created_at REAL NOT NULL,
                UNIQUE(strategy_id, version)
            )""")

    def freeze(self, strategy_id, source, parameters, *, engine_version,
               author, expected_parent=None):
        _match(_NAME, strategy_id, "strategy identity")
        _match(_NAME, author, "author")
        if expected_parent is not None:
            _match(_SHA, expected_parent, "parent revision")
        if type(source) is not str or not source.startswith(
                ("//@version=5\n", "//@version=6\n", "//@version=5\r\n", "//@version=6\r\n")):
            raise ValueError("explicit Pine v5 or v6 source is required")
        payload = source.encode("utf-8")
        if len(payload) > SOURCE_LIMIT or "\x00" in source:
            raise ValueError("Pine source exceeds the registry policy")
        if type(engine_version) is not str or not re.fullmatch(
                r"[A-Za-z0-9][A-Za-z0-9._+-]{0,63}", engine_version):
            raise ValueError("invalid engine version")
        settings = {
            "author": author, "engine_version": engine_version,
            "parameters": _parameters(parameters), "pine_version": int(source[11]),
        }
        src = sha256(payload).hexdigest()
        revision = _revision_id(strategy_id, expected_parent, src, settings)
        with self._queue._transaction() as db:
            existing = db.execute("SELECT * FROM strategy_revisions_v1 WHERE revision_sha256=?",
                                  (revision,)).fetchone()
            if existing is not None:
                if self._lab.get(src, max_bytes=SOURCE_LIMIT) != payload:
                    raise ValueError("strategy artifact does not match its pinned source")
                return self._public(existing)
            head = db.execute(
                "SELECT revision_sha256, version FROM strategy_revisions_v1 "
                "WHERE strategy_id=? ORDER BY version DESC LIMIT 1", (strategy_id,),
            ).fetchone()
            if expected_parent != (None if head is None else head["revision_sha256"]):
                raise ValueError("strategy head changed; explicit rebasing is required")
            if db.execute("SELECT count(*) FROM strategy_revisions_v1").fetchone()[0] >= MAX_REVISIONS:
                raise ValueError("local strategy registry quota reached")
            if self._lab.put(payload) != src:
                raise ValueError("strategy artifact pin mismatch")
            version = 1 if head is None else head["version"] + 1
            db.execute("""INSERT INTO strategy_revisions_v1
                (revision_sha256,strategy_id,version,parent_sha256,source_sha256,settings_json,created_at)
                VALUES (?,?,?,?,?,?,?)""",
                (revision, strategy_id, version, expected_parent, src,
                 _canonical(settings).decode("utf-8"), self._queue._now()))
            return self._public(db.execute(
                "SELECT * FROM strategy_revisions_v1 WHERE revision_sha256=?",
                (revision,)).fetchone())

    @staticmethod
    def _public(row):
        info = dict(row)
        info["settings"] = json.loads(info.pop("settings_json"))
        if _revision_id(info["strategy_id"], info["parent_sha256"],
                        info["source_sha256"], info["settings"]) != info["revision_sha256"]:
            raise ValueError("strategy revision integrity check failed")
        return info

    def get(self, revision):
        _match(_SHA, revision, "revision")
        with self._queue._transaction() as db:
            row = db.execute("SELECT * FROM strategy_revisions_v1 WHERE revision_sha256=?",
                             (revision,)).fetchone()
        return None if row is None else self._public(row)

    def lineage(self, strategy_id):
        """Return a bounded, consistent, metadata-only chain, oldest first.

        This verifies revision hashes and parent links, not source artifacts,
        compilation, execution, or approval. A broken chain fails closed.
        """
        _match(_NAME, strategy_id, "strategy identity")
        with self._queue._transaction() as db:
            rows = db.execute(
                "SELECT * FROM strategy_revisions_v1 WHERE strategy_id=? "
                "ORDER BY version ASC LIMIT ?",
                (strategy_id, MAX_REVISIONS + 1),
            ).fetchall()
        if len(rows) > MAX_REVISIONS:
            raise ValueError("local strategy registry quota exceeded")
        chain = []
        parent = None
        for expected_version, row in enumerate(rows, 1):
            entry = self._public(row)
            if (entry["version"] != expected_version
                    or entry["parent_sha256"] != parent
                    or entry["state"] != "DRAFT"):
                raise ValueError("strategy lineage integrity check failed")
            chain.append(entry)
            parent = entry["revision_sha256"]
        return tuple(chain)

    def source(self, revision):
        entry = self.get(revision)
        if entry is None:
            raise ValueError("unknown strategy revision")
        return self._lab.get(entry["source_sha256"], max_bytes=SOURCE_LIMIT).decode("utf-8")

    def compile_draft(self, revision):
        """Verify pinned source syntax only; never instantiate a runtime or write state."""
        from pine_draft_proof import compile_source

        entry = self.get(revision)
        if entry is None:
            raise ValueError("unknown strategy revision")
        payload = self._lab.get(entry["source_sha256"], max_bytes=SOURCE_LIMIT)
        if len(payload) > SOURCE_LIMIT or sha256(payload).hexdigest() != entry["source_sha256"]:
            raise ValueError("strategy artifact does not match its pinned source")
        return compile_source(payload.decode("utf-8"), revision, entry["source_sha256"],
                              entry["settings"]["pine_version"])
