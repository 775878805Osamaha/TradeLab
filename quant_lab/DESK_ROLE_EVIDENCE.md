# Quant Desk 2027: selected role evidence (offline)

This CLI projects persisted, owner-local development records. It does not
launch agents, run Pine, allocate portfolios, modify jobs, or connect to
providers. It leaves existing seven-role timeline and permissions unchanged.

    python quant_lab/quant_desk_evidence.py --root /path/to/owner-workspace \
      --task development_timeline <experiment-sha256>

| Query | Selected roles | Existing proof |
| --- | --- | --- |
| development_timeline | Chief Quant, Market Scout, Strategy Research | Verified existing bounded role chain, optional linked closed-bar Scout profile, and Pine / diagnostic evidence |
| backtest_receipt | Backtesting | Immutable existing Pine report; a compile rejection is not a simulated result |
| terminal_risk_followup | Risk Management | Existing persisted risk follow-up, checked with the terminal timeline, pinned Pine report and current risk policy; decision remains blocked_no_authority |

Selection is the scope of the evidence query, not dispatch or execution.
The 24 catalog roles distinguish recorded deterministic work, rejection,
not run, prior rejection, unrelated and catalog-only. Only persisted and
verified steps carry content identifiers. Development diagnostics are not
independent validation and no model ran here. New execution, model use,
qualification, risk approval, paper eligibility and live-order authority
are all false.

The CLI holds one SQLite read-only snapshot in the existing workspace
and uses bounded existing local receipt readers without reopening the market
or strategy inputs. Unknown experiments, mismatched receipts, unsupported
tasks, and missing workspaces are rejected without printing local paths
or source. A content digest checks bytes and links within the trusted
owner-local workspace; it is not a signature against privileged rewriting.

The existing Desk CI test_desk*.py discovery covers real Pine subprocess
runs, reopening without market inputs, typed rejection and scope selection,
and stable disk identity. No mobile UI, network service, credentials, APK
or Holdout is added by this slice.
