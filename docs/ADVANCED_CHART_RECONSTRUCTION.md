# Advanced Chart integration batch

Base: `25db34a42aeda873b0fb11538cabd5eb402000f0`. Work is scoped to the existing
TradeLab chart; no second execution path, APK release or Android device claim.

## User paths and boundaries

- **Touch and axes:** the existing price/time transforms and revealed-prefix
  gesture owner are reused. Compact chart crosshair gains previous/next,
  keyboard and screen-reader actions scoped to visible revealed candles. When
  a manual price scale places the selection offscreen, the time cursor remains
  visible without a fabricated price badge. The price-gutter text measurement
  is reused during a pan/pinch while its source candle, precision and font
  remain unchanged. The time ruler remains UTC.
- **Price and amount:** Binance Spot catalogue metadata supplies the price tick
  and quantity increment *decimal places*. These are display settings, not
  order admission, rounding of the engine data, or cTrader quote precision.
  Missing or conflicting metadata is not attributed to the exchange; the
  public chart falls back to display decimals, including for tiny prices.
- **Type picker:** separates regular price styles, trade-derived modes and
  historical structures and describes why gated groups cannot be opened.
  Heikin-Ashi is synthetic; trade-derived modes require the admitted Spot
  tape. Line Break, Kagi and Point & Figure retain their confirmed-history
  read-only scope; TPO remains a gated pilot. This is not parity across Pine,
  drawings, live tape and simulated executions for every advanced type.
- **Drawings:** reuse the production drawing renderer and local drawing shelf.
  Fibonacci fan/arc use shared clipping; Elliott visibility/hit testing follow
  clipped rendered legs; Gann hit regions may not extend past the revealed
  candle-centre boundary. These do not reimplement every tool.
- **Volume:** go through Chart type, then Volume Footprint & Profile.
  Select a witnessed interval and mark the start, navigate to a witnessed
  end, and open the fixed-range profile. It totals actual buyer-/seller-
  aggressor quantity at the tape's existing price increments with a
  deterministic lower-price POC tie-break. Gaps, an unrevealed right witness,
  or missing coverage are rejected without filling from OHLCV. This is not
  a full-session or drawing-overlay profile.
- **Indicators:** edit an owned built-in's validated inputs in Manage
  indicators; review settings before Apply. The same workbench reevaluates
  actual Pine lanes. Visibility is preserved, and custom Pine sources
  are not overwritten by a built-in template.
- **Persistence:** Chart appearance saves a bounded Spot preference with
  chart type, price source and baseline, per symbol/timeframe; manual
  restore does not replace data, drawings or the Pine workspace. The
  existing viewport bookmark and drawing shelf remain separate and preserve
  their established scopes. Invalid or cross-scope bookmark writes are
  rejected and malformed restore does not change the current chart.

## Acceptance

The focused and broad Linux suites cover the paths above, including
clock/prefix fencing and fixture labeling. The opt-in end-to-end production
app harness can additionally replay unmodified provider captures using
verified SOLUSDT catalogue, quote and 256 confirmed 5-minute candles:

    TRADELAB_VERIFIED_MARKET_CAPTURE=/path/to/public-receipt.json     TRADELAB_VERIFIED_CHART_MOTION=1       flutter test test/preview34_market_verified_journey_test.dart

Pass `TRADELAB_VERIFIED_MARKET_RENDER` and the regular Arabic, Latin and
Material icon font file paths (`QUANT_AR_FONT`, `QUANT_EN_FONT`,
`QUANT_ICON_FONT`) to save the rendered motion frames and measured geometry.
The frames record pointer events pumped into Flutter on Linux. Capture
cadence, MP4 playback and layout dimensions are not Samsung frame
latency, FPS, battery or TradingView parity results. Device baselines and
sealed Replay reference evidence are not replaced by these test receipts.
