# Stage 34 continuation acceptance
Base: b2e7d992a6580c69509595afdd50e38f3bbb101e. Isolated integration branch; no APK.

| Screen or interaction | Verified local function | Still required from matched TradingView Android |
|---|---|---|
| Watchlist / markets | Columns for symbol, last, rolling 24h %, sorting both ways, favorites, asset filters. Unavailable quotes are not replaced with zero or another feed. Prices use an allowlisted Binance Spot snapshot, not execution bid/ask; cTrader remains offline. | Open both asset categories and sort menus in AR/EN, light/dark; same symbol list, exchange and capture moment. Measure row heights, column widths, glyph shapes and typography, not stale timestamped values. |
| Search | Local filtering by symbol, English/Arabic name, provider and category; result includes venue and instrument name. | Empty search, query BTC/ذهب, crypto/forex/metals, and selected/empty states; same locale, type scale and DPI. |
| Chart / bottom sheets | Chart type is candles or close-only line (no new engine path). Selected interval shown; 3m, 30m, 4h, 1D enabled on the existing Binance feed. Scrollable sheet has independent drag affordance. | Same symbol, exchange, candle OHLCV, timeframe, zoom, viewport and acquisition time. Capture closed/open drawing, timeframe, type, axis and indicator panels. |
| Drawing | Fibonacci retracement and price/time measurement added. Both anchors must already be revealed in Replay. Existing rectangle, line and price axis tool fences retained. | Original Fibonacci levels/styles, channels, measurement overlays, and recorded creation/edit/drag across presets. Channels and drawing settings are not represented by the two new tools. |
| Editor / results | See feature tests and the evidence bundle; recordings must distinguish editor from Pine execution. | Native editor normal/selected/error states, private/local library states with secrets removed, Strategy Tester overview, equity, list, and row details. Capture both layouts; unavailable native surfaces remain explicitly missing. |
| Motion / device | Host gestures only; no new Android build. | Short native recording including pan, pinch, deceleration and opening/closing the same sheet; touch and compositor traces are separate prerequisites for quantitative parity. |
| Replay | Enhanced receipt authenticates the detached preview-session scope and reports prepared and audited counts separately. Android preview retains 4,096-bar and 16-preparation-target guards and rejects supplemental feeds in this UI. | 638 anchors belong to a full 11,481-bar signed context, not an interchangeable shorter feed. An exact authorized script/data/feed contract and a route that can represent it are prerequisites. Do not weaken HMAC or report full coverage from the current preview. |
| Account / settings | Isolated account without trading; read-only approval dossier below. | Android settings and account sheet in both locales/themes, excluding identifiers and private account information. |

All reference requests above need device and app versions, capture dimensions,
text scale, theme and locale. Native recordings are not inferred from official
promotional art. Host screenshots are generated from the actual widget tree;
historical or synthetic fixtures are identified in their evidence receipts.

## cTrader: known values vs unset deployment values
Protocol source: [ctrader-preview-oauth.mjs](../vercel-gateway/ctrader-preview-oauth.mjs).
- Intentional preview package: `com.tradelab.engineeringpreview34` (code contract, not an installed/signed package).
- OAuth scope: `accounts` only. Authorization endpoint: `https://id.ctrader.com/my/settings/openapi/grantingaccess/`.
- Callback path: `/auth/ctrader/preview34/callback`; Android return path: `/tradelab-preview34/ctrader-return`.
- Credential audience: `tradelab.preview34.ctrader`; entry window 10 min, handoff 2 min and session at most 1 hr.
- Approved isolated HTTPS origin, independent registered client ID and SHA-256 of the actual preview certificate: **not assigned/verified**. Existing production values and test constants are not candidates. No registration, deployment, OAuth exchange or activation performed.
- Before registration: approve ownership of the isolated HTTPS domain and a stable signer, and review the exact callback constructed from them. Before activation: confirm state echo and accounts-only privilege using an authorized demo separately, validate signed Android App Links and fail-closed cross-instance atomic claim store. See [owner approval checklist](stage34-ctrader-read-only-approval-ar.md).

References: [official TradingView watchlist behavior](https://www.tradingview.com/support/solutions/43000745825-mastering-the-tradingview-watchlists/),
[Binance Spot public REST](https://developers.binance.com/en/docs/products/spot/rest-api),
[cTrader accounts auth](https://help.ctrader.com/open-api/account-authentication/).
