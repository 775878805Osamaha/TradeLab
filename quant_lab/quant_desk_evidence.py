"""Project selected owner-local research evidence into the Quant Desk catalog.

No tasks are dispatched, no provider is called, and no artifact is created.
The existing seven-role v1 timeline is not changed.
"""
from contextlib import contextmanager
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import sqlite3
import stat

from intent_backtest import read_report
from local_worker import LocalLab
from pipeline import canonical
from role_market_scout import read_profile
from role_risk_followup import followup
from role_runtime import read
from solana_mint_evidence import (
    inspect_account_authorities, inspect_largest_accounts, review_experimental_authorities,
    _ArgumentParser, _Once, _read_local_capture,
)

_ROLES = tuple(row.split("|", 1) for row in """
chief_quant|Chief Quant Agent
market_scout|Market Scout
technical_analysis|Technical Analysis
fundamental_analysis|Fundamental Analysis
order_flow|Order Flow
liquidation_analysis|Liquidation Analysis
market_sentiment|Market Sentiment
news_analysis|News Analysis
market_regime|Market Regime
forecasting|Forecasting
strategy_research|Strategy Research
factor_discovery|Factor Discovery
reinforcement_learning|Reinforcement Learning
market_structure|Market Structure
bull_researcher|Bull Researcher
bear_researcher|Bear Researcher
risk_management|Risk Management
portfolio_management|Portfolio Management
backtesting|Backtesting
strategy_optimization|Strategy Optimization
paper_execution|Paper Execution
exit_management|Exit Management
performance_evaluation|Performance Evaluation
strategy_auditor|Strategy Auditor
""".strip().splitlines())
# Functional assignments only: reuse the 24 roles, with no new authority.
_ONCHAIN_ASSIGNMENTS = (
    ("chief", ("chief_quant",), "decision_coordinator"),
    ("scout", ("market_scout",), "token_discovery"),
    ("rug", ("strategy_auditor", "fundamental_analysis"), "token_security"),
    ("whale", ("order_flow", "market_structure"), "holder_and_wallet_observation"),
    ("sniper", ("technical_analysis", "strategy_research"), "simulated_entry_proposal"),
    ("risk", ("risk_management",), "central_risk_review"),
    ("exit", ("exit_management",), "simulated_exit_proposal"),
    ("shill", ("market_sentiment", "news_analysis"), "source_and_sentiment_review"),
    ("signal", ("technical_analysis", "order_flow"), "existing_pine_signal"),
    ("journal", ("strategy_auditor", "performance_evaluation"), "decision_audit"),
)


def operational_capabilities():
    """Expose wiring targets, not agents, model results or permissions."""
    approved = {role for role, _ in _ROLES}
    if len(_ONCHAIN_ASSIGNMENTS) != len({row[0] for row in _ONCHAIN_ASSIGNMENTS}) or any(
            not roles or not set(roles) <= approved for _, roles, _ in _ONCHAIN_ASSIGNMENTS):
        raise RuntimeError("invalid operational assignment")
    return {
        "schema": "tradelab.quant.operational-capabilities.v1",
        "canonical_role_count": len(approved),
        "capabilities": [
            {"alias": alias, "roles": list(roles), "skill": skill, "version": 1,
             "status": "mapped_not_dispatched"}
            for alias, roles, skill in _ONCHAIN_ASSIGNMENTS
        ],
        "new_execution": False,
        "model_provider_used": False,
        "paper_eligible": False,
        "live_order_authority": False,
    }


_TASK_ROLES = {
    "development_timeline": ("chief_quant", "market_scout", "strategy_research"),
    "backtest_receipt": ("backtesting",),
    "terminal_risk_followup": ("risk_management",),
}
_TASK_ROLE_SET = frozenset(role for route in _TASK_ROLES.values() for role in route)
_TIMELINE_ROLES = {
    "chief_of_staff": "chief_quant",
    "market_scout": "market_scout",
    "strategy_researcher": "strategy_research",
}
_SHA = re.compile(r"[0-9a-f]{64}\Z")
_SCOPED_PHASES = (
    ("chief_of_staff", "verify_intent", ("accepted",)),
    ("market_scout", "inspect_confirmed_market", ("observed",)),
    ("strategy_researcher", "compile_and_backtest", ("BACKTESTED", "COMPILE_REJECTED", "BACKTEST_REJECTED")),
    ("strategy_researcher", "forward_development_diagnostic", ("DEVELOPMENT_DIAGNOSTIC", "DIAGNOSTIC_REJECTED")),
)


