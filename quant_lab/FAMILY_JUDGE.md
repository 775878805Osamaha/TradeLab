# Independent owner evaluation of additional strategy families

Use the existing separate judge process/account. The development desk has no
holdout path and never calls this evaluator. A development report or CLI input
is not authorization to execute either paper or real orders.

1. Run the standard chronological research with additional families enabled.
   Keep only the already-audited development partition in the desk.
2. In the separate judge account, use the **canonical development digest**
   reported by the independent-validator observation in the desk audit. This
   is the `pipeline.digest` of the JSON value, **not** the SHA of the pretty
   printed JSON file. Pin the exact raw CSV and manifest SHA-256 for each
   partition out of band.
3. Use the **same** owner-only ledger (directory 0700, file 0600) as the
   legacy SMA evaluation. Creating fresh ledgers does not make old periods
   scientifically independent.
4. Invoke `python quant_lab/family_judge.py --help` for paths and SHA flags.
   It reruns prespecified development screening; it rejects a mismatch or a
   zero-survivor study **before** opening either final file. A successful
   preflight freezes a deterministic choice ranked by validation score at
   2x costs, with canonical parameters as the tie-breaker.
5. The shared evaluation records an attempted holdout before consuming
   outcomes; overlapping provider/symbol windows cannot be retried with a
   different engine or artifact hash on that ledger. This does not make
   different ledger files, operators or public data confidential. The existing
   sample, costs, stress and prefix gates are unchanged. The evaluation is
   independently run, not a second implementation of the strategy math.
   It does not claim selection-corrected inference or grant approval.

Only tests use synthetic data for a positive *preflight routing* case; they
run the actual evaluator against a failing synthetic holdout and verify that
no permissions are granted. Do not read this as evidence of a finalist.
