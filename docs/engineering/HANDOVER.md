# HANDOVER

## 2026-12-23 · P06-27 · JNI provenance confirmed, replacement assembly requires owner approval

Run 51188614118 signed one APK. EP38 signer, package 592001 and Binder declarations passed. Handoff rejected libdartjni.so before sealing, zero artifacts. [Native-only proof](https://github.com/775878805Osamaha/TradeLab/actions/runs/51201471789) independently reproduced identical ARM64 bytes from locked jni 1.3.0. Verifier delta 337b7ae397672c16b02de455ccc67f2cec20dad5 in docs/engineering/evidence/ep39-jni-51188614118. Original rejection reproduced. Patched hash inventory replay 5/5 local. No second APK.

[Evidence](https://github.com/775878805Osamaha/TradeLab/actions/runs/51188614118/job/158101575594)

Wait for explicit authorization for one replacement assembly. Bind the tested verifier delta to an isolated copy in the sealing step, confirm imported module hash and retain all checks. Product b80486f9 unchanged. Verify complete signed runtime and encrypted artifact before delivery.

[Release](RELEASE-READINESS.md) · [Tasks](TASKS.json) · [Evidence](EVIDENCE-INDEX.md)

cTrader accounts only. AHV10 BLOCKED_SOURCE_MISSING. No main merge, force push, trading or public release.
