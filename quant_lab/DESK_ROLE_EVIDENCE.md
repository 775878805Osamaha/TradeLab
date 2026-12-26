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

## On-chain deterministic research review

Use the existing RUG and WHALE routes to produce independently retained
projection pins, then run the evidence comparison inputs with the additional
review mode:

    python quant_lab/quant_desk_evidence.py --onchain-evidence-review \
      --mint-capture MINT_CAPTURE --mint-sha256 MINT_CAPTURE_PIN --mint MINT_ADDRESS \
      --cluster CAPTURE_CLUSTER --source CAPTURE_SOURCE \
      --evaluation-ms RETAINED_TIME --max-age-ms RETAINED_MAX_AGE \
      --largest-capture RANKED_ACCOUNTS_CAPTURE --largest-sha256 RANKED_ACCOUNTS_PIN \
      --rug-evidence-sha256 RUG_PROJECTION_PIN \
      --whale-evidence-sha256 WHALE_PROJECTION_PIN

If the original projections included token account authority context, pass
that same capture and retained pin with `--accounts-capture` and
`--accounts-sha256`. Both projections must use the same captures, clock,
scope, and profile versions. The review re-runs the existing bounded local
readers, not a pasted report or opinions supplied by a model.

The timeline has distinct steps for RUG and WHALE evidence, the Chief's
deterministic research disposition, and the JOURNAL audit projection. The
canonical 24-role registry is unchanged. An observed active authority
excludes a candidate under this experimental research profile. Absence
of active authorities still yields insufficient evidence: token-account
balances and even complete *observed-prefix* SPL owner-authority groups
do not prove beneficial ownership or developer concentration.

The review retains the two source projection digests and the recomputed
comparison identity. The disposition digest covers its own canonical
object. The review digest covers the top-level object except that digest
field itself. These are content identities, not signatures, persisted
Journal entries, or independently attested finality. This route does not
ask the central Risk Officer, confer any permission, claim agent
consensus, or connect to any provider. The scopes are tested against
synthetic wire fixtures, not verified mainnet scans.
