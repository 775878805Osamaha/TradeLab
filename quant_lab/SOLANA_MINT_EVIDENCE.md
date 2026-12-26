# Solana mint evidence (local read-only boundary)

The original TradeLab parser uses the published
[getAccountInfo request/response](https://solana.com/developers/docs/rpc/http/getaccountinfo)
and [SPL mint semantics](https://solana.com/developers/docs/tokens).
No PumpGrok code/skills, RPC client, wallet, SDK dependency, network I/O,
or execution hooks are used.

Call `inspect_mint(raw, expected_sha256=..., expected_mint=...,
expected_cluster=..., expected_source=..., evaluation_ms=..., max_age_ms=...)`
from an explicitly authorized capture-admission workflow. The bounded raw
UTF-8 JSON carries schema `tradelab.solana.mint_capture.v1`, cluster,
source identifier, UTC receive timestamp (milliseconds), exact JSON-RPC
request and exact response. The separately admitted hash covers the whole
envelope, not only response bytes. A numeric nonnegative safe-integer request
ID is required. Only `getAccountInfo`, `jsonParsed`, and requested
`finalized` commitment are admitted; the context slot must meet any
`minContextSlot`. Use the actual observed receive timestamp, not an
exchange clock or a claimed slot-derived event time.

An offline CLI is available on systems with safe local open flags:

```sh
python quant_lab/solana_mint_evidence.py --capture capture.json \
  --sha256 "$ADMITTED_CAPTURE_SHA256" --mint "$EXPECTED_MINT" \
  --cluster devnet --source research_capture \
  --evaluation-ms "$DECISION_UTC_MS" --max-age-ms 300000
```

The explicit user-selected file is checked after opening: a final symlink,
non-regular file, or capture larger than 8192 bytes is rejected. Reads are
limited to 8193 bytes even if the file changes. The command has no network
operation or custody interface, and is not a filesystem sandbox. Successful
stdout is one canonical JSON line; errors exit nonzero without echoing
arguments, file paths or payloads.


A checksum is an equality pin, not transport/source authentication or
finality proof. The response does not echo the resolved account or finality;
the caller is responsible for binding the capture to a trusted client,
cluster and endpoint, then admitting the immutable pin separately. This
module does not itself accept endpoint URLs, establish trust in an RPC
node, perform proofs, or decide whether to trust externally asserted capture
timestamps. This slice processes no real RPC samples in tests.

Only initialized, non-executable legacy SPL Token mint state with a
standard parsed account shape is interpreted. Supply remains an exact raw
unsigned decimal string and decimals a separate integer. A strictly valid
explicit null authority means observed absent; missing/malformed fields
reject. Stale (beyond max age), missing account and unsupported program
(including Token-2022) return unknown authorities and no supply. Future
captures, malformed claims, role/identity mismatches and payloads outside
the size bound reject. No status indicates a token is safe: liquidity,
holders, creator identity, metadata, manipulation, Token-2022 extensions,
and alert/Risk/Paper integration are outside this initial seam. Risk
clearance, execution permission, and finality attestation are always false.

## Largest token accounts joined to supply

For a bounded [getTokenLargestAccounts capture](https://solana.com/developers/docs/rpc/http/gettokenlargestaccounts),
add `--largest-capture largest.json --largest-sha256 "$ADMITTED_LARGEST_SHA256"`
to the existing CLI. Callers needing an in-process result can instead use
`inspect_largest_accounts`. This second envelope uses schema
`tradelab.solana.largest_accounts_capture.v1` and retains the same exact
request-and-response capture fields as the mint envelope. The request
specifies the same mint and explicitly requests `finalized`; this RPC method
does not document an input minimum context slot.

The two independently pinned captures must match the requested logical
source, cluster and mint, both be fresh as of the decision time, and return
the **same context slot**. The joined result is only for initialized legacy
SPL Token with positive supply. Reject empty/missing/over-cap lists, duplicate
accounts, ascending balance changes (equal balances may arrive in either
order), inconsistent decimal denominations, malformed UI strings, and
observed balances outside the known supply. Compare exact raw integer
amounts; optional approximate `uiAmount` is not used in computations.
The observed combined supply share is an exact numerator and denominator
stored as decimal integer strings, not a floating-point risk estimate.

Each row is one token **account**, not a wallet owner. Multiple rows can
belong to a single owner and a row can be a pool or custody account. The
endpoint is capped at 20 rows. Neither a reported share of one nor a
matching context slot proves all holders are known, the developer controls
any specific account, or the source/finality was independently attested.
Owner/developer attribution, wallet link analysis, risk approval, network
access, and execution are not implemented in this seam. A parser success is
not a safety clearance. Public cluster RPC availability is not assumed.

## Observed token-account authority groups

The same CLI can also take `--accounts-capture accounts.json
--accounts-sha256 "$ADMITTED_ACCOUNTS_SHA256"` along with both earlier
capture/pin pairs. The third capture schema
`tradelab.solana.token_accounts_capture.v1` uses the same independently
pinned envelope. Its
[getMultipleAccounts](https://solana.com/developers/docs/rpc/http/getmultipleaccounts)
request must select an exact ordered prefix of the ranked token-account
addresses, with explicit `jsonParsed` and requested `finalized`. This
interface accepts at most 10 requested accounts per capture and retains
the existing 8192-byte limit (individual payloads can still hit it).
The response must be in request order per the RPC contract. All captures
must be fresh at the decision time and share the exact context slot,
source identifier, expected cluster and legacy mint scope.

Each non-null positional result must be a non-executable, fixed-size
legacy SPL Token Account with the exact same mint, denomination and raw
balance as its corresponding ranked row, and have a valid initialized
or frozen state. Distinct-balance reordering fails validation. As with
the other captures, the response does not echo account addresses; if
two balances are identical, this parser cannot independently prove
network response order. The caller must have bound a trusted capture to
the RPC client before admitting the pin. Slot equality does not prove
finality or provider honesty.

If any requested response row is null, return the explicitly missing
addresses and positively witnessed rows, but no authority groups. When
all requested rows match, grouping means only that their parsed SPL
token-account `owner` fields contain the same authority address. Group
balance and fraction of original mint supply are exact integers and an
exact numerator/denominator. Authority address type is always unknown.
It may identify an individual wallet, pool, multisig, custodian, or
other authority, and does not establish a beneficial owner, holder
distribution, developer link or shared control. Delegates, close
authorities and native reserves are not substituted for the account
owner field. No state grants risk clearance or execution.

## Experimental authority rules (research only)

Add `--review-experimental-rules` to the same local CLI, or call
`review_experimental_authorities` with the independently pinned raw
captures, explicit evaluation clock and freshness window. This opt-in
profile does not alter capture inspection, the central Risk Officer's
policy, or any trading defaults. In particular, this is not the
development-backtest Risk Officer adapter or a replacement for it.

A current observed mint or freeze authority is a disqualifying
**experimental research observation**. Explicit absence means only that
the field was observed as absent; it is not a claim the token is safe.
Unavailable, stale, unsupported or missing-account evidence remains
unknown. Wrong pins, future-clock and malformed inputs reject validation.

The experimental developer concentration threshold is recorded as
400 bps (4%) but is **not evaluated**: no developer identity/beneficial
ownership adapter is qualified. Optional unique-account or authority-group
results are validated and linked by capture digest as context only.
Even a grouped SPL authority with nearly all observed supply cannot
establish a developer share. The result always reports a blocked
no-authority decision and never qualifies or authorizes paper or live
execution. No amounts, positions or orders are proposed.

## Quant Desk RUG evidence route

The Quant Desk evidence CLI can project the same original experimental
authority review into the canonical `strategy_auditor` role:

```sh
python quant_lab/quant_desk_evidence.py --onchain-rug-evidence \
  --mint-capture mint.json --mint-sha256 "$ADMITTED_CAPTURE_SHA256" \
  --mint "$EXPECTED_MINT" --cluster devnet --source research_capture \
  --evaluation-ms "$DECISION_UTC_MS" --max-age-ms 300000
```

This explicitly separated route also accepts the paired optional
`--largest-capture`/`--largest-sha256` and, only with that match, the
paired `--accounts-capture`/`--accounts-sha256`. File and provenance
checks are unchanged. This is the real, bounded, deterministic RUG
evidence query, not model or agent dispatch. It selects only
`strategy_auditor` out of the existing 24 roles; the capability catalog
still contains the same ten non-dispatched aliases. The returned hash
covers the canonical on-chain evidence projection, with references to
the independently supplied raw capture pins; it is not a stored or
signed receipt. This route does not use, create, or update an experiment,
workspace, SQLite database, authority, model provider, or trading state.

### Read-only in-app inspection

Open Research Risk Review → Advanced Diagnostics & Audit → Audit captured
token authorities. Paste the CLI projection and the `evidence_sha256` you
retained separately. The inspector matches the canonical projection, rejects
authority-granting fields, distinguishes observed presence, observed absence
and unknown, and always leaves developer concentration unverified. It does not
verify live state, authenticate the capture source, independently rerun the
raw captures, or store the pasted evidence. The screen is not an input to
the Risk Officer, Paper Trading, or any live execution.

## Quant Desk WHALE evidence route

Use the same evidence CLI with `--onchain-whale-evidence` (instead of
`--onchain-rug-evidence`) and provide the mint capture/pin plus both
`--largest-capture` and `--largest-sha256`. The optional
`--accounts-capture`/`--accounts-sha256` pair adds only correctly bound SPL
token-account authority observations. All three captures retain the earlier
independent pin, same-slot, legacy SPL and freshness requirements. This is
an offline, read-only adapter through the existing WHALE mapping; it
selects `order_flow` for an evidence query, not to run a model or agent.
It does not actually observe money flows.

The ranked-account summary reports the admitted count, cap, raw observed
balance and unaccounted supply, and the largest single observed account
balance. The authority section separately reports the worked subset
counts, total and largest observed authority-group amount where all
requested rows match. Shares are decimal-string fractions of the pinned
mint supply, not percentages or signs of developer control. With no
third capture the authority section is `not_supplied`; an explicitly
missing requested row makes it `withheld_missing_requested_accounts`,
with no group count, balance or share. Neither condition is a zero
holding or a passing risk score. Malformed, stale and incompatible account
evidence is rejected rather than silently ignored. The route publishes no
token-account or owner authority addresses, and the projected plain-data
hash links the raw captures without creating a stored or signed receipt.

The adapter does not infer a beneficial owner, linked wallets, developer
concentration, order/transfer flow, mint safety, or full holder coverage.
No risk approval, eligibility, or trading authority is created.

### WHALE concentration in-app inspection

Research Risk Review → Advanced Diagnostics & Audit → Audit captured token
concentration accepts the original address-free WHALE CLI projection and the
`evidence_sha256` retained separately. The inspector rechecks the canonical
schema, role/capture lineage and exact unsigned raw amount ratios. It shows
account ranks separately from observed SPL authority groups. Missing or
unsupplied account context does not become a measured zero. No mint or
account addresses appear in the summary; developer and beneficial ownership,
wallet flow and mint safety remain unknown. The screen neither reruns the
raw captures nor verifies finality, authenticity or current market state.
Nothing is saved or linked to a Risk Officer or trading action.

## Reproducing a common RUG and WHALE evidence snapshot

Collect the `evidence_sha256` values from separate successful RUG and WHALE
queries with identical raw capture/pin pairs, source, cluster, mint,
evaluation time and freshness window. To compare them, call the same CLI
with `--onchain-evidence-comparison --rug-evidence-sha256 "$RETAINED_RUG_PIN"
--whale-evidence-sha256 "$RETAINED_WHALE_PIN"`, still supplying the same
mint and largest-account capture/pin pairs and the original optional
authority pair. Both role results are freshly rederived from the admitted
raw inputs, not loaded from report JSON. Both expected pins must be
independent distinct values. An evidence schema mismatch or cross-snapshot
pin substitution is rejected. This is deterministic reproduction,
not signature or transport authentication; only the caller's independently
retained source pins establish the intended sample.

The result summarizes the RUG disqualification and unknown reasons and
the separate WHALE ranked-account and optional authority balance shares.
It preserves unknown coverage without exposing account or authority
addresses. A WHALE concentration observation cannot clarify a RUG unknown
or override a disqualifying observation. The adapter has no authority to
qualify a market, decide safety, resolve beneficial owners, execute
trades, write a receipt, or dispatch a model.
