# Stage 34: Android tools continuation acceptance

Starting point: ad7a51257c4505ff853c67d5cfa00705c14480c3.
Integration preview only; no APK, main merge, resource-limit increase or trading.

| Target | Implemented / retained | Acceptance still open |
|---|---|---|
| Custom glyphs | Original vector paths painted on a 24×24 grid (20 logical px default). Common preview action, navigation, search and compact chart tooling. RTL arrows mirror; icon-only actions retain labels. Legacy and unsupported widgets may still have built-in glyphs. | Same-device visual reference: design/metric comparison rather than recreating protected paths. More dialogs, font audit and density review. |
| Chart channels | Three ordered selections; two rails are parallel in chart space and share the verified viewport transform. Both rails and controls are hidden if any anchor is unrevealed. Colors, width, Fibonacci level visibility, undo/redo, retained existing tools. | Native reference for placement mode and log/inverted behavior; named/custom levels, dash patterns, whole-object drag and matched reference. |
| Motion | Existing gestures independent of the data engine; launch of inertia honors OS reduced animation setting. No simulated Android performance claims. | Measured physical gestures and frame presentation per [reference capture guide](stage34-android-reference-measurement.md). No new ARM64 timings. |
| Pine files | Isolated Android host proposes native SAF open/create doc, limited to one picked .pine at a time. Strict UTF-8, app-side and native 64 KiB bounds, no implicit save, and existing clipboard path retained. | Device picker flow on an explicitly authorized build: cancel, provider errors, unsupported extensions, actual Downloads export/reopen, Arabic/CRLF, and verifying no partially written file is mistaken for completed output. |
| Replay | 4,096/16 unchanged, [full Replay design and decision boundary](stage34-full-replay-admission.md). Stronger metadata/receipt guard; no index mount or grant. | 11,481/638 full secure replay context, 4,170-vector redo on target, ARM64 <500 ms p99 and <10 s cold. Existing oracle result is prior evidence only. |
| Strategy tester and private scripts | Existing verified result, equity and separate causal ledger views retained. No source access, public copies or execution-side changes to AHV10, Fractal, Forever. | Native TradingView result and Pine v5/v6 compatibility beyond tested cases. |
| Binance Watchlist | Public-only Spot endpoint, same provider, exact two-symbol allowlist. 8 s unchanged, abort and streamed 16 KiB bound. No venue redirect, automatic endpoint failover or denial bypass. Quote expires at the earlier of the trusted source horizon or 10 s after acceptance. Candles still use their existing source. | Original egress request reached a proxy and did not receive a CONNECT response in the observed temporal budget. Alternative approved public-data endpoint responded to 3 probes; only 1 fit inside the existing 8 s deadline. No conclusion about Android availability or venue outage. |
| cTrader | [Registration proposal](stage34-ctrader-registration-proposal-ar.md) with candidate independent origin, exact URLs and accounts-only scope. | Explicit approval and verification of ownership, registration, signer, signed App Link, state and independent read-only session. All off. |

**Required matched references:** installed TradingView Android; screen+device
version, physical viewport, orientation and system font scale. In AR and EN,
both themes: (1) watchlist with columns and sort menu, same assets; (2) search
empty and with category/result views; (3) chart on the same venue/symbol and
visible range, complete timeframe and chart-type sheets; (4) linear/log ruler,
crosshair and current price overlapping volume; (5) drawing controls and
style palette with channel on the same three anchors; (6) editor normal and
error states plus actual supported library/settings surfaces; (7) Strategy
Tester overview/equity/ledger, and Replay controls. Capture paired short
gesture recordings as described in the capture guide. Avoid credentials,
private strategy source, notifications, and other apps. Host evidence and
official promotional images cannot close these gates.
