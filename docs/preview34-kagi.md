# Traditional Kagi in Engineering Preview

[TradingView's description](https://www.tradingview.com/support/solutions/43000502272-learn-to-use-kagi-charts/)
defines the Traditional calculation as a user-set absolute reversal and
describes green rising and red falling paths joined by shoulders and waists.

TradeLab implements that close-based Traditional profile on qualified,
confirmed Binance chart windows only. Every selection resolves to its exact
original candle close and UTC timestamp through the scoped market event tape.
Missing time ranges visibly interrupt (rather than fabricate) a Kagi path.
The event axis and zoom operate on directional legs; returning to the main
chart preserves its state. Amounts accept Arabic or ASCII decimal input,
then show the accepted normalized value.

The public synthetic fixtures compare an independent batch oracle across
1,400 closes and four reversal sizes. They cover exact threshold equality,
gaps, warm-up, bounded causal reveal, chart routing, invalid input and
crosshair. Percentage/ATR sizing, projected lines, live market data, Pine,
paper trading, drawing and Replay integration are not in this isolated mode.
Linux widget captures do not establish TradingView or Android parity.

## Confirmed-close inspection

A horizontal slot still represents one entire directional leg. Tap a leg to
inspect its final confirmed close; use the two inspection arrows to step
through the actual causal extensions inside that same leg. The vertical
crosshair stays in the leg's slot, and the horizontal crosshair follows the
selected close, not the leg's final tip. Each point has its own source UTC.
Source bars that do not extend or reverse the path are not made into Kagi
points.

An absolute reversal change preserves the exact inspected source identity if
it still contributes to a displayed leg. Otherwise the readout explicitly
indicates no point instead of substituting the newest market price. Returning
to a qualifying reversal restores the prior inspection. The 480-leg bound
and gap, close-only, and read-only contracts are unchanged.

The optional Linux archive witness loads the checksummed Binance Vision
BTCUSDT 15-minute closed window (Dec 1, 2025 00:00–20:00 UTC). At a fixed
500 price-unit reversal it produces 11 legs; the last leg's selected
source closes are 84,791.92 at 18:45 UTC and 84,738.33 at 19:30 UTC.
The test verifies both original prices and UTC times through the actual
chart route. Capture uses `TRADELAB_KAGI_PUBLIC_EVIDENCE`; the archive
fixtures use `TRADELAB_COMPARE_PUBLIC_RECEIPT` and
`TRADELAB_COMPARE_PUBLIC_15M_RECEIPT`. Evidence is historical Binance
data rendered on Linux, not live quotes or a TradingView parity result.

## Visible viewport and RTL

The standalone Kagi canvas now fits its price ruler to intersecting leg
slots. It paints the visible range plus at most one forward leg's incoming
connector, without including that offscreen leg's vertical range. Gaps
still terminate a path. The right-hand price axis and chronological LTR
plot are retained in Arabic, while the rest of the route follows user
locale. Panning changes display scale, not the exact inspected UTC.

The 320dp synthetic test retains 480 legs in two separated price bands:
right reads 900–912, then the historical left viewport reads 100–104.
The optional independent Linux route capture uses BTCUSDT 15m from the
checksummed Binance Spot 2025-12-01 public archive (80 admitted closed
bars, no live data or new request). Neither check measures Android speed.

## Causal ATR display profile

The optional Causal ATR mode derives true range from each confirmed
original candle's high, low and prior close. It seeds and smooths with
Wilder's method, rounding up to the existing eight-decimal price unit
at each update. The reversal comparator uses the previous completed
ATR, not the current candle's wick or any later value. Each contiguous
source segment needs 2–100 configured bars to warm up; defaults to
14. Gaps restart ATR and the synthetic leg. It does not project a
partially formed line, rewrite old signals, or supply prices to a
strategy. Traditional remains the default fixed-reversal mode.

This is a separately labeled TradeLab implementation of an ATR-derived
threshold, not evidence that TradingView uses our causal rounding or
identical historic bar sequence. Settings switches preserve the inspected
raw close only when still represented by the selected profile.

## Compact method settings and scope

The Advanced Chart remembers the last applied Traditional absolute amount,
the last applied ATR length, and the chosen mode separately. A draft does
not save merely because the chart is closed, and invalid input cannot
replace a working preset. On re-entry it restores that method and applied
values only for the identical venue-qualified symbol and chart timeframe.
The session store is bounded to sixteen keys, owns no market price,
selection or timestamps, and lives only in the mounted Advanced Chart.
An archive route remains independent and starts from its own defaults.
An unavailable result reports no qualifying data rather than silently
switching methods.

The controls use matching 48dp targets and distinguish the currently
applied value from the draft in English and Arabic. Tests verify a
BTCUSDT 15m preset does not carry over to 5m; the earlier preset returns
unchanged on returning to 15m. Only qualified closed historical data
continues to feed either profile.
