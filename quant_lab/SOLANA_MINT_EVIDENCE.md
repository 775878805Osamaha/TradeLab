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
