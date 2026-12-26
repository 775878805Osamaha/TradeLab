# Named parameters on runtime map and matrix operations

Supported named arguments in Pine v5/v6 now use the same mutation and rollback
path through all three forms: `map.put(id=ledger,key="close",value=close)`,
`ledger.get(key="close")`, and `(totals).get(column=1,row=0)`.
Covered map operations include put, get, contains, remove, size, keys, values,
copy and clear. Covered matrix operations include cell reads/writes, row/column
copies, counts, transpose, swap, reshape, reverse, fill and submatrix.
Bounds/shape, value typing, runtime storage caps, insertion order and rollback
are unchanged. Named map put_all and other unsupported operations remain
outside this profile.

Local tests cover reordered, duplicate, missing and unknown parameters;
Pine v5/v6 namespace and method syntax; and unconfirmed mutations discarded
before the confirmed result, including signed Replay checkpoint continuation.
A TradingView capture was not made.

References: [TradingView Pine maps](https://www.tradingview.com/pine-script-docs/language/maps/)
and [TradingView Pine matrix reference](https://www.tradingview.com/pine-script-reference/v6/#fun_matrix.get).

## Admission of elementwise numeric addition and difference

`matrix.sum(id1, id2)` and `matrix.diff(id1, id2)` now compute new,
independent matrices. Accept equally shaped matrices of the same numeric
element type or a concrete scalar admissible by that element type. Cells that
contain missing data propagate missingness; inputs are not modified.
Non-finite float or out-of-range signed integer results fail closed.
Mixed matrix types and int matrices with float scalars/dedicated overloads
are outside the admitted profile. See [official matrix calculations](https://www.tradingview.com/pine-script-docs/language/matrices/#special-calculations).

## Bounded matrix products

`matrix.mult(id1, id2)` supports matrix × matching matrix, matrix × a typed
column vector, and matrix × concrete scalar. The first and third return new
matrices, the second a new array. Every output dot with a missing contributor
remains missing. Work and output size are checked before result allocation and
multiplications charge the VM's unchanged per-update statement budget (including
several calls in one update). This is a local admitted subset, not a report of
TradingView parity. Mixed matrix types and zero-width dot products are rejected.
