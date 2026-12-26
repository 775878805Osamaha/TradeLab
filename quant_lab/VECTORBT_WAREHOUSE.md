# Audited Parquet → VectorBT research (Phase 05D)

The existing VectorBT training screen now accepts an already-published private
DuckDB/Parquet development snapshot. It verifies the owner-supplied CSV source,
original manifest, and warehouse receipt hashes before reading any bars. Only
the exact registered 80% development partition is eligible. The unchanged
VectorBT screen uses the training prefix only (maximum 3,000 bars), compares
its signal/fill/equity records with the existing independent TradeLab simulator,
and preserves mismatch categories. Both receive the same verified bars and
declared simulation terms. A tie or missing trade does not establish general
execution parity.

Publish the snapshot with the existing
`Warehouse.publish_development(..., approval=DevelopmentApproval(...))` API, or
reuse an existing output from the offline development infrastructure verifier.
Do not put validation/holdout data in this warehouse.

```bash
python quant_lab/vectorbt_screen.py warehouse "$OWNER_WAREHOUSE" "$NEW_REPORT" \
  --study-bars "$REGISTERED_STUDY_SIZE" \
  --development-sha256 "$OWNER_CSV_SHA" \
  --manifest-sha256 "$OWNER_MANIFEST_SHA" \
  --receipt-sha256 "$OWNER_WAREHOUSE_RECEIPT_SHA"
```

The report is created exclusively in a new owner-only file. It retains the
source receipt, exact partition digests, declared cost and fill assumptions and
per-configuration audit. The pins check integrity under an explicit owner trust
decision; they are not signatures or proof of source identity by themselves.

This is an optional offline Linux development workflow, not an Android feature,
not a Freqtrade run, and not an execution authorization. Do not add VectorBT to
the product package. Use the separately evaluated versions in
`requirements-vectorbt-local.txt` and `requirements-warehouse.txt` subject to
their license and profile notes. No services, credentials, or broker access are
needed. The public-data regression opts into the independently pinned
January 2025 Binance Spot BTCUSDT 1h archive:

```bash
TRADELAB_PUBLIC_BTC_ARCHIVE="$PUBLIC_JANUARY_ZIP" \
  PYTHONPATH="quant_lab:$PRIVATE_PROFILE" \
  python -m unittest test_vectorbt_warehouse test_vectorbt_screen test_warehouse -v
```

## Public-data witness

With DuckDB 2.0.1 and VectorBT 1.2.2 on Linux the verified Parquet snapshot
contained 744 BTCUSDT hourly candles, with a 558-candle training prefix.
The two implementations agreed for 800/800 settings, 29,086 modeled order
events and 446,400 equity observations under this one profile. The exact report
matched a direct-source run apart from elapsed time and the warehouse
provenance block. No validation or holdout was opened. This result says nothing
about Freqtrade fill rules, live-market liquidity or Samsung performance.
