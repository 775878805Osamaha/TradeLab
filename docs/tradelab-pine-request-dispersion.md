# Causal request qualification for Pine dispersion

`quant_lab/test_pine_request_dispersion.py` covers Pine v5/v6 with
`ta.stdev`, sample `ta.variance`, `ta.dev`, and `ta.bbw` in:

- Confirmed 15-minute `request.security` from a 5-minute chart, with explicit
  positive offset and both gap settings. Unoffset lookahead stays rejected.
- 5-minute `request.security_lower_tf` arrays on a 15-minute chart, with
  exact UTC close ordering, warmup, every array slot, and observation cutoffs.
- Realtime failure, rollback and durable Replay continuation for both paths.
  Poisoned developing observations do not become sealed historic inputs.

The numeric oracle uses independent 55-digit Decimal mean, squared/absolute
deviations and square-root calculations. It only considers fixture bars
closed by each observation cutoff. The default fixture is synthetic and
works offline without optional dependencies. With the previously held public
paired Binance BTC/ETH artifacts, set both
`TRADELAB_DISPERSION_REQUEST_PUBLIC_5M` and
`TRADELAB_DISPERSION_REQUEST_PUBLIC_15M` when running the same test.
Both files are checked against exact SHA-256, complete grids, source and
run-time bounds before use. No market data is fetched, added to Git, or
claimed to be current. This is local engine evidence, not a native TradingView
witness or Android test.
