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
from test_intent_backtest import STRATEGY as FORWARD_WITNESS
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
    parser.add_argument("--visual-fixtures", type=Path,
                        help="Export only verified synthetic receipts to a new directory")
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
        timeline_cli = [*dart[:-1], "tool/check_quant_role_receipt.dart"]
        not_started = run_command([*cli, "export-research", identifier], ROOT, env=env)
        file.write_bytes(not_started)
        projection = json.loads(run_command([*timeline_cli, str(file)], ROOT / "flutter_app"))
        check(projection["state"] == "not_started" and len(projection["roles_not_executed"]) == 7,
              "unstarted roles projected as executed")
        research = json.loads(run_command([*cli, "run-research", identifier], ROOT, env=env))
        timeline = run_command([*cli, "export-research", identifier], ROOT, env=env)
        check(timeline == run_command([*cli, "export-research", identifier], ROOT, env=env),
              "reopening role evidence changed bytes")
        file.write_bytes(timeline)
        projection = json.loads(run_command([*timeline_cli, str(file)], ROOT / "flutter_app"))
        check(projection["state"] == "complete" and len(projection["stages"]) == 4 and
              len(projection["roles_not_executed"]) == 4 and
              all(research[key] == value for key, value in projection.items()),
              "Dart timeline did not match completed local role evidence")
        for tampered in ({**research, "qualification": True},
                         {**research, "stages": list(reversed(research["stages"]))},
                         {**research, "roles_not_executed": []}):
            raw = json.dumps(tampered, separators=(",", ":"))
            file.write_text(json.dumps({"body": raw, "sha256": hashlib.sha256(raw.encode()).hexdigest()}))
            run_command([*timeline_cli, str(file)], ROOT / "flutter_app", expected=1)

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
        scout = run_command([*cli, "export-market-profile", identifier], ROOT, env=env)
        check(scout == run_command([*cli, "export-market-profile", identifier], ROOT, env=env),
              "exported Scout evidence changed bytes")
        pins = []
        for name, payload in (("scout.json", scout), ("scout-intent.json", generated),
                              ("scout-timeline.json", timeline)):
            path = file.with_name(name)
            path.write_bytes(payload)
            pins.append(str(path))
        scout_probe = [*dart[:-1], "tool/check_quant_scout_receipt.dart", *pins]
        scout_projection = json.loads(run_command(scout_probe, ROOT / "flutter_app"))
        scout_wire = json.loads(scout)
        scout_body = json.loads(scout_wire["body"])
        check(all(scout_body[key] == value for key, value in scout_projection.items()),
              "Dart Scout projection differs from actual closed-bar witness")
        for changes in ({"metrics": {**scout_body["metrics"], "atr14_simple_price_units": 999}},
                        {"paper_eligible": True}, {"experiment_sha256": "f" * 64}):
            forged_scout = json.dumps({**scout_body, **changes}, separators=(",", ":"))
            Path(pins[0]).write_text(json.dumps({**scout_wire, "body": forged_scout,
                "sha256": hashlib.sha256(forged_scout.encode()).hexdigest()}))
            run_command(scout_probe, ROOT / "flutter_app", expected=1)
        risk_cli = [sys.executable, str(ROOT / "quant_lab/intent_risk_review.py"),
                    "--root", str(lab.root)]
        risk = run_command([*risk_cli, "review", identifier], ROOT, env=env)
        check(risk == run_command([*risk_cli, "read", identifier], ROOT, env=env),
              "stored risk review changed bytes")
        backtest_file = file.with_name("risk-backtest.json")
        backtest_file.write_bytes(generated)
        file.write_bytes(risk)
        risk_probe = [*dart[:-1], "tool/check_quant_risk_receipt.dart",
                      str(backtest_file), str(file)]
        projected_risk = json.loads(run_command(risk_probe, ROOT / "flutter_app"))
        risk_body = json.loads(json.loads(risk)["body"])
        check(all(risk_body[key] == value for key, value in projected_risk.items())
              and projected_risk["closed_trades"] == 24,
              "Dart risk projection differs from Pine's recorded trade count")
        for changes in ({"risk_approval": True}, {"paper_eligible": True},
                        {"backtest_receipt_sha256": "0" * 64}, {"closed_trades": 1}):
            raw = json.dumps({**risk_body, **changes}, separators=(",", ":"))
            file.write_text(json.dumps({"body": raw, "sha256": hashlib.sha256(raw.encode()).hexdigest()}))
            run_command(risk_probe, ROOT / "flutter_app", expected=1)

        same_experiment_forward = run_command(
            [*cli, "read-validation", identifier], ROOT, env=env)
        check(json.loads(json.loads(same_experiment_forward)["body"])[
              "backtest_receipt_sha256"] == envelope["sha256"],
              "same-experiment diagnostic is not bound to dashboard backtest")
        same_forward_file = tmp / "same-forward.json"
        same_forward_file.write_bytes(same_experiment_forward)
        run_command([*dart[:-1], "tool/check_quant_forward_receipt.dart",
                     str(backtest_file), str(same_forward_file), "12"],
                    ROOT / "flutter_app")

        forward_revision = lab.strategy_registry().freeze(
            "forward-witness", FORWARD_WITNESS, {},
            author="acceptance-harness", engine_version="test")
        forward_intent = lab.record_development_intent(
            forward_revision["revision_sha256"], seed)
        forward_id = forward_intent["experiment_sha256"]
        forward_parent = tmp / "forward-parent.json"
        forward_parent.write_bytes(run_command(
            [*cli, "backtest-intent", forward_id], ROOT, env=env))
        forward = run_command([*cli, "validate-intent", forward_id], ROOT, env=env)
        check(forward == run_command([*cli, "read-validation", forward_id], ROOT, env=env),
              "forward development diagnostic changed after reopening")
        file.write_bytes(forward)
        run_command([*dart[:-1], "tool/check_quant_forward_receipt.dart",
                     str(forward_parent), str(file)], ROOT / "flutter_app")

        if args.visual_fixtures:
            ticket_cli = [sys.executable, str(ROOT / "quant_lab/research_trade_ticket.py"),
                          "--root", str(lab.root)]
            ticket = run_command([*ticket_cli, "record", identifier,
                                  "--backtest-sha256", json.loads(generated)["sha256"],
                                  "--risk-sha256", json.loads(risk)["sha256"]], ROOT, env=env)
            ticket_pin = json.loads(ticket)["sha256"]
            # Preserve a separate expected pin from the first recorded result.
            check(ticket == run_command([*ticket_cli, "read", identifier,
                                         "--expected-sha256", ticket_pin], ROOT, env=env),
                  "synthetic research ticket changed after reopening")
            args.visual_fixtures.mkdir()
            (args.visual_fixtures / "ticket.json").write_bytes(ticket)
            (args.visual_fixtures / "ticket-pin.txt").write_text(ticket_pin + "\n")
            for name, payload in (("intent.json", generated), ("timeline.json", timeline),
                                  ("scout.json", scout), ("risk.json", risk),
                                  ("different-intent.json", bad_report),
                                  ("forward-parent.json", forward_parent.read_bytes()),
                                  ("forward.json", forward),
                                  ("same-forward.json", same_experiment_forward)):
                (args.visual_fixtures / name).write_bytes(payload)
            metadata = {"source": "synthetic_development_only", "renderer": "Flutter widget on Linux",
                        "independent_validation": False, "paper_eligible": False,
                        "device_or_reference_parity": False, "experiment_sha256": identifier,
                        "intent_sha256": hashlib.sha256(generated).hexdigest(),
                        "risk_sha256": hashlib.sha256(risk).hexdigest(),
                        "same_forward_sha256": hashlib.sha256(same_experiment_forward).hexdigest(),
                        "forward_parent_sha256": hashlib.sha256(forward_parent.read_bytes()).hexdigest(),
                        "forward_sha256": hashlib.sha256(forward).hexdigest(),
                        "scout_sha256": hashlib.sha256(scout).hexdigest(),
                        "timeline_sha256": hashlib.sha256(timeline).hexdigest()}
            (args.visual_fixtures / "evidence.json").write_text(json.dumps(metadata, sort_keys=True) + "\n")
        print(json.dumps({"fixture": "synthetic_development_only", "bars": 400,
                          "fills": body["backtest"]["fills"],
                          "closed_trades": body["backtest"]["closed_trades"],
                          "reopened_identical": True, "rejected_tamper_cases": 2, "compiler_rejection_projected": True, "role_stages_projected": 4,
                          "roles_not_executed": 4, "role_tamper_cases_rejected": 3, "risk_tamper_cases_rejected": 4,
                          "forward_tamper_cases_rejected": 7,
                          "independent_validation": False, "paper_eligible": False}))


if __name__ == "__main__":
    main()