def _is_digest(value):
    return type(value) is str and _SHA.fullmatch(value) is not None


class _ReadOnlyLab:
    # Preserve the existing bounded, no-follow, content-verifying blob reader.
    get = LocalLab.get

    def __init__(self, root, connection):
        self.root, self.queue, self._connection = root, self, connection

    def strategy_registry(self):
        from strategy_registry import StrategyRegistry
        return StrategyRegistry(self, existing_only=True)

    @contextmanager
    def _transaction(self):
        # This view is already inside a transaction; nested existing readers
        # must see the same snapshot, not acquire independent write locks.
        yield self._connection


@contextmanager
def _open_existing(root):
    root = Path(root)
    mode = root.lstat().st_mode
    if not stat.S_ISDIR(mode) or mode & 0o077 or root.stat().st_uid != os.getuid():
        raise ValueError("existing owner-only workspace required")
    db = root / "jobs.sqlite"
    info = db.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
        raise ValueError("existing owner-local database required")
    connection = sqlite3.connect(db.absolute().as_uri() + "?mode=ro",
                                      uri=True, timeout=5, isolation_level=None)
    try:
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA query_only = ON")
        connection.execute("BEGIN")
        yield _ReadOnlyLab(root, connection)
    finally:
        connection.close()


def _step(task, status, evidence, *, related=None):
    if not _is_digest(evidence) or (related is not None and not _is_digest(related)):
        raise ValueError("invalid referenced evidence identity")
    result = {"task": task, "disposition": status, "receipt_sha256": evidence}
    if related is not None:
        result["related_receipt_sha256"] = related
    return result


def _timeline(report, identifier):
    stages = report.get("stages")
    if (report.get("schema") != "tradelab.quant.local-role-run.v1"
            or report.get("scope") != "local_binance_spot_development_only"
            or report.get("experiment_sha256") != identifier
            or report.get("qualification") is not False
            or report.get("paper_eligible") is not False
            or type(stages) is not list or len(stages) > len(_SCOPED_PHASES)):
        raise ValueError("unrecognized linked research timeline")
    for index, row in enumerate(stages):
        role, task, states = _SCOPED_PHASES[index]
        if (type(row) is not dict or set(row) != {"role", "task", "status", "evidence_sha256"}
                or row["role"] != role or row["task"] != task or row["status"] not in states
                or not _is_digest(row["evidence_sha256"])):
            raise ValueError("unrecognized linked research stage")
        if row["status"].endswith("REJECTED") and index != len(stages) - 1:
            raise ValueError("research stages after a terminal rejection")
    state = ("rejected" if stages and stages[-1]["status"].endswith("REJECTED")
             else "complete" if len(stages) == len(_SCOPED_PHASES)
             else "in_progress" if stages else "not_started")
    if report.get("state") != state:
        raise ValueError("inconsistent linked research state")
    return state, stages


