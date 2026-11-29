# TradingView Pine v6 reference capture scripts

These scripts collect reference evidence; they are not the original strategy and must not be treated as validated reference sources until compiled and run in TradingView itself. Save the script in Pine Editor, add it to the intended chart, verify that Pine Logs contain the expected confirmed-bar records, and export the original CSV with its chart settings. A static scope review does not replace an actual TradingView run.

## Pine v6 scope review — required before delivery

- Inspect every call to `plot`, `plotshape`, `hline`, `fill`, and `bgcolor`: each must be in global scope, not inside an if, loop, switch arm, or user-defined function. Check indentation and enclosing syntax, including assigned plot handles and multiline calls.
- Keep conditional rendering in the arguments (for example a conditional series or color returning `na`), not around the visual call.
- For confirmed-bar captures, keep `log.info` inside `if barstate.isconfirmed`; put global plots before that block when possible.
- Record static review and actual TradingView compile/run as separate evidence. If TradingView access is unavailable, explicitly mark the script unverified rather than claiming compilation.

## Known first-version issue

The owner reported TradingView compiler error CE10188: Cannot use "plot" in local scope, in the first delivered `pine_security_capture_v1.pine`. The repository copy inspected for this correction already had an unindented final plot; to eliminate ambiguity, the plot is now explicitly moved above the confirmed-bar if, with zero indentation. The log.info line and all capture fields remain unchanged. Static scope inspection passed; a fresh TradingView compile/run is still required before acceptance.

Official scope reference: https://www.tradingview.com/pine-script-docs/visuals/plots/

## Owner execution evidence — 2026-11-29
Owner reported successful TradingView capture after the correction and supplied one original CSV. Its exact SHA-256 is 87238a9f361063cddc10b9274412418f817e69267f35b1fe21819180dbfa0c32. 5385 rows, 38 fields; preserved and verified in #672, full Dart CI 46273019563 (1242/0/1). This is actual owner-supplied execution evidence, not a claim that the assistant independently opened TradingView. See integration fixture README and continuation checkpoint.
