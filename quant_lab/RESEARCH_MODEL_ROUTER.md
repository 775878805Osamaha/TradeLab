# Research model router

Run the deterministic baseline with repository Python (no SDK or network):

```sh
python3 quant_lab/research_model_router.py --observations 80 --feature close --token-budget 64
cd quant_lab && python3 -m unittest -v test_research_model_router
```

The CLI prints a structured, explicitly unvalidated hypothesis and sanitized
attempt outcomes. The in-process router accepts trusted, explicitly wired
adapters in priority order. No provider is discovered or configured from external
data. Adapters receive only the admitted research request, output token limit,
and remaining time; this contract does not transfer market rows, credentials,
system instructions, risk policy, or authority. Output is bounded strict JSON:
one known family, an input-approved feature, and a bounded integer window;
duplicate and extra fields are rejected. No free-form response is executed
or retained. Provider names and normalized outcomes, not exception text or
raw responses, appear in attempt records.

A shared process-local budget reserves the policy's declared input-plus-output
upper bound before each call, even if it fails. This is not measured token
billing and does not persist across restart. Trusted adapters must independently
enforce the cap and network timeout, including any request encoding overhead.
The router stops starting calls at its deadline and rejects late output; it
does not preempt a synchronous adapter. Transient availability/timeout or malformed
outputs may advance to the next configured adapter; unexpected failures stop.
There is no duplicate registration, automatic repeat, or permissive parsing.

Only a deterministic offline baseline ships here. The failover tests include
explicit test adapters, not commercial model calls. The returned hypothesis
is not a strategy, broker instruction, validation, or authorization. No paid
providers, network client, scheduler, agent/UI wiring, or execution is implied.

For an existing owner-local research intent that already has a verified
Market Scout profile:

```sh
python3 quant_lab/local_worker.py --root <lab> draft-research-hypothesis <intent-sha256> --token-budget 64
python3 quant_lab/local_worker.py --root <lab> read-research-hypothesis <intent-sha256>
```

This separate, explicit route never starts research, a backtest, or a model
session. It stores the versioned offline hypothesis through the existing private
receipt store, binding it to the immutable intent and the exact scout-profile
digest; the existing research timeline is unchanged. Reopen requires no data
reload or provider call. The v1 receipt uses the documented deterministic
close-price trend window as an unvalidated baseline; it does not infer a
direction or score from the scout metrics. An insufficient budget creates no
receipt; reopening an existing exact receipt consumes no budget.