def _project(lab, identifier, task):
    from experiment_identity import read_record

    intent = read_record(lab, identifier)
    if intent is None:
        raise ValueError("unknown experiment")
    selected = _TASK_ROLES[task]
    evidence = {key: [] for key in selected}
    blocked = False
    if task == "development_timeline":
        state, stages = _timeline(read(lab, identifier), identifier)
        blocked = state == "rejected"
        for row in stages:
            # The Market Scout legacy observation remains valid without an
            # optional richer profile. If a profile is linked, validate it
            # before exposing its digest as supplementary evidence.
            profile = read_profile(lab, identifier) if row["role"] == "market_scout" else None
            evidence[_TIMELINE_ROLES[row["role"]]].append(_step(
                row["task"], row["status"], row["evidence_sha256"],
                related=profile["sha256"] if profile is not None else None,
            ))
    elif task == "backtest_receipt":
        receipt = read_report(lab, identifier)
        if receipt is not None:
            body = json.loads(receipt["body"])
            status = body.get("status")
            if (status, body.get("executed")) not in (
                ("BACKTESTED", True), ("BACKTEST_REJECTED", False), ("COMPILE_REJECTED", False),
            ) or type(body.get("executed")) is not bool:
                raise ValueError("unrecognized linked backtest disposition")
            evidence["backtesting"].append(_step(
                "review_existing_pine_backtest", status, receipt["sha256"],
            ))
    elif task == "terminal_risk_followup":
        state, stages = _timeline(read(lab, identifier), identifier)
        if state in ("complete", "rejected") and len(stages) >= 3:
            linked = followup(lab, identifier, persist=False)
            if linked is not None:
                if (linked.get("schema") != "tradelab.quant.role-risk-followup.v1"
                        or linked.get("experiment_sha256") != identifier
                        or linked.get("timeline_terminal_sha256") != stages[-1]["evidence_sha256"]
                        or linked.get("decision") != "blocked_no_authority"
                        or linked.get("role") != "risk_officer"
                        or linked.get("qualification") is not False
                        or linked.get("paper_eligible") is not False):
                    raise ValueError("unrecognized linked risk follow-up")
                risk = linked["risk_evidence"]
                report = json.loads(risk["body"])
                if (report.get("experiment_sha256") != identifier
                        or report.get("risk_approval") is not False
                        or report.get("paper_eligible") is not False):
                    raise ValueError("unrecognized linked risk receipt")
                evidence["risk_management"].append(_step(
                    linked["task"], linked["decision"], risk["sha256"],
                    related=linked["timeline_terminal_sha256"],
                ))

    def disposition(key, steps):
        if key not in _TASK_ROLE_SET:
            return "catalog_only"
        if key not in selected:
            return "unrelated"
        if not steps:
            return "blocked_by_prior_rejection" if blocked else "not_run"
        return ("rejected" if steps[-1]["disposition"].endswith("REJECTED")
                else "recorded_deterministic")

    return {
        "schema": "tradelab.quant.desk-role-evidence.v1",
        "scope": "owner_local_development_only",
        "experiment_sha256": identifier,
        "intent_pins": {key: intent[key] for key in (
            "strategy_revision_sha256", "development_plan_sha256", "development_data_sha256",
        )},
        "task": task,
        "selection_kind": "evidence_query_not_dispatch",
        "selected_roles": list(selected),
        "roles": [
            {"id": key, "label": name, "selected": key in selected,
             "state": disposition(key, evidence.get(key, [])),
             "tasks": evidence.get(key, [])}
            for key, name in _ROLES
        ],
        "new_execution": False,
        "model_provider_used": False,
        "qualification": False,
        "risk_approval": False,
        "paper_eligible": False,
        "live_order_authority": False,
    }


def _onchain_role_projection(alias, selected, task, step_name, finding, evidence):
    alias, targets, skill = next(row for row in _ONCHAIN_ASSIGNMENTS if row[0] == alias)
    if selected not in targets:
        raise RuntimeError("on-chain evidence role assignment unavailable")
    digest = sha256(canonical(evidence).encode("utf-8")).hexdigest()
    step = _step(step_name, finding, digest,
                 related=evidence["mint_capture_sha256"])
    return {
        "schema": "tradelab.quant.desk-onchain-role-evidence.v1",
        "scope": "owner_local_pinned_solana_research_only",
        "task": task,
        "alias": alias, "skill": skill, "selection_kind": "evidence_query_not_dispatch",
        "selected_roles": [selected], "canonical_role_count": len(_ROLES),
        "roles": [
            {"id": role, "label": name, "selected": role == selected,
             "state": "observed_deterministic" if role == selected else "unrelated",
             "tasks": [step] if role == selected else []}
            for role, name in _ROLES
        ],
        "evidence": evidence,
        "evidence_sha256": digest,
        "evidence_hash_scope": "canonical_projection_not_persisted",
        "new_execution": False,
        "deterministic_adapter_evaluated": True,
        "model_provider_used": False,
        "qualification": False,
        "risk_approval": False,
        "paper_eligible": False,
        "execution_allowed": False,
        "live_order_authority": False,
    }


def read_rug_evidence(mint_capture, **pinned_options):
    """Run one deterministic evidence adapter, not an agent or Risk decision."""
    evidence = review_experimental_authorities(mint_capture, **pinned_options)
    return _onchain_role_projection(
        "rug", "strategy_auditor", "observe_token_authorities",
        "inspect_pinned_solana_authorities", evidence["finding"], evidence,
    )


def _exact_amount_share(amount, supply):
    return {"amount_raw": str(amount),
            "observed_supply_share": {"numerator": str(amount), "denominator": supply}}


