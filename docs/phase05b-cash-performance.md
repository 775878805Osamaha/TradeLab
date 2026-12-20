# Phase 05B: Qualifying Spot performance in the Linux Desk

In the Linux research workbench, open a completed **Cash-constrained Spot
comparison**, select an arm's ledger, then choose **Verify with QuantStats**.
This invokes the already-pinned QuantStats adapter (0.0.86) against the complete
persisted equity sequence, not just a displayed ledger page. It does not run the
strategy again. The responses are scoped to the exact completed Desk job, experiment,
arm and stored ledger digest. The compact result is recalculable after reopen and
does not change the frozen research output or acquire any execution authority.

Install the existing optional `quant_lab/requirements-performance.txt` profile
on the Linux research host to run the comparison. Without it, the panel reports
unavailable. Abstention is labeled separately. Disputed metrics are suppressed by
the existing independent reference adapter. The result is measurement parity on
one equity sequence, **not** broker execution parity, validation on a holdout,
or a recommendation. Android does not expose or execute this optional host action.
