# Pine v6 sorting by user-defined fields

`array.sort` and `array.sort_indices` accept a constant `sort_field` selector
for UDT arrays. It can be a declared zero-based field index or field name.
The first declared field is used by default. Integer, float, and string
fields are admitted. A missing field value follows the local scalar sort
policy (last ascending, first descending); a missing object ID is an error.
No input, simple or changing series selector is evaluated as a constant.
V5 UDT sorting is not enabled.

Each array is checked in full before any identity order changes. Sorting
mutates the existing array ID and preserves member aliases; sorted indices
are a new array, without mutation of their source. Existing deterministic
tie ordering is retained. This profile has tested v6 scripts, exact integer
sorting above double precision, checked invalid inputs, and durable
Replay continuation; it is not a complete TradingView parity assertion.
See [TradingView's array sorting documentation](https://www.tradingview.com/pine-script-docs/language/arrays/#sorting).