def read_whale_evidence(
    mint_capture, *, expected_mint_sha256, expected_mint, expected_cluster,
    expected_source, evaluation_ms, max_age_ms, largest_capture,
    expected_largest_sha256, accounts_capture=None, expected_accounts_sha256=None,
):
    """Report address-free ranks and observed SPL authority concentration."""
    if (accounts_capture is None) != (expected_accounts_sha256 is None):
        raise ValueError("optional account context requires its retained pin")
    shared = dict(expected_mint=expected_mint, expected_cluster=expected_cluster,
                  expected_source=expected_source, evaluation_ms=evaluation_ms,
                  max_age_ms=max_age_ms, expected_mint_sha256=expected_mint_sha256,
                  expected_largest_sha256=expected_largest_sha256)
    ranked = inspect_largest_accounts(mint_capture, largest_capture, **shared)
    supply = ranked["mint_supply_raw"]
    authority = {"status": "not_supplied", "capture_sha256": None, "received_at_ms": None,
                 "prefix_rows_requested": None, "matched_rows_observed": None,
                 "missing_rows": None, "group_count": None, "prefix_balance": None,
                 "largest_observed_authority_group": None}
    if accounts_capture is not None:
        observed = inspect_account_authorities(
            mint_capture, largest_capture, accounts_capture,
            expected_accounts_sha256=expected_accounts_sha256, **shared,
        )
        groups = observed["observed_authority_groups"]
        authority.update({
            "status": "observed_ranked_prefix" if groups is not None else "withheld_missing_requested_accounts",
            "capture_sha256": observed["accounts_capture_sha256"],
            "received_at_ms": observed["accounts_received_at_ms"],
            "prefix_rows_requested": observed["prefix_rows_requested"],
            "matched_rows_observed": observed["matched_rows_observed"],
            "missing_rows": len(observed["missing_token_accounts"]),
        })
        if groups is not None:
            balances = [int(group["balance_raw"]) for group in groups]
            authority.update({
                "group_count": len(groups),
                "prefix_balance": _exact_amount_share(sum(balances), supply),
                "largest_observed_authority_group": _exact_amount_share(max(balances), supply),
            })

    evidence = {
        "schema": "tradelab.solana.whale_observations.v1",
        "network": "solana", "cluster": ranked["cluster"], "source": ranked["source"],
        "mint": ranked["mint"], "program": ranked["program"], "context_slot": ranked["context_slot"],
        "mint_capture_sha256": ranked["mint_capture_sha256"],
        "largest_capture_sha256": ranked["largest_capture_sha256"],
        "mint_received_at_ms": ranked["mint_received_at_ms"],
        "largest_received_at_ms": ranked["largest_received_at_ms"],
        "evaluation_ms": evaluation_ms, "max_age_ms": max_age_ms,
        "requested_commitment": "finalized", "finality_attested": False,
        "decimals": ranked["decimals"], "mint_supply_raw": supply,
        "ranked_token_accounts": {
            "scope": "observed_token_accounts_only", "rows_observed": ranked["rows_observed"],
            "rpc_rows_cap": ranked["rpc_rows_cap"],
            "ranked_balance": {
                "amount_raw": ranked["combined_observed_balance_raw"],
                "observed_supply_share": ranked["observed_supply_share"],
            },
            "unaccounted_supply_raw": ranked["unaccounted_supply_raw"],
            "largest_observed_token_account": _exact_amount_share(
                ranked["token_accounts"][0]["amount_raw"], supply,
            ),
        },
        "account_authority_groups": {
            "scope": "observed_spl_authority_not_beneficial_ownership",
            **authority,
        },
        "token_account_addresses_disclosed": False,
        "owner_authority_addresses_disclosed": False,
        "beneficial_owners_verified": False, "full_holder_coverage": False,
        "linked_wallets": None, "developer_concentration": None, "wallet_flow": None,
        "mint_safety_assessed": False,
    }
    return _onchain_role_projection(
        "whale", "order_flow", "observe_onchain_concentration",
        "inspect_pinned_solana_ranked_accounts", "observed_ranked_token_accounts", evidence,
    )


