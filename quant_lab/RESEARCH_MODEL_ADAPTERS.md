# Model transports: Batch 04B

The existing research router accepts fixed provider adapters for OpenAI, xAI
(Grok), Anthropic (Claude), Google Gemini, DeepSeek, Alibaba Cloud Qwen, and a
host-local Ollama server. This is an optional Python worker lane, not an Android
provider settings implementation. It has no broker, strategy execution, tools,
Holdout, account data, or permission to place even a paper order. Default research
still runs without any model.

## Opt-in and budget

The operator supplies model IDs (not URLs). Remote HTTPS destinations are
compiled into the adapter, with OS-verified TLS, no app-controlled proxy
configuration, and no redirect following. Local means Ollama on IPv4 loopback,
not a user-configured LAN host. Remote mode defaults off and requires explicit
trusted operator configuration and credentials in environment variables. Never
embed keys in Flutter, output JSON, the repository, or app settings. Calls may
incur vendor charges; do not opt in without approving that vendor and its costs.
The transport sends a fixed prompt with admitted feature names and a bounded
window; it never uploads candles, private text or raw tool results. On invoking
routes, budget debit is atomic and committed before a call, with no refunds.
The persistent budget is a conservative **operator-set token reservation**, not a
vendor usage receipt, a monetary bound, or a vendor-side billing control.

Configuration query never sends network traffic:

```sh
python quant_lab/research_model_adapters.py status ollama my-model:latest
```

A local research call can be made explicitly if the operator has already
installed and approved an appropriate local model (nothing auto-downloads):

```sh
python quant_lab/research_model_adapters.py route \
  --provider ollama my-model:latest --observations 100 --feature ema \
  --budget-db ./local-model-budget.sqlite --budget-id local-demo \
  --token-budget 1000 --reservation-tokens 300 --max-output-tokens 64
```

Repeated `--provider NAME MODEL` options give explicit priority order and
unavailability/invalid-output failover where time and budget permit. The output
is an unvalidated hypothesis or an explanation of why there is none. A network
success alone is insufficient. Non-JSON content, incomplete provider responses,
unexpected tool calls and output outside the bounded router schema are rejected.
The synchronous stdlib transport has socket timeouts and discards late output;
a strict wall-clock kill of DNS/platform I/O and active in-flight cancellation
require an isolated supervisory worker and are not verified by these changes.

## Status / limitations

- **TESTED**: HTTP request/response, redirect rejection, and response limit on an
  actual loopback socket against a local test server, not a model; fixed remote
  request contracts through offline test doubles; missing-key/no-network path;
  concurrent SQLite debits, restart and exhausted budget.
- **PARTIAL**: fixed vendor API adapters are code implemented but have not been
  verified against live traffic or individual vendor model capabilities. A
  configured state is not an authenticated or functioning connection.
- **NOT IMPLEMENTED in this lane**: Flutter provider panel; role-level wiring;
  in-flight cancellation; metered dollar billing; provider-backed decisions
  within simulation; OpenAI Agents SDK integration (the SDK is not installed in
  the test environment).

## Batch 04D: app capability inspection

Quant Desk's Model Providers screen can explicitly ask its local research
worker for the installed adapter policy using the read-only
`provider_status` operation. This enumerates the same seven fixed transport
contracts without reading credentials or contacting a vendor. The app can
only accept an inspection-only policy: no credential inputs, no inference
and a zero-token request allowance. That allowance is an application policy,
not a provider charge limit. An unavailable worker or unexpected capability
must not be shown as verified. The local Ollama index check remains a separate,
bounded IPv4 loopback request; a listed model is not evidence of inference.
Model options, credentials, metered budgets and authorizing network inference
inside the Android app are not enabled by this inspection path.

### Concurrent host workers

In a Python host with quant_lab on the import path, pass
`research_host_budget.WorkerBudget(path, budget_id, capacity)` to
`research_model_router.route_hypothesis` as its budget. It uses the same
SQLite ledger as PersistentTokenBudget. Its connections wait up to one second
for a busy writer, including during initialization and reads. Do not treat
that as an end-to-end timeout. An unresolved debit denies the provider call.
The existing CLI and frozen EP39 payload keep their previous 50 ms setting.
