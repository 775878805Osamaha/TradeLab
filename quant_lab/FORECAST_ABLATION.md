# Research-only forecast ablation

The model-independent gate compares forecast closes with persistence (the last
known close used at every lead). Both use the same predeclared OOS timestamps,
instrument and timeframe. It passes only the closed prefix and future **times**
to the predictor. Missing data in the fixed-time grid, a missing checkpoint
cutoff, a later checkpoint, a truncated horizon and invalid predictions fail
the run, rather than dropping individual targets. Score per-lead bps MAE and
skill relative to persistence. Nonoverlapping target windows are not generally
independent; no statistical or trading qualification is implied.

## Kronos review (not run)

- Official [repository at 67b630e](https://github.com/shiyu-coder/Kronos/tree/67b630e67f6a18c9e9be918d9b4337c960db1e9a);
  official [Kronos-base model card at 2b55474](https://huggingface.co/NeoQuasar/Kronos-base/tree/2b554741eca47781b64468546e77fef3e85130e6).
  Repository and model revisions are separately pinned candidate metadata, **not**
  verified local weight bytes. The official model-card API reports MIT and the
  candidate model repo modification date of 2025-09-09; neither is training
  cutoff evidence or clearance for downstream data redistribution.
- The [original paper](https://arxiv.org/html/2508.02739v1) describes broad,
  international K-line pre-training and OHLCVA inputs. The reviewed paper
  section and model card did not establish an exact training cutoff mapped to
  these specific released checkpoint and tokenizer revisions. Historical
  experiments already used prior datasets; do not call them out-of-sample for
  Kronos based only on a publication date or upload name. Do not substitute
  synthetic, FXCM, or differently sourced prices to make a missing input fit.
- To qualify a local run: retain independently verified checkpoint and tokenizer
  artifact SHA-256 and paired revisions, upstream training/fine-tuning cutoff
  and availability records, data-source receipt, and a frozen context, horizon,
  OOS grid and sampling seeds/settings. Isolate inference from the truth data.
  The runner's `Close` rows are scoring inputs; an eventual OHLCVA model adapter
  needs separate audited provider rows for precisely the passed timestamps
  and must never fabricate missing volume/amount. Any trading A/B would be a
  separate, frozen simulation with identical execution/risk/fee settings and
  no changes to the sealed holdout. No weights or remote model calls were used.

## Optional Google Gen AI review boundary

[Official structured-output documentation](https://ai.google.dev/gemini-api/docs/structured-output)
supports a schema-constrained JSON response. That can constrain form, not
establish semantics or grants. A future owner-approved review may accept a
minimal redacted/static JSON envelope and return review annotations that are
locally revalidated; it must have no execution tools, authority to change risk,
orders, sealed holdout access, or account/tokens in the payload. No SDK
installation, login, API key, remote request, or cost was needed here.

## Prospective 550-cell design

`forecast_grid.py` applies the same 22 leads and 25 fixed absolute move
thresholds (5–125 bps) to the same paired origins. It pins the declared
model/config and exact ordered close-scoring view and rejects rows past the
research boundary. Cells are correlated diagnostics, not independent tests,
trade simulations, selection results, or authorization to deploy. A content
fingerprint does not verify timestamp or checkpoint provenance by itself.
No Kronos weights were executed or final holdout opened in this change.