def read_onchain_comparison(
    mint_capture, *, expected_rug_evidence_sha256, expected_whale_evidence_sha256,
    **pinned_options,
):
    """Reproduce both original projections before comparing, never consume report JSON."""
    pins = (expected_rug_evidence_sha256, expected_whale_evidence_sha256)
    if not all(_is_digest(pin) for pin in pins) or pins[0] == pins[1]:
        raise ValueError("two independently retained projection pins required")
    if pinned_options.get("largest_capture") is None or pinned_options.get("expected_largest_sha256") is None:
        raise ValueError("ranked token account capture and pin required")
    rug = read_rug_evidence(mint_capture, **pinned_options)
    whale = read_whale_evidence(mint_capture, **pinned_options)
    r, w = rug["evidence"], whale["evidence"]
    for report, verdict, alias, schema, pin in (
        (rug, r, "rug", "tradelab.solana.experimental_authorities_review.v1", pins[0]),
        (whale, w, "whale", "tradelab.solana.whale_observations.v1", pins[1]),
    ):
        if (report["schema"] != "tradelab.quant.desk-onchain-role-evidence.v1"
                or report["alias"] != alias or verdict["schema"] != schema
                or report["evidence_sha256"] != pin
                or sha256(canonical(verdict).encode("utf-8")).hexdigest() != pin):
            raise ValueError("produced evidence differs from pinned projection or profile version")
    common_keys = ("network", "cluster", "source", "mint", "context_slot",
                   "mint_capture_sha256", "mint_received_at_ms", "evaluation_ms",
                   "max_age_ms", "requested_commitment", "finality_attested")
    if any(r[key] != w[key] for key in common_keys) or r["finality_attested"] is not False:
        raise ValueError("evidence projections describe different snapshots or clocks")
    context = r["observational_context"]
    group = w["account_authority_groups"]
    if (context is None or context["largest_capture_sha256"] != w["largest_capture_sha256"]
            or context["accounts_capture_sha256"] != group["capture_sha256"]
            or context["use"] != "record_only_not_developer_evidence"):
        raise ValueError("evidence projections describe different capture lineage")
    # An allowlisted scalar summary avoids publishing token-account/authority
    # addresses from either input, including the RUG checks.
    ranked = w["ranked_token_accounts"]
    largest_account = ranked["largest_observed_token_account"]["amount_raw"]
    observed_group = group["largest_observed_authority_group"]
    return {
        "schema": "tradelab.quant.desk-onchain-comparison.v1",
        "scope": "owner_local_pinned_solana_research_only",
        "selection_kind": "evidence_query_not_dispatch",
        "aliases_consulted": ["rug", "whale"],
        "canonical_role_count": len(_ROLES),
        "reproduced_evidence_sha256": {"rug": pins[0], "whale": pins[1]},
        "evidence_hash_scope": "reproduced_canonical_projections_not_persisted",
        "snapshot": {**{key: r[key] for key in common_keys},
                     "largest_capture_sha256": w["largest_capture_sha256"],
                     "accounts_capture_sha256": group["capture_sha256"]},
        "rug": {
            "disqualification_reasons": r["disqualification_reasons"],
            "unknown_reasons": r["unknown_reasons"],
            "finding": r["finding"], "research_profile": r["profile"],
        },
        "whale": {
            "mint_supply_raw": w["mint_supply_raw"], "decimals": w["decimals"],
            "ranked_rows_observed": ranked["rows_observed"], "rpc_rows_cap": ranked["rpc_rows_cap"],
            "ranked_observed_balance": _exact_amount_share(
                ranked["ranked_balance"]["amount_raw"], w["mint_supply_raw"],
            ),
            "unaccounted_supply_raw": ranked["unaccounted_supply_raw"],
            "largest_observed_token_account": _exact_amount_share(largest_account, w["mint_supply_raw"]),
            "authority_group_status": group["status"],
            "authority_group_count": group["group_count"],
            "authority_prefix_rows_requested": group["prefix_rows_requested"],
            "authority_rows_matched": group["matched_rows_observed"],
            "authority_rows_missing": group["missing_rows"],
            "largest_observed_authority_group": None if observed_group is None
            else _exact_amount_share(observed_group["amount_raw"], w["mint_supply_raw"]),
        },
        "token_account_addresses_disclosed": False,
        "owner_authority_addresses_disclosed": False,
        "beneficial_owners_verified": False, "full_holder_coverage": False,
        "linked_wallets": None, "developer_concentration": None, "wallet_flow": None,
        "mint_safety_assessed": False,
        "new_execution": False, "deterministic_adapter_evaluated": True,
        "model_provider_used": False, "qualification": False,
        "decision": "blocked_no_authority",
        "risk_approval": False, "paper_eligible": False,
        "execution_allowed": False, "live_order_authority": False,
    }


