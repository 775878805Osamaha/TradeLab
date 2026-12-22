# HANDOVER

## 2026-12-22 · P06-27 · Offline receiver tested, protected review pending

Authorization for one EP39 remains recorded. [Receiver tests](https://github.com/775878805Osamaha/TradeLab/actions/runs/51161864116/job/158008974562) at a2b83282132ba5255735da3ed8f331e77081a699: 6/6 local and 6/6 Linux CI. Synthetic CMS only. Verified manifest and recipient binding, wrong password, changed bytes, extra members and no overwrite. No device or APK result. [Native inputs](https://github.com/775878805Osamaha/TradeLab/actions/runs/51160689538) matched 34 source pins, 8 ARM64 libraries, 961 entries, 135 project hashes and 52 extensions with pinned NDK. Request 1a1f529e2ccffb3d539fccc98963327e97f43b96 still waiting for protected review.

Set EP39_RECIPIENT_PEM to the proven public certificate only in ctrader-signing before GitHub review of [51161459818](https://github.com/775878805Osamaha/TradeLab/actions/runs/51161459818). Check this run first. Do not repeat assembly. Require APK_SHA256, MANIFEST_SHA256 and CMS_SHA256 and retrieve ciphertext within one day. Samsung upgrade remains post-install.

[Release](RELEASE-READINESS.md) · [Tasks](TASKS.json) · [Evidence](EVIDENCE-INDEX.md)

cTrader accounts only. AHV10 BLOCKED_SOURCE_MISSING. No main merge, force push, trading or public release.
