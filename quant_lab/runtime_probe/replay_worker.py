"""One isolated offline Replay process, with a bounded versioned JSONL pipe.

No network or caller-supplied file paths. Replacing a series starts a new
session; a stale generation cannot mutate it. If a trusted host supplies
an owner-only checkpoint directory, explicit persist/restore can accelerate
reopen of the exact frozen inputs after a worker restart.
"""
import hmac
import json
import os
import re
import sys
from threading import get_ident

from pine_replay_session import PineReplaySession, ReplayCancelled, ReplayScript
from pine_runtime import Bar

from .contract import MAX_MESSAGE, encode, require, to_wire, validate
from .worker import unique_object


class ReplayProtocol:
    _FIELDS = {
        "open": {"series", "scripts", "stride", "checkpoints"},
        "seek": {"cursor"},
        "forward": set(), "backward": set(), "pause": set(), "close": set(),
        "resume": {"speed"}, "poll": {"max_steps"}, "persist": set(),
        "prepare_index": {"targets"}, "inspect_index": set(), "verify_index": set(),
    }

    _HISTORY_FIELDS = {
        "deep_backtest_coverage": {"scope"},
        "deep_backtest_preflight": {"scope", "selection"},
        "deep_backtest_run": {"scope", "source", "inputs"},
        "deep_replay_seek": {"scope", "source", "inputs", "persist"},
        "deep_replay_step": {"scope", "source", "inputs", "persist", "direction", "archive_sha256"},
        "deep_replay_checkpoint_capability": {"scope", "archive_sha256"},
        "deep_replay_reopen_capability": {"scope", "archive_sha256"},
        "deep_replay_reopen_latest": {"scope", "source", "inputs", "persist", "archive_sha256"},
        "deep_replay_confirm_checkpoint": {"scope", "source", "inputs", "persist",
                                           "archive_sha256", "frame_sha256"},
    }

    def __init__(self, *, checkpoint_store=None, index_authorization=None, history_provider=None):
        if index_authorization is not None:
            route, through = index_authorization
            require(checkpoint_store is not None and type(route) is str
                    and re.fullmatch(r"[0-9a-f]{64}", route) is not None
                    and type(through) is int and through > 0,
                    "invalid trusted Replay index authorization")
        self._index_authorization = index_authorization
        self._checkpoint_store = checkpoint_store
        self._history_provider = history_provider
        self.session = None
        self.generation = 0
        self.keys = ()

    def _open(self, req):
        series = req["series"]
        require(type(series) is dict and series.keys() in (
            {"symbol", "timeframe", "rows"}, {"symbol", "timeframe", "rows", "feeds"}
        ), "invalid Replay series")
        raw = req["scripts"]
        require(type(raw) is list and 1 <= len(raw) <= 4, "expected 1..4 Replay scripts")
        all_scripts = []
        for script in raw:
            require(type(script) is dict and script.keys() ==
                    {"key", "source", "inputs", "statement_budget"}, "invalid Replay script")
            require(type(script["key"]) is str and 1 <= len(script["key"]) <= 64, "invalid Replay script key")
            wire = {"version": 2 if "feeds" in series else 1, "script": script["source"],
                    "inputs": script["inputs"], "updates": series["rows"], "response": "summary",
                    "context": {"symbol": series["symbol"], "timeframe": series["timeframe"],
                                "mode": "replay", "statement_budget": script["statement_budget"]}}
            if "feeds" in series:
                wire["feeds"] = series["feeds"]
            feeds = validate(wire)
            all_scripts.append(ReplayScript(script["key"], script["source"],
                {"inputs": script["inputs"], "statement_budget": script["statement_budget"], "feeds": feeds}))
        candidate = PineReplaySession((Bar(*r[:7]) for r in series["rows"]), all_scripts,
            symbol=series["symbol"], timeframe=series["timeframe"],
            stride=req["stride"], max_checkpoints=req["checkpoints"],
            checkpoint_store=self._checkpoint_store)
        self.keys = tuple(s.key for s in all_scripts)
        self.session = candidate
        self.generation += 1

    def _index_targets(self, targets):
        require(type(targets) is list, "invalid Replay index targets")
        return targets

    def handle(self, request, *, cancelled=None, progress=None, pause_requested=None):
        try:
            require(type(request) is dict and type(request.get("version")) is int
                    and request["version"] == 1, "invalid Replay protocol version")
            cmd = request.get("command")
            require(type(cmd) is str and (cmd in self._FIELDS or cmd in self._HISTORY_FIELDS), "unknown Replay command")
            fields = self._FIELDS.get(cmd, self._HISTORY_FIELDS.get(cmd))
            require(request.keys() == {"version", "command", "generation"} | fields,
                    "unexpected Replay command fields")
            require(type(request["generation"]) is int and request["generation"] == self.generation,
                    "stale Replay generation")
            if cancelled is not None and cancelled():
                raise ReplayCancelled("Replay command cancelled")
            if cmd in self._HISTORY_FIELDS:
                require(self.generation == 0 and self.session is None,
                        "history requires a fresh isolated Replay worker")
                require(self._history_provider is not None, "trusted Android history is not mounted")
                envelope = {"version": 1, "ok": True, "generation": 0,
                            "cursor": None, "length": None, "running": False}

                def validate_history_response(result):
                    require(len(encode(envelope | result)) <= MAX_MESSAGE,
                            "history response exceeds wire limit")

                if cmd in {"deep_replay_checkpoint_capability", "deep_replay_reopen_capability"}:
                    require(self._checkpoint_store is not None,
                            "sealed Replay checkpoint store unavailable")

                if cmd in {"deep_replay_seek", "deep_replay_step", "deep_replay_confirm_checkpoint",
                           "deep_replay_reopen_latest"}:
                    result = self._history_provider.seek_strategy(
                        request, checkpoint_store=self._checkpoint_store, cancelled=cancelled,
                        validate_response=validate_history_response)
                    validate_history_response(result)
                else:
                    kwargs = {"cancelled": cancelled,
                              "validate_response": validate_history_response}
                    if cmd != "deep_backtest_run" or (progress is None and pause_requested is None):
                        result = self._history_provider.execute(cmd, request, **kwargs)
                    else:
                        from history_engine.backtest import BACKTEST_PROGRESS_ROWS
                        from .contract import MAX_ROWS

                        scope = request["scope"]
                        total = None
                        if type(scope) is dict:
                            start, end, stride = (scope.get(name) for name in
                                                  ("start_ms", "end_ms", "timeframe_ms"))
                            if (all(type(x) is int for x in (start, end, stride)) and
                                    0 <= start < end and stride > 0 and
                                    start % stride == end % stride == 0):
                                total = (end - start) // stride
                        owner = get_ident()
                        generation = self.generation
                        active, previous = True, 0

                        def report(count):
                            nonlocal previous
                            # Only the synchronous owner can report before
                            # retirement; stale callbacks cannot leak into a
                            # later job even though both use generation zero.
                            if not active or get_ident() != owner:
                                return
                            require(total is not None and total <= MAX_ROWS and
                                    type(count) is int and
                                    count == previous + BACKTEST_PROGRESS_ROWS and count < total,
                                    "invalid nonterminal backtest progress")
                            previous = count
                            progress({"version": 1, "event": "backtest_progress",
                                      "generation": generation, "processed": count})

                        if progress is not None:
                            kwargs["processed"] = report
                        if pause_requested is not None:
                            def poll_pause():
                                return active and get_ident() == owner and pause_requested()
                            kwargs["pause_requested"] = poll_pause
                        try:
                            result = self._history_provider.execute(cmd, request, **kwargs)
                        finally:
                            active = False
                return envelope | result
            projected = None
            stored_bytes = None
            index_total = None
            index_candidates = None
            index_audit = None

            def validate_frame(frame, drawings):
                nonlocal projected
                projected = {"version": 1, "ok": True, "generation": self.generation,
                             "cursor": frame.cursor, "length": self.session.length,
                             "running": self.session.running and frame.cursor < self.session.length,
                             "frame": to_wire(frame), "drawings": to_wire(drawings)}
                require(len(encode(projected)) <= MAX_MESSAGE, "Replay response exceeds wire limit")
            if cmd == "open":
                self._open(request)
            else:
                session = self.session
                require(session is not None, "no Replay session")
                if cmd == "close":
                    self.session, self.keys = None, ()
                    self.generation += 1
                elif cmd == "persist":
                    require(self._checkpoint_store is not None, "durable Replay is disabled by the host")
                    stored_bytes = session.persist_checkpoint(cancelled=cancelled)
                elif cmd in {"prepare_index", "inspect_index", "verify_index"}:
                    require(self._index_authorization is not None,
                            "Replay index preparation is disabled by the host")
                    route, authorized_through = self._index_authorization
                    require(hmac.compare_digest(route, session._provenance_digest(cancelled)),
                            "Replay index authorization does not match these inputs")

                    def report(receipt):
                        if progress is not None:
                            # No indicator frames, market values, or script
                            # state may be published from the isolated worker.
                            progress({"version": 1, "event": "index_progress",
                                      "generation": self.generation,
                                      "completed": receipt.saved,
                                      "total": receipt.requested})

                    if cmd == "inspect_index":
                        from pine_replay_index_inspection import inspect_index
                        index_candidates = inspect_index(session,
                            authorized_through=authorized_through, cancelled=cancelled)
                    elif cmd == "verify_index":
                        from pine_replay_index_inspection import verify_index

                        def audit_progress(checked, total, rejected):
                            if progress is not None:
                                progress({"version": 1, "event": "index_audit_progress",
                                          "generation": self.generation, "checked": checked,
                                          "total": total, "rejected": rejected})

                        index_audit = verify_index(session, authorized_through=authorized_through,
                                                  cancelled=cancelled, progress=audit_progress)
                    else:
                        result = session.prepare_index(
                            self._index_targets(request["targets"]), authorized_through=authorized_through,
                            cancelled=cancelled, progress=report, resume=True)
                        index_total = result.saved
                elif cmd == "seek":
                    session.seek(request["cursor"], cancelled=cancelled, validate_result=validate_frame)
                elif cmd == "forward":
                    session.forward(cancelled=cancelled, validate_result=validate_frame)
                elif cmd == "backward":
                    session.backward(cancelled=cancelled, validate_result=validate_frame)
                elif cmd == "pause":
                    session.pause()
                elif cmd == "resume":
                    session.resume(speed=request["speed"])
                else:
                    session.play_due(max_steps=request["max_steps"], cancelled=cancelled, validate_result=validate_frame)
            if projected is not None:
                return projected
            result = {"version": 1, "ok": True, "generation": self.generation,
                      "cursor": self.session.cursor if self.session else None,
                      "length": self.session.length if self.session else None,
                      "running": bool(self.session and self.session.running)}
            if stored_bytes is not None:
                result["checkpoint_bytes"] = stored_bytes
            if index_candidates is not None:
                result["authenticated_index_candidates"] = index_candidates
            if index_total is not None:
                result["indexed_targets"] = index_total
            if index_audit is not None:
                result["index_audit"] = {"checked": index_audit[0], "rejected": index_audit[1]}
            require(len(encode(result)) <= MAX_MESSAGE, "Replay response exceeds wire limit")
            return result
        except (OSError, ValueError, RecursionError, OverflowError) as err:
            return {"version": 1, "ok": False, "generation": self.generation,
                    "cursor": self.session.cursor if self.session else None,
                    "error": {"type": type(err).__name__, "message": str(err)[:512]}}


