# Pine array rank and standardization

Numeric arrays support the namespace and method forms of
`array.percentrank`, `array.percentile_linear_interpolation`, and
`array.standardize` in the offline v5/v6 VM.

* Percent rank counts comparable samples at or below the value in the
  requested original slot, including ties. Missing samples are not
  counted; a missing reference slot yields an undefined result.
* Linear interpolation uses the zero-based percentile position between
  the smallest and largest nonmissing orders. The source is not sorted
  in place. Interpolation performs one exact two-value convex combination
  before returning the final float or integer.
* Standardization uses population mean and standard deviation, returns
  a new typed array, retains missing positions, and returns missing
  values when variance is zero. A scaled axis avoids subtracting
  opposite extreme finite observations directly.

Integral return variants truncate fractional output toward zero in
this profile. Coercion of fractional integer results, missing edge cases,
and float parity with the native TradingView renderer have not been
independently captured. The existing array-cap and index policy remain
unchanged. Tests cover v5/v6 call syntax, replay, mutation isolation, ties,
sparse inputs, finite extremes, and orders above 2^53.

Reference: [TradingView array calculations](https://www.tradingview.com/pine-script-docs/language/arrays/#calculations-on-arrays).
