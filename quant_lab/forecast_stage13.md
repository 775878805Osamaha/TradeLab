# Stage 13: Kronos remains optional and research-only

Replayed the retained Stage 12 pinned native **synthetic** payload
(`b2bf5b862abde619c8c6da965ae5e815169e9ad3d6bbaf93969a17f968cf0264`)
without generating any new predictions. Its source file SHA-256 remained
`6f30d2a6ec29f6c39841bdf8192fe8356af82bc0c1c03aa8ad02c396652f8aad`.
The consumer checks the exact archived pins and seed plan, raw path digests,
and Stage 12 geometry decisions before scoring. The fixture feed and the
native output are not replaced with synthesized forecasts.

## Representation and selection

Represent the high and low as the body envelope plus nonnegative excursions
for diagnosis only. Compared with unmodified native OHLC, the constrained
envelope changed **453 of 1,584 base candles**. Every changed candle places at
least one excursion exactly on the body; this creates a point mass, not
calibrated tails. Mean range rose from **33.671 to 35.842 bps**; largest
increase **60.155 bps**. The native range is signed, so inverted native
ranges are not concealed. Neither the open nor close is changed, so a
close-only score cannot demonstrate a benefit of this transform. This is
post-decode projection, not an upstream constrained decoder. It emits no
corrected candles and cannot serve stop/limit logic.

Strict native complete-path coverage remains **11 of 24** origin/context
pairs. Compare the same 24 opportunities (including unavailable predictions)
and the 11 strict survivors separately. This avoids comparing a selected
subset of one method with the full cohort of another. Cases have repeated
contexts; this is a descriptive sensitivity, not independent statistical
evidence.

## Cost sensitivity, not P&L

Take the sign of the forecast median's change from latest observed close.
At leads 1, 8, and 22, apply the same fixed **25 bps** activation threshold
to all forecast policies and causal baselines. Vary a symmetric assumed
round-trip haircut over 0, 10, 25, and 50 bps. Measure signed realized
close movement less that haircut, without fees inferred from market
data, price-path assumptions, fills, capital allocation, simulated
positions, or use of the 550-cell execution grid. Inactive/missing cases
contribute zero to the per-opportunity measure; selected-only results
report their actual denominator and use null if none. A zero persistence
score at this activation threshold means it made no directional selection,
not a favorable realized return.

At a **25 bps haircut**, mean basis points per opportunity:

| Lead | Full native close | Full strict close | Full empirical returns | Full moving average | Matched native close | Matched strict close | Matched empirical returns | Matched moving average |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | -5.925 | -4.963 | 0.000 | -4.370 | -10.975 | -10.829 | 0.000 | -6.231 |
| 8 | -28.122 | -4.627 | -1.018 | 20.645 | -32.022 | -10.095 | -11.509 | 47.566 |
| 22 | 20.919 | 15.703 | 43.333 | -5.256 | -7.346 | 34.261 | 2.524 | 7.731 |

The lead-22 strict result on the matched subset reflects four selected cases
out of 11. Across all 24 opportunities, empirical returns lead strict
15.703 bps with 43.333 bps and 16 selected cases. The contrast does not
demonstrate robustness, tradability or market value. The scored receipt
also includes persistence and drift, all four costs, selected-only means,
and selected counts for every baseline and subset.

## Gate and reproducibility

Integration remains **off by default**. The optional diagnostic can read
retained pinned draws; its receipt cannot approve strategy acceptance,
paper execution, live execution or opening a holdout, even when geometry
coverage is complete. Before any reconsideration: independently document
the training cutoff and checkpoint, preregister an external comparison
against causal baselines, demonstrate coverage/calibration for any OHLC
use, and obtain separate explicit authorization. No market claims or
orders and no holdout access occurred.

```sh
PYTHONPATH=.:quant_lab python -m quant_lab.forecast_stage13 PRIVATE_STAGE12_NATIVE.json stage13_kronos_decision.json
PYTHONPATH=.:quant_lab python -m unittest discover -s quant_lab -p 'test_forecast*.py'
```

Scored diagnostic file SHA-256:
`543bcadd0e12eaea2f95aa26e282df801d6063f6f6cb5fa3c61b20700ebd1062`.
