# Reproducible local AI Quant Desk ablation

Run with an existing local **development** intent:
```sh
python quant_lab/desk_agent_ablation.py --root "$OWNER_PRIVATE_LAB" DEVELOPMENT_INTENT_SHA256
```

The worker rechecks the experiment and its pinned market artifact. Only a
400–2,400 bar contiguous Binance Spot last-trade tape with an admitted tick
size is supported. This uses the existing historical Pine executor and worker
lease; no generated source, external network/model, or separate broker.

| Arm | Decision policy |
| --- | --- |
| Zero policy agents | Fixed EMA 16, picked in advance |
| One policy agent | Select the candidate with highest training net P&L |
| Multiple policy agents | Return and drawdown reviewers rank the same candidates; an independent research veto rejects no-closure windows and windows with drawdown above 100 quote units. Rank-sum reconciles the remaining opinions. |

All arms use the same frozen Pine template, 10,000 starting capital, one unit,
0.1% commission per fill, one tick slippage, no pyramiding, and next-bar-open
execution. No eligible selection uses a flat arm, not a substituted strategy.
EMA candidates 8/16/32 use only the first 60%; five bars are excluded before the
shared forward evaluation. Forward state is initialized from scratch for each
candidate. Open positions are marked, not automatically liquidated; report net
closed P&L separately from open P&L and equity. Identical selected parameters
share the same deterministic evaluation. No significance or generalization
claim follows from this one development split.

The JSON envelope binds canonical report bytes to a SHA-256 digest for
reproducibility, not source authentication. The fixed template is separate from
the strategy registered on the development intent. This is an experimental
policy ablation, **not** an LLM, ten-agent orchestration, or a VectorBT,
Freqtrade, QuantStats parity result. It is not an execution qualification or
authorization; Holdout is not read. This CLI emits a receipt, but does not
publish, dispatch, or save a trade ticket.
