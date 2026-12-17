"""Local acceptance: real Pine backtest CLI -> exact envelope -> Flutter's parser.

Uses the checked-in synthetic development fixture, not a market result. Neither
Flutter nor a broker nor a background worker is started.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "quant_lab"))

from local_worker import LocalLab
from test_local_worker import sample_for_api

SOURCE = """//@version=6
strategy("Roundtrip fixture")
if bar_index % 17 == 0
    strategy.entry("fixture", strategy.long)
if bar_index % 17 == 5
    strategy.close("fixture")
"""


def check(condition, description):
    if not condition:
        raise RuntimeError(description)


def run_command(args, cwd, *, env=None, expected=0):
    result = subprocess.run(args, cwd=cwd, env=env, timeout=45,
                            check=False, capture_output=True)
    if expected == 0:
        check(result.returncode == 0, f"expected successful local validation: {result.stderr.decode(errors='replace')[:300]}")
    else:
        check(result.returncode != 0 and not result.stdout,
              "invalid receipt was accepted or produced a projection")
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dart", required=True)
    parser.add_argument("--packages", help="Optional existing Flutter package configuration")
    args = parser.parse_args()
    dart = [args.dart]
    if args.packages:
        dart.append(f"--packages={args.packages}")
    dart.append("tool/check_quant_intent_receipt.dart")
    env = dict(os.environ)
    env.pop("PYTHONPATH", None)
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    with TemporaryDirectory(prefix="tradelab-quant-roundtrip-") as directory:
        tmp = Path(directory)
        csv, manifest = sample_for_api(tmp)
        lab = LocalLab(tmp / "lab")
        seed = lab.enqueue_development("roundtrip-synthetic", csv, manifest, 500)
        revision = lab.strategy_registry().freeze(
            "roundtrip", SOURCE, {}, author="acceptance-harness", engine_version="test")
        intent = lab.record_development_intent(revision["revision_sha256"], seed)
        identifier = intent["experiment_sha256"]
        cli = [sys.executable, str(ROOT / "quant_lab/local_worker.py"),
               "--root", str(lab.root)]
        generated = run_command([*cli, "backtest-intent", identifier], ROOT, env=env)
        reopened = run_command([*cli, "read-backtest", identifier], ROOT, env=env)
        check(generated == reopened, "reopened receipt changed bytes")
        envelope = json.loads(generated)
        body = json.loads(envelope["body"])
        check(hashlib.sha256(envelope["body"].encode()).hexdigest() == envelope["sha256"],
              "CLI envelope mismatch")
        check(body["status"] == "BACKTESTED" and body["backtest"]["bars"] == 400 and
              body["backtest"]["fills"] > 0 and body["backtest"]["closed_trades"] > 0,
              "actual Pine fixture did not complete with trades")
        check(body["experiment_sha256"] == identifier and
              body["backtest"]["source_sha256"] == revision["source_sha256"] and
              not body["paper_eligible"] and not body["validation_performed"],
              "receipt linkage or acceptance scope changed")
        check(lab.queue.status(seed)["state"] == "queued" and
              lab.strategy_registry().get(revision["revision_sha256"])["state"] == "DRAFT",
              "owner CLI changed queue or registry lifecycle outside the admitted experiment")
        file = tmp / "receipt.json"
        file.write_bytes(generated)
        projection = json.loads(run_command([*dart, str(file)], ROOT / "flutter_app"))
        check(projection["status"] == body["status"] and
              projection["experiment_sha256"] == identifier and
              projection["backtest"] == body["backtest"] and
              not projection["validation_performed"] and not projection["paper_eligible"],
              "UI parser does not reflect actual engine result")
        for resign in (False, True):
            tampered = {**body, "paper_eligible": True}
            raw = json.dumps(tampered, separators=(",", ":"), ensure_ascii=False)
            forged = {"body": raw, "sha256": hashlib.sha256(raw.encode()).hexdigest()
                      if resign else envelope["sha256"]}
            file.write_text(json.dumps(forged), encoding="utf-8")
            run_command([*dart, str(file)], ROOT / "flutter_app", expected=1)
        bad = lab.strategy_registry().freeze(
            "roundtrip-rejected", SOURCE + "plot(unknown_fixture_identifier)\n",
            {}, author="acceptance-harness", engine_version="test")
        bad_id = lab.record_development_intent(bad["revision_sha256"], seed)["experiment_sha256"]
        bad_report = run_command([*cli, "backtest-intent", bad_id], ROOT, env=env)
        bad_body = json.loads(json.loads(bad_report)["body"])
        check(bad_body["status"] == "COMPILE_REJECTED" and
              bad_body["backtest"] is None and not bad_body["executed"],
              "rejected Pine unexpectedly reached the engine")
        file.write_bytes(bad_report)
        bad_projection = json.loads(run_command([*dart, str(file)], ROOT / "flutter_app"))
        check(bad_projection["status"] == "COMPILE_REJECTED" and
              bad_projection["backtest"] is None, "UI parser displayed an unexecuted backtest")
        print(json.dumps({"fixture": "synthetic_development_only", "bars": 400,
                          "fills": body["backtest"]["fills"],
                          "closed_trades": body["backtest"]["closed_trades"],
                          "reopened_identical": True, "rejected_tamper_cases": 2, "compiler_rejection_projected": True,
                          "independent_validation": False, "paper_eligible": False}))


if __name__ == "__main__":
    main()
