# Pine calendar timestamps and formatting

The generic v5/v6 runtime distinguishes literal dates from exchange-local
calendar fields. Literal ISO dates and supported English dates use UTC when
they have no zone; the calendar signature uses explicit exchange metadata
unless the script supplies a zone. Supported zones are IANA identifiers and
fixed UTC/GMT offsets. Epoch calculations preserve signed integer
milliseconds. A civil time inside a DST gap or repeated hour is rejected
instead of choosing an undocumented instant; this is a deliberate limitation,
not a claim of complete TradingView behavior.

The calendar overload defaults absent time fields to zero, and normalizes
month/day/time overflow before resolving the local zone. The formatting path
supports fractional milliseconds, day-of-year, unpadded fields, 12-hour time
and short/full English month and weekday names. Formatting defaults to known
exchange metadata; when the venue zone is unknown, scripts must supply a zone. The exchange calendar is not inferred
from chart presentation, synthetic bars, or a local machine timezone.

The hermetic test runs actual v5/v6 scripts across historical, replay and
realtime modes. It checks benchmark UTC instants for Asia/Aden, New York
winter/summer, fixed offsets, dates before the Unix epoch, and rejected
ambiguity. This is not a TradingView capture, exchange calendar certification,
or Android acceptance.

Reference: [TradingView Pine Script time guide](https://www.tradingview.com/pine-script-docs/concepts/time/#timestamp).