def read_onchain_review(mint_capture, **pinned_options):
    """Resolve existing RUG/WHALE observations into a research-only journal.

    This route accepts original captures and independently retained pins, not
    editable opinion JSON. It reports role work under the existing registry;
    it does not dispatch agents, call Risk, or issue a trade ticket.
    """
    comparison = read_onchain_comparison(mint_capture, **pinned_options)
    rug, whale = comparison["rug"], comparison["whale"]
    snapshot = comparison["snapshot"]
    sources = comparison["reproduced_evidence_sha256"]

    observed = list(rug["disqualification_reasons"])
    unknown = list(rug["unknown_reasons"])
    status = whale["authority_group_status"]
    context_code = {
        "observed_ranked_prefix": "spl_authority_prefix_context_only",
        "withheld_missing_requested_accounts": "spl_authority_prefix_incomplete",
        "not_supplied": "spl_authority_prefix_not_supplied",
    }[status]

    # There is intentionally no "approve" outcome. A ranked token balance
    # measures a different fact; it never rebuts an active mint or freeze
    # authority, and cannot identify a developer.
    outcome = "exclude_from_experimental_research" if observed else "insufficient_evidence"
    comparison_sha256 = sha256(canonical(comparison).encode("utf-8")).hexdigest()
    basis = {
        "outcome": outcome,
        "policy": "strict_legacy_spl_research_review.v1",
        "comparison_sha256": comparison_sha256,
        "evaluated_at_ms": snapshot["evaluation_ms"],
        "observed_disqualifiers": observed,
        "unresolved_observations": unknown,
        "context_only_observations": ["ranked_token_accounts_not_ownership", context_code],
        "official_risk_review_performed": False,
        "decision": "blocked_no_authority",
    }
    basis_sha256 = sha256(canonical(basis).encode("utf-8")).hexdigest()
    assignments = {alias: roles for alias, roles, _ in _ONCHAIN_ASSIGNMENTS}
    roles = {alias: assignments[alias][0] for alias in ("rug", "whale", "chief", "journal")}
    timeline = [
        {
            "alias": "rug", "role_id": roles["rug"], "kind": "deterministic_evidence",
            "disposition": rug["finding"], "artifact_sha256": sources["rug"],
        },
        {
            "alias": "whale", "role_id": roles["whale"], "kind": "deterministic_evidence",
            "disposition": "context_only", "artifact_sha256": sources["whale"],
        },
        {
            "alias": "chief", "role_id": roles["chief"], "kind": "deterministic_research_review",
            "disposition": outcome, "artifact_sha256": basis_sha256,
        },
        {
            "alias": "journal", "role_id": roles["journal"], "kind": "audit_projection",
            "disposition": "reproducible_not_persisted", "artifact_sha256": basis_sha256,
        },
    ]
    result = {
        "schema": "tradelab.quant.desk-onchain-review.v1",
        "scope": comparison["scope"],
        "selection_kind": comparison["selection_kind"],
        "canonical_role_count": len(_ROLES),
        "snapshot": snapshot,
        "reproduced_evidence_sha256": sources,
        "research_disposition": basis,
        "research_disposition_sha256": basis_sha256,
        "timeline": timeline,
        "evidence_hash_scope": "canonical_review_excluding_own_sha256_not_persisted",
        "new_execution": False, "model_provider_used": False,
        "qualification": False, "risk_approval": False, "paper_eligible": False,
        "execution_allowed": False, "live_order_authority": False,
    }
    result["review_sha256"] = sha256(canonical(result).encode("utf-8")).hexdigest()
    return result


def read_desk_evidence(root, identifier, *, task):
    """Read one allowlisted projection; reject bad tasks before opening anything."""
    if type(task) is not str or task not in _TASK_ROLES:
        raise ValueError("unsupported desk evidence task")
    if not _is_digest(identifier):
        raise ValueError("invalid experiment")
    with _open_existing(root) as lab:
        return _project(lab, identifier, task)


class _DeskParser(_ArgumentParser):
    def error(self, message):
        # Keep fixed legacy diagnostics without reflecting argparse's input.
        if message not in (
            "capability metadata cannot be combined with a research evidence request",
            "linked local development evidence unavailable",
        ):
            message = "Local Quant Desk evidence arguments or evidence rejected."
        self.exit(2, message + "\n")


