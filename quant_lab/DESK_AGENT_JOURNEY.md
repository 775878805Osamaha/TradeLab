# Batch 04B: unified owner-local development journey

From a previously pinned TradeLab development intent:

```sh
python quant_lab/desk_agent_journey.py --root <owner-local-lab> run <intent-sha>
python quant_lab/desk_agent_journey.py --root <owner-local-lab> read <session-sha>
python quant_lab/desk_agent_journey.py --root <owner-local-lab> run <intent-sha> --resume <session-sha>
```

The original Pine runtime executes the pinned strategy if necessary. The deterministic
Desk session then consumes its receipt and persists its opinions. On the exact same
development data, the three-arm ablation runs a separate fixed research strategy;
it is not a comparison of the owner's strategy or a comparison between model providers.
The ablation's training decisions are computed before the forward slice is observed,
and do not consume the Desk session's full-development-window opinions. The separately
scoped comparison is stored against the immutable agent session; a repeated read
does not execute either engine again. The two workers use sequential, non-overlapping
leases rather than nesting or opening another queue.

An unavailable comparison leaves the agent session recoverable via its session SHA.
The comparison exposes its own limited causal test, not independent production
validation, Holdout, cross-engine equivalence or any execution approval. This CLI
has no model calls, ticket creation, Android integration or order permissions.
