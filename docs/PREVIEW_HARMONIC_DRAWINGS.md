# Preview: manual ABCD, XABCD and Cypher patterns

The three drawing tools accept four or five consecutive candle anchors in
chronological order and alternating price direction. The tool shows the next
point; an invalid or duplicate timestamp does not consume it. Undo during
placement backs up one point. Committing and adjusting any individual point
each produce one undo step. Dragging the whole drawing requires every
resulting anchor to stay in the revealed candles.

Each visible point is lettered and uses its original candle UTC and raw quote
price. The same geometry drives touch and canvas projection; log or inverted
axes do not change any underlying ratio. ABCD shows CD/AB, CD/BC, and separate
ratios for elapsed UTC and the number of revealed candle steps. XABCD shows
AB/XA, BC/AB, CD/BC and AD/XA. Cypher shows AB/XA, XC/XA and CD/XC. A zero
denominator is omitted rather than shown as a bogus ratio. Measurements only
describe the drawn points: no automatic harmonic classification, trade signal,
required forecast, or order is generated.

The existing Appearance and note UI controls point letters, ratio labels,
stroke, fill for the five-point patterns, and the saved annotation note.
All anchors and settings are bounded by the version-one shelf using additive
fields; existing drawings retain their format. Hiding the drawing or rewinding past any one anchor suppresses
the whole overlay, its selection and metrics. Nothing is
projected past the final hand-placed revealed point.

Primary behavior references: TradingView [ABCD](https://www.tradingview.com/support/solutions/43000570202-abcd-pattern-drawing-tool/),
[XABCD](https://www.tradingview.com/support/solutions/43000569909-xabcd-pattern-drawing-tool/)
and [Cypher](https://ar.tradingview.com/support/solutions/43000791680/).
Linux Flutter images use synthetic candles and do not establish Android parity.
