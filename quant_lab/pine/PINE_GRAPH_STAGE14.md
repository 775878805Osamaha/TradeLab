# Stage 14: bounded offline Pine persistence census

Pine VM persistence keeps aliases and snapshots each bank before evaluation.
The graph safety gate counts *all reachable field and collection cells*, even
scalar cells and aliases. Deleting a drawing does not remove the research
script's still-reachable pivot/level records. The total is not the same as its
number of FVG records or visible drawings.

On the unchanged, independently pinned Forever history and data, a baseline
census had already reached **35,786 cells in the FVG root alone** at zero-based
chart index **3,840**, UTC epoch ms **1794729600000**. It included **11,130
SwingPivot field cells** and **11,118 AnchorPivot field cells** plus their
array cells; root-deduplicated graph counts are reported separately. This is a
genuine aggregate graph cost, not a failure of the separate 100,000 array
limit or a mixed-persistence alias. The Stage 13 full-history execution
stopped at the default persistence guard; it did not prove the 180-event
native parity.

Default/app replay retains the original **100,000-cell** guard and all
rollback, alias, intrabar and depth rules. Only an explicit host-side option
allows a bounded larger persistent bank, with a hard maximum of 250,000
cells. The setting is not settable from Pine and is not inherited by nested
requested contexts. The graph still validates every update. Empty intrabar
banks skip only the redundant second validation and alias check; a nonempty
intrabar bank retains its original limits. No fixtures, scripts or references
were changed.

For a controlled offline reproduction, supply the exact privately retained
market and event exports, not another dataset:

```bash
PYTHONPATH=quant_lab python -m ict_historical_stage13 forever \
  "$NATIVE_MARKET" "$NATIVE_FOREVER_EVENTS" --origin-repeat "$NATIVE_ORIGIN_REPEAT" \
  --profile --graph-cell-budget 160000
```

Omit the explicit option to reproduce the default guard. The wrapper preserves
the known input hashes and reports the actual budget, committed peak and its
bar index; on validation failure it identifies the rejected candle and prior
committed peak. This runner mirrors native historical lookahead explicitly and
is **not** a causal strategy-admission or paper/live execution path. Passing
threshold/rollback tests does not establish event parity, and no event score
is returned for a truncated run.

The unchanged default/archived acceptance gate executed **4,608 bars**, then
matched **157/157 ordered events** (17 FVG and 140 liquidity sweeps) against
its complete **576-bar** reference in **142.644 s**. The local log SHA-256 was
`ed5c38df1996c3a5bb574af35d8c1db45c127441910b606ee09c9376bdbbc160`.
That archive uses a pinned, explicitly scoped peer outage; it is not the
independent positive SMT/Order Block historical experiment.
