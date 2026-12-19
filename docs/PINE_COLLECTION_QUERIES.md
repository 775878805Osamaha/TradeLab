# Pine collection queries with bounded numeric receipts

The interpreter admits the [matrix](https://www.tradingview.com/pine-script-reference/v6/#fun_matrix.trace)
queries `matrix.min`, `matrix.max`, and `matrix.trace`, and the
[array](https://www.tradingview.com/pine-script-reference/v6/#fun_array.some)
queries `array.some` and `array.every`. The local profile uses observed
nonmissing numeric cells for extrema. The trace operates on a square matrix;
a missing diagonal entry yields missing output instead of an invented value.
The sum preserves exact integer arithmetic within the VM's existing range
and requires a finite float result. Empty numeric extrema/trace yield `na`.

Array quantifiers accept present boolean or numeric elements (zero is false).
The local profile rejects missing entries; empty existential and universal
queries return false and true respectively. Literal string arrays support
stable sorting and sorted indices by code-point order, with the same missing
placement as the existing numeric sorter. No query changes the existing
limits. Focused tests cover v5/v6, actual Pine interpreter evaluation, provisional
rollback and Replay checkpoint continuity. This is an explicitly bounded
compatibility profile, not a cross-platform Pine parity claim.
