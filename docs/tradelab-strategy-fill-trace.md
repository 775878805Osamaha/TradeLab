# Strategy Tester: trace candidate fills

From Trades & fills → Closed trades, expand a trade and choose Trace fills.
The initial view includes fills inside that admitted report that match the
literal entry/exit order ID, recorded candle index and recorded side.
Entry candidates additionally require the entry action. An opposite-side
reversal can close a trade while opening another position, so an exit candidate
does not require a specific action label. Missing or unknown directions cannot
produce candidates. The context mode shows all confirmed fills on those
candles without assigning them to the trade.

These are candidates, not a one-to-one lot allocation or exact intrabar event
time. The view never changes order data, requests additional history, runs a
strategy or writes storage. Return restores the prior closed ledger's filter,
ordering, searched text, page and expanded trade. Copy page continues to copy
only the currently visible page of original receipt rows.

Reference: [TradingView's strategy report Trades tab](https://www.tradingview.com/pine-script-docs/concepts/strategies/#trades-tab)
exposes separate trade entry and exit order information. This candidate/context
control is TradeLab-specific; the reference does not establish parity.

Controlled Pine v6 witness: the broker records the first L fill on bar 1 open,
Other on bar 2 open and L closing on bar 2 close. The closed trade L spans bars
1–2. The candidate view must show 2 records versus 3 in context mode. This is
local simulation on test candles, not live trading or market evidence.

## Compact report controls

The tabs and ledger rails keep their full labels for screen readers and
tooltips. At the current text scale and font, the layout measures its full
captions before choosing localized compact captions or wrapping onto more
than one row. It keeps stable control identities and at least 44 logical
pixels per control on supported viewports, with no horizontal strip that
would hide a tab. Existing values, filters, fees, and trace receipt logic
do not depend on the rail layout.

The visual fixture uses the same verified native run, 240 × 680 logical
pixels, DPR 1, text scale 1.25 and Noto Latin/Arabic fonts in the before
and after captures. The default test fonts independently exercise reachability,
complete captions and full semantic labels at that size. These are Linux
Flutter captures and not Android or TradingView pixel equivalence.

## Closed-ledger filters

The direction selector combines All/Long/Short with the existing outcome and
literal order-ID text search. The matching count is separate from pagination
and from the total number of confirmed closed trades. A missing legacy
direction is not inferred from an unrelated fill and remains in the all-direction
set. Outcome uses the exact sign of the bounded native receipt decimal; very
small nonzero gains or losses do not become flat through floating-point
rounding. Clearing filters returns to all closed receipts without resetting
the ordering control. Strategy totals, fills, fees, and the verified candle
prefix remain unchanged.
