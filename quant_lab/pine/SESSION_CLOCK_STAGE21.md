# Bounded session clocks

TradingView's [time-based sessions documentation](https://www.tradingview.com/pine-script-docs/concepts/sessions/#using-time-based-sessions)
explains that the timestamps returned by the session overload describe
its own scheduled bars, not necessarily the chart's actual candle edges.
For example, a nominal one-hour session bar can end at 11:30.

The local runtime now constructs those timestamps for a supported
intraday subset: an explicitly supplied custom clock session with
aligned chart bars and an equal or integer-multiple target duration.
Each segment has its own anchor; a segment's last bucket is clipped by
its scheduled end. Splits return missing values in the break.
Weekdays and overnight sessions use Pine's Sunday-through-Saturday
numbering and trailing-day convention. The timezone is the explicit
IANA name, a bounded fixed UTC/GMT offset, or the declared exchange
timezone. Scheduled times are calculated from wall-clock rules, not
future prices. The actual chart timestamps and candle values are not
changed. Named timeframe/session/timezone arguments are validated.

Misaligned grids, overlapping active intervals, ambiguous/nonexistent
DST boundaries and unsupported higher calendar shapes are rejected.
There is no new exchange holiday calendar or provider resampling,
no prediction of actual future opens or closes, and no claim of
support for named TradingView exchange subsessions, bars-back overloads,
arbitrary DST schedules, or weekly/monthly session bucketing.
Without an explicit custom session the prior behavior remains.
This change does not affect engine or product resource limits.

[Local witnesses](../test_pine_session_clock_stage21.py) cover clipping,
split/overnight sessions, actual vs scheduled timestamps, changing UTC
offset across a US DST boundary, semantic misuse and unchanged causality.
The public [v5](probes/session_clock_stage21_v5.pine) and
[v6](probes/session_clock_stage21_v6.pine) probes are new independent
native-verification inputs (BTCUSDT 5m, UTC, 2026-12-08 00:00–01:55).
Do not treat local fixtures or vendor documentation as fresh native
execution of these probes.