def _serve(process):
    def send(reply):
        sys.stdout.buffer.write(encode(reply) + b"\n")
        sys.stdout.buffer.flush()

    while line := sys.stdin.buffer.readline(MAX_MESSAGE + 2):
        if len(line) > MAX_MESSAGE + 1 or not line.endswith(b"\n"):
            code = 1
            reply = {"version": 1, "ok": False, "error": {"message": "invalid Replay frame length"}}
        else:
            code = 0
            try:
                reply = process.handle(json.loads(line, object_pairs_hook=unique_object), progress=send)
            except (ValueError, RecursionError):
                reply = {"version": 1, "ok": False, "error": {"message": "invalid Replay JSON"}}
        send(reply)
        if code:
            return code
    return 0


def main():
    # Only the parent process configuration, never an editor/JSONL message,
    # can opt into storage. Keep the default worker fully disk-free.
    directory = os.getenv("TRADELAB_REPLAY_PRIVATE_CHECKPOINT_DIR")
    if not directory:
        return _serve(ReplayProtocol())
    from pine_replay_checkpoint_store import ReplayCheckpointStore
    try:
        policy = os.getenv("TRADELAB_REPLAY_INDEX_AUTHORIZED_PREFIX")
        if policy is not None:
            route, _, ceiling = policy.partition(":")
            require(re.fullmatch(r"[1-9][0-9]{0,8}", ceiling) is not None,
                    "invalid trusted Replay index prefix")
            authorization = (route, int(ceiling))
        else:
            authorization = None
        span = os.getenv("TRADELAB_REPLAY_PRIVATE_PACK_SPAN")
        codec = os.getenv("TRADELAB_REPLAY_PRIVATE_PACK_CODEC")
        if span is None:
            require(codec is None, "Replay pack codec requires a trusted pack span")
            store = ReplayCheckpointStore(directory)
        else:
            require(re.fullmatch(r"[1-9][0-9]{0,5}", span) is not None,
                    "invalid trusted Replay pack span")
            require(codec in (None, "json-v1", "binary-v1"), "invalid trusted Replay pack codec")
            from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
            store = ReplayCheckpointSegmentStore(directory, segment_span=int(span),
                                                 binary_payload=codec == "binary-v1")
        with store:
            return _serve(ReplayProtocol(checkpoint_store=store, index_authorization=authorization))
    except (OSError, ValueError):
        # The chosen host path itself is not printed into the wire or stderr.
        print("trusted Replay checkpoint store could not be opened", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
