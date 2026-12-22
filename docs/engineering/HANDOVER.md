# HANDOVER

## 2026-12-22 · P06-27 · Empty recipient blocked the first job before assembly, corrected review pending

Owner reported provisioning the recipient. The [original protected job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51161459818/job/158007542285) received an empty PEM field. Its assembly, signing and upload steps were skipped, zero artifacts. No evidence of a mismatched certificate. Revised request cc3817d7eb244d876167feba631c1543c4de512a checks the pinned certificate plus source commitment and only the presence of the existing signer before continuing. Local checks passed 5/5 including CRLF, missing, altered and absent signer, with no PEM printed. No change to environment permissions. [Native reproduction](https://github.com/775878805Osamaha/TradeLab/actions/runs/51160689538) matched 34 inputs, 8 ARM64 libraries and 961 runtime entries. [CI 51162724640](https://github.com/775878805Osamaha/TradeLab/actions/runs/51162724640/job/158011928081) at aa2ccfdde97b9d97673da4ace7e60726f5337450 passed 15/15 Flutter depth cases and 4/4 transport cases. After suspension BTC → ETH → BTC accepts a lower independent ETH sequence and rejects a duplicate BTC snapshot. Only high-water IDs for at most 20 inactive markets are retained, no previous quotes. No live feed or phone performance claim. Isolated branch only.

Use only [51163521552](https://github.com/775878805Osamaha/TradeLab/actions/runs/51163521552). Confirm exact EP39_RECIPIENT_PEM under the existing ctrader-signing environment. Await the required GitHub reviewer. Never rerun assembly. After approval check RECIPIENT_PIN_AND_SOURCE_MATCH, package 592001, EP38 signer, APK and manifest SHA-256 and encrypted artifact. No signed APK or device upgrade yet.

[Release](RELEASE-READINESS.md) · [Tasks](TASKS.json) · [Evidence](EVIDENCE-INDEX.md)

cTrader accounts only. AHV10 BLOCKED_SOURCE_MISSING. No main merge, force push, trading or public release.
