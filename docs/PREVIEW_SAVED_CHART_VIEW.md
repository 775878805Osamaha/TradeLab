# Saved chart view (Preview)

The chart bookmark button saves horizontal zoom and the exact visible candle
nearest the center, with its UTC opening time and horizontal fraction. Opening
a fresh chart reads that bookmark once, and the same panel offers manual
restore and removal. It saves only when the user selects Save. This is a
horizontal view bookmark, not a saved drawing collection or full chart session.

The existing Preview owner supplies a scope only after verifying the public
Binance Spot fixture, source symbol and requested timeframe. The chart
additionally requires every visible input to be confirmed and rejects Replay
inputs. Other sources, local chart fixtures, accounts and Replay have no
bookmark access. The bounded payload is stored through the existing
FlutterSecureStorage integration, separate from drawings and keyed by
provider, exact symbol and timeframe. It contains no prices, data or tokens.

On reopen the UTC opening time is looked up in the currently revealed tape.
An absent candle or a clamped/unreachable view does not cause a nearest-bar
substitution, an external fetch, or a timeout that later jumps the viewport.
A new gesture, reset, lifecycle interruption or context revision supersedes
any in-flight read. Restoration does not alter chart drawings or Replay state.

Linux Flutter test witnesses simulated complete widget teardown and recreation
using injected local preferences, with a different source ordinal and a real
touch pan/pinch. Screenshots use synthetic candles. No Android storage-runtime
or cross-device behavior is claimed.
