"""One isolated offline Replay process, with a bounded versioned JSONL pipe.

No network, caller-supplied file paths, or deserialization of engine objects.
Replacing a series starts a new session; a stale generation cannot mutate it.
An application can recover a crashed process by reopening the frozen inputs.
"""
import json
import sys

from pine_replay_session import PineReplaySession, ReplayCancelled, ReplayScript
from pine_runtime import Bar

from .contract import MAX_MESSAGE, encode, require, to_wire, validate
from .worker import unique_object


class ReplayProtocol:
    _FIELDS = {
        "open": {"series", "scripts", "stride", "checkpoints"},
        "seek": {"cursor"},
        "forward": set(), "backward": set(), "pause": set(), "close": set(),
        "resume": {"speed"}, "poll": {"max_steps"},
    }

    def __init__(self):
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
            stride=req["stride"], max_checkpoints=req["checkpoints"])
        self.keys = tuple(s.key for s in all_scripts)
        self.session = candidate
        self.generation += 1

    def handle(self, request, *, cancelled=None):
        try:
            require(type(request) is dict and type(request.get("version")) is int
                    and request["version"] == 1, "invalid Replay protocol version")
            cmd = request.get("command")
            require(type(cmd) is str and cmd in self._FIELDS, "unknown Replay command")
            require(request.keys() == {"version", "command", "generation"} | self._FIELDS[cmd],
                    "unexpected Replay command fields")
            require(type(request["generation"]) is int and request["generation"] == self.generation,
                    "stale Replay generation")
            if cancelled is not None and cancelled():
                raise ReplayCancelled("Replay command cancelled")
            projected = None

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
            require(len(encode(result)) <= MAX_MESSAGE, "Replay response exceeds wire limit")
            return result
        except (ValueError, RecursionError, OverflowError) as err:
            return {"version": 1, "ok": False, "generation": self.generation,
                    "cursor": self.session.cursor if self.session else None,
                    "error": {"type": type(err).__name__, "message": str(err)[:512]}}


def main():
    process = ReplayProtocol()
    while line := sys.stdin.buffer.readline(MAX_MESSAGE + 2):
        if len(line) > MAX_MESSAGE + 1 or not line.endswith(b"\n"):
            code = 1
            reply = {"version": 1, "ok": False, "error": {"message": "invalid Replay frame length"}}
        else:
            code = 0
            try:
                reply = process.handle(json.loads(line, object_pairs_hook=unique_object))
            except (ValueError, RecursionError):
                reply = {"version": 1, "ok": False, "error": {"message": "invalid Replay JSON"}}
        sys.stdout.buffer.write(encode(reply) + b"\n")
        sys.stdout.buffer.flush()
        if code:
            return code
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
