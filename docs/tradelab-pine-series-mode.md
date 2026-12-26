# Bounded `ta.mode` support

TradeLab Pine v5/v6 supports positional and named `source`/`length` for
`ta.mode`. The compiled call site selects from its last full window of
non-`na` exact observations. Ties select the smallest tied value; distinct
float values are not rounded into a shared bucket. An integer observation
is not converted to a float before deciding the winner.

- Literal length: 1–10,000, with a window no larger than the literal.
- Nonliteral length: 1–5,000, retaining bounded call-site history so growing
  the width can reuse earlier admitted observations.
- Invalid bounds/types produce a script error; incomplete windows return
  `na`. Existing runtime and authentication limits are unchanged.

The tests exercise both Pine versions, width changes, ties, adjacent binary
prices, integer precision, missing values, live rollback, durable Replay
and confirmed higher-timeframe observations. These are local semantics and
do not constitute a TradingView Android or native-runtime parity claim.

References: [TradingView release notes](https://www.tradingview.com/pine-script-docs/release-notes/)
and [Pine v6 Reference](https://www.tradingview.com/pine-script-reference/v6/#fun_ta.mode).
