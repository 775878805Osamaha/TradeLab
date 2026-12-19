# Bounded Pine matrix determinant and inverse

The v5/v6 interpreter implements `matrix.det(id)` and `matrix.inv(id)` as
namespace or method calls for square numeric matrices of size 1–8. Work uses
exact rational pivots and takes a fresh matrix ID for a successful inverse.
Input values are not changed. Signed integers are kept exact, including
above 2^53; inverse outputs with fractional elements require a float matrix.
A singular determinant returns zero; a singular inverse or a missing
input cell is rejected. Nonrepresentable final numbers are rejected.

The bound is a local runtime policy, not a TradingView limit. The
pseudoinverse, rounding behavior for integer inverses with nonintegral cells,
and wider matrix sizes are not supported by this slice. Tests verify a
float inverse against an identity product, an integer cancellation witness
that would be lost by early conversion to double, failing limits, and
actual Pine namespace and method execution in v5 and v6 Replay.

Reference: [TradingView matrix guide](https://www.tradingview.com/pine-script-docs/language/matrices/).