def main():
    parser = _DeskParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--root", type=Path, action=_Once)
    parser.add_argument("--task", choices=_TASK_ROLES, action=_Once)
    parser.add_argument("--operational-capabilities", action="store_true")
    onchain = parser.add_mutually_exclusive_group()
    onchain.add_argument("--onchain-rug-evidence", action="count", default=0)
    onchain.add_argument("--onchain-whale-evidence", action="count", default=0)
    onchain.add_argument("--onchain-evidence-comparison", action="count", default=0)
    onchain.add_argument("--onchain-evidence-review", action="count", default=0)
    parser.add_argument("experiment_sha256", nargs="?")
    for option in ("mint-capture", "mint-sha256", "mint", "cluster", "source",
                   "largest-capture", "largest-sha256", "accounts-capture", "accounts-sha256"):
        parser.add_argument("--" + option, action=_Once)

    parser.add_argument("--rug-evidence-sha256", action=_Once)
    parser.add_argument("--whale-evidence-sha256", action=_Once)
    parser.add_argument("--evaluation-ms", type=int, action=_Once)
    parser.add_argument("--max-age-ms", type=int, action=_Once)
    args = parser.parse_args()
    fields = (args.root, args.task, args.experiment_sha256)
    mandatory = (args.mint_capture, args.mint_sha256, args.mint, args.cluster,
                 args.source, args.evaluation_ms, args.max_age_ms)
    optional = (args.largest_capture, args.largest_sha256, args.accounts_capture, args.accounts_sha256)
    projection_pins = (args.rug_evidence_sha256, args.whale_evidence_sha256)
    comparing = bool(args.onchain_evidence_comparison or args.onchain_evidence_review)
    onchain_count = (args.onchain_rug_evidence + args.onchain_whale_evidence
                     + args.onchain_evidence_comparison + args.onchain_evidence_review)
    if onchain_count:
        if (onchain_count != 1 or args.operational_capabilities
                or ((args.onchain_whale_evidence or comparing) and args.largest_capture is None)
                or (comparing and any(pin is None for pin in projection_pins))
                or (not comparing and any(pin is not None for pin in projection_pins))
                or any(field is not None for field in fields) or any(x is None for x in mandatory)
                or (args.largest_capture is None) != (args.largest_sha256 is None)
                or (args.accounts_capture is None) != (args.accounts_sha256 is None)
                or (args.accounts_capture is not None and args.largest_capture is None)):
            parser.error("invalid Solana evidence options")
        try:
            options = dict(
                expected_mint_sha256=args.mint_sha256, expected_mint=args.mint,
                expected_cluster=args.cluster, expected_source=args.source,
                evaluation_ms=args.evaluation_ms, max_age_ms=args.max_age_ms,
                largest_capture=None if args.largest_capture is None
                else _read_local_capture(args.largest_capture),
                accounts_capture=None if args.accounts_capture is None
                else _read_local_capture(args.accounts_capture),
                expected_largest_sha256=args.largest_sha256,
                expected_accounts_sha256=args.accounts_sha256,
            )
            mint = _read_local_capture(args.mint_capture)
            if comparing:
                evaluator = read_onchain_review if args.onchain_evidence_review else read_onchain_comparison
                result = evaluator(
                    mint, expected_rug_evidence_sha256=args.rug_evidence_sha256,
                    expected_whale_evidence_sha256=args.whale_evidence_sha256, **options,
                )
            else:
                evaluator = read_whale_evidence if args.onchain_whale_evidence else read_rug_evidence
                result = evaluator(mint, **options)
        except (ValueError, OSError):
            parser.error("pinned local on-chain evidence unavailable")
        print(canonical(result))
        return
    if any(x is not None for x in mandatory + optional + projection_pins):
        parser.error("capture options require the dedicated on-chain evidence route")
    if args.operational_capabilities:
        if any(field is not None for field in fields):
            parser.error("capability metadata cannot be combined with a research evidence request")
        print(canonical(operational_capabilities()))
        return
    if any(field is None for field in fields):
        parser.error("evidence requires --root, --task and experiment SHA-256")
    try:
        result = read_desk_evidence(args.root, args.experiment_sha256, task=args.task)
    except (ValueError, OSError, sqlite3.Error):
        # Never print local paths, strategy text, or submitted identifiers.
        parser.error("linked local development evidence unavailable")
    print(canonical(result))


if __name__ == "__main__":
    main()
