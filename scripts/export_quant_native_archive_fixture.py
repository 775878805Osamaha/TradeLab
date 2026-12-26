"""Export test-only signed-worker coverage/receipt; never exports the fixture key."""
import argparse
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "quant_lab"))

from history_engine.preview import PreviewHistory
from history_engine.schema import SeriesKey
from history_engine.sealed import seal_rows
from history_engine.test_preview import candles, FRAME, IDENTITY, PIN
from runtime_probe.native_wire import handle_replay
from runtime_probe.replay_worker import ReplayProtocol
from check_quant_intent_roundtrip import SOURCE


def export(output):
    count = 400
    with TemporaryDirectory(prefix="tradelab-native-quant-test-") as directory:
        archive = Path(directory) / "fixture.tlh"
        secret = bytes(range(32))  # synthetic fixture only
        key = SeriesKey("binance", "BTCUSDT", FRAME)
        sealed = seal_rows(archive, secret=secret, series=key,
                           rows=candles(count), source_receipt_sha256=PIN)
        history = PreviewHistory.from_sealed(
            archive, secret=secret, series=key, manifest_sha256=sealed.manifest_sha256,
            closed_at_ms=count * FRAME, symbol_mintick="0.01")
        protocol = ReplayProtocol(history_provider=history)

        def request(command, scope, **params):
            packet = dict(version=1, generation=0, command=command,
                          scope=scope, **params)
            response = json.loads(handle_replay(protocol, json.dumps(packet).encode(), None))
            if response.get("ok") is not True:
                raise RuntimeError("signed synthetic worker request failed")
            return response

        coverage = request("deep_backtest_coverage", IDENTITY)
        run_scope = {**IDENTITY, "start_ms": 0, "end_ms": count * FRAME}
        result = request("deep_backtest_run", run_scope, source=SOURCE, inputs={})
        repeat = request("deep_backtest_run", run_scope, source=SOURCE, inputs={})
        receipt = result["receipt"]
        curve = receipt["equity_curve"]
        expected_open = [i * (count - 1) // 255 * FRAME for i in range(256)]
        if repeat != result or receipt["processed"] != count or (
            receipt["fills"], receipt["closed_trades"]) != (48, 24) or (
            [x["open_ms"] for x in curve] != expected_open
            or curve[-1]["equity"] != receipt["final_equity"]
            or coverage["coverage"]["archive_sha256"] != receipt["archive_sha256"]
        ):
            raise RuntimeError("native same-run evidence diverged")
        exit_cursor = receipt["recent_closed"][-1]["exit_bar"] + 1
        replay = {}
        for cursor in (exit_cursor, exit_cursor + 1):
            close = cursor * FRAME
            frame = request("deep_replay_seek", {**IDENTITY, "close_ms": close},
                            source=SOURCE, inputs={}, persist=False)
            view = frame["sealed_frame"]
            if (view["cursor"] != cursor or view["close_ms"] != close or
                    view["rows"][-1][1] != close or
                    view["archive_sha256"] != coverage["coverage"]["archive_sha256"]):
                raise RuntimeError("signed Replay left the requested synthetic prefix")
            replay[str(close)] = frame
        with output.open("x", encoding="utf-8") as target:
            json.dump({"fixture": "signed_synthetic_native_worker",
                       "source": SOURCE, "coverage": coverage, "result": result,
                       "replay": replay}, target)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    export(parser.parse_args().output)
