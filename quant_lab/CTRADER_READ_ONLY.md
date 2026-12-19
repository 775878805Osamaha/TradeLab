# cTrader: reconnect and verify market data without trade access

## Reconnect from the installed app

1. In TradeLab, open **الحساب → مصادر البيانات → cTrader → ربط حساب cTrader**. If the app says the old connection has expired and still shows the disconnect button, use **فصل حساب cTrader** and start again. Do not remove the app or clear its data.
2. In the external browser that TradeLab opened, confirm the authorization page is on the official cTrader ID service. Sign in yourself using the account's normal method and allow **view only** access (`accounts`, not `trading`). Choose only the intended broker account; use Demo for the first run if it carries the instruments. If the dialog asks for trading rights or the destination is not recognized, stop without granting access.
3. Return via the success page to the same TradeLab installation, then check **مرتبط** and select the intended broker account in **حساب وسيط cTrader**. A cTrader web login by itself does not link the app; the connection must begin from TradeLab so that Android can finish its verifier-bound handoff. If the browser session or handoff expires, repeat from TradeLab instead of copying the old URL.
4. Share only the connection status and the actual symbol names, timeframe and date range. Hide account number, email, balance and positions from screenshots. Never share passwords, OTPs, callback URLs, API keys, or either the cTrader or sealed TradeLab session token. Keep those out of chat, GitHub, command arguments, screenshots, logs and artifacts.

Official references: [cTrader accounts scope and authentication](https://help.ctrader.com/open-api/account-authentication/) and [manage granted apps](https://help.ctrader.com/ctrader-id/managing-ctid/open-api/).

## Minimum evidence for each instrument

- Gold **XAUUSD**, silver **XAGUSD**, NASDAQ index and the FX pairs **EURUSD, GBPUSD, USDJPY** are separate checks. Record the exact name displayed by the chosen broker and whether its account is Demo or Live. Do not assume aliases or treat a CFD, ETF or a differently named symbol as equivalent. If the broker does not list an instrument, mark it unavailable; do not substitute Binance or FXCM.
- Record the broker/server, quote basis, tick size and contract size from the instrument specification. Display digits alone do not prove tick size or contract size. Use dated, closed UTC intervals aligned to the broker's sessions and chosen timeframe. Compare exact bar times, OHLC and tick volume; note gaps or broker closures rather than filling them. cTrader does not create bars for periods with no ticks. [cTrader FAQ](https://help.ctrader.com/open-api/faq/)
- For account-backed gateway evidence, the existing importer requires a separately authorized `accounts`-scope session and exact broker symbol, account, server, timeframe, and owner-verified contract and session metadata. Do not extract credentials from the installed app or browser. If no approved secure gateway session is available, a price-only broker export is useful as broker reference evidence, but does not prove TradeLab gateway retrieval.
- A readiness check, a linked screen, a mocked regression test, and an actual broker-market capture are different results. Do not call any symbol verified until a source-specific closed-bar capture validates and a hash/receipt is retained. For claimed chart parity, use the same exact instrument/venue and UTC intervals where possible; a comparison against a different provider is not equivalence.

`python quant_lab/ctrader_readiness.py` runs public, anonymous checks only: gateway configuration and refusal of an unauthenticated session request. It never reads credentials nor opens a browser and cannot verify a broker session.
