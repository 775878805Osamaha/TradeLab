# TradeLab AI Quant Desk 2027: source registry

Audit snapshot: 2026-12-18 UTC. TradeLab integration baseline
[`fb47cfa`](https://github.com/775878805Osamaha/TradeLab/commit/fb47cfa2be40fdce561c7bb59d03609d668dbee0).
This is an inventory and adoption gate, **not** a dependency lock, provenance
signature, vulnerability clearance, or evidence that source code has run.
The audit read pinned primary source manifests, license files and separately
identified model cards; it did not run or install new upstream code, deploy
services, or download licensed data or model weights.

The [machine-readable registry](quant_source_registry.json) has exact official
URLs, source SHAs, dependency and platform observations, model/dataset terms,
integration/resource boundaries, and distinct upstream vs. TradeLab evidence.
Use `python quant_lab/quant_source_registry.py` from the repository root to
validate the offline inventory. The Python desk suite exercises failure to
verify claims, duplicate entries, wrong forks and missing evidence; the
checker does not contact remote hosts, install packages or authorize work.

| Priority | Source pin | Code license | Status |
|---|---|---|---|
| A | [OpenAI Agents SDK @ 510ae4b](https://github.com/openai/openai-agents-python/commit/510ae4b53f909252fab2146777f361dc14f831b2) | MIT | Research Reference |
| A | [Microsoft RD-Agent @ 484776c](https://github.com/microsoft/RD-Agent/commit/484776c211e4fbbeef03e0ec00d6bbee7362a4f4) | MIT | Blocked |
| A | [Microsoft Qlib @ 8a16503](https://github.com/microsoft/qlib/commit/8a165037314818e6d6b93dc165841e5582063a74) | MIT | Research Reference |
| A | [Kronos @ 67b630e](https://github.com/shiyu-coder/Kronos/commit/67b630e67f6a18c9e9be918d9b4337c960db1e9a) | MIT | Partially Integrated |
| A | [Google TimesFM @ ea457bd](https://github.com/google-research/timesfm/commit/ea457bd17a31c7df4d392ceef30bcb170ae1272a) | Apache-2.0 source | License Restricted |
| A | [Riskfolio-Lib @ 344b899](https://github.com/dcajasn/Riskfolio-Lib/commit/344b899eb72e5636330647f08e3c5d88a8f71a84) | BSD-3-Clause | Research Reference |
| A | [QuantStats @ d1a214f](https://github.com/ranaroussi/quantstats/commit/d1a214fb906e76f974f45cdccf923b601c67a756) | Apache-2.0 | Partially Integrated |
| B | [AGGR @ 88dfdea](https://github.com/Tucsky/aggr/commit/88dfdeadaef0099f3ad411843004c4bb7775c1e9) | GPL version 3 root license | License Restricted |
| B | [OpenBB @ 97d575e](https://github.com/openbq-org/OpenBB/commit/97d575ea360144bafb71e986040f27f9df5d6cef) | Apache-2.0 repository code | Research Reference |
| B | [Liquidation Map @ b810f2e](https://github.com/aoki-h-jp/py-liquidation-map/commit/b810f2eeb516e5995d20817f1b11c55d014adb90) | MIT root code | Research Reference |
| C | [NautilusTrader @ d01dfc1](https://github.com/nautechsystems/nautilus_trader/commit/d01dfc122bcb69183e956e3cbc84d3faf9ea4255) | LGPL-3.0-only; separate linking/distribution review | Partially Integrated (prior 1.231.0 only) |
| C | [QuantConnect LEAN @ 2f0b9b5](https://github.com/QuantConnect/Lean/commit/2f0b9b5529c817569d452e5ccac4b1aee046e0e4) | Apache-2.0 engine source | Blocked (full runtime) |
| D | [FinRL @ f99a934](https://github.com/AI4Finance-Foundation/FinRL/commit/f99a934d06d30f4816c2d06b4fcf79ce76081f60) | MIT framework source | Research Reference |
| D | [FinRL-X @ 4409abe](https://github.com/AI4Finance-Foundation/FinRL-Trading/commit/4409abe925c904e570be78ebfb5e77ac3491dff8) | Apache-2.0 repository code, distinct from FinRL MIT | Research Reference |

## Boundaries and next qualification

- **QuantStats:** already exercised through TradeLab's existing optional,
  pinned 0.0.86 Python profile. It cross-checks vetted equity computations;
  it does not replace the mobile Strategy Tester or authorize orders.
  See [the existing performance check](https://github.com/775878805Osamaha/TradeLab/actions/runs/50303753605/job/155164077345).
  Source commit and package-version evidence do not attest the wheel's artifact hash.
- **Kronos:** retain the existing [pinned native CPU research runs](quant_lab/forecast_stage9.md)
  and the [default-off decision](quant_lab/forecast_stage13.md). Narrow synthetic
  inference is not production forecasting or independent validation.
- **NautilusTrader:** keep the [isolated 1.231.0 benchmark](quant_lab/OFFLINE_ENGINE_COMPARISON_STAGE10.md)
  separate from this audit's newer 2.0.0rc12 source pin. The older tests compared
  real engine fills and recorded a thin-volume divergence; no mobile or new
  prerelease support follows. **LEAN** has a method-level witness only;
  [the full engine remains blocked](quant_lab/DESK_WITNESS_STAGE13.md).
- **RD-Agent:** do not execute generated code in the app or main worker. A
  disposable, separately qualified resource-limited environment with no host
  Docker socket, secrets, unrestricted network or Holdout is required.
- **TimesFM:** the Apache-2.0 source license does not apply to the restricted
  3.0 weights. The 2.5 weight candidate needs its own exact model artifact
  hashes, compatibility, rights and baseline tests. **AGGR:** no source or
  assets copied from GPL code; only independently implemented comparisons,
  unless a separate licensing review authorizes distribution.
- **Market intelligence:** exchange/provider rights, publication, side semantics,
  time integrity and data availability are separate. Estimates are not actual
  liquidations, and Spot prices do not supply futures funding or open interest.
- **Risk and execution:** authoritative deterministic risk and simulated broker
  remain separate from any provider or model. No third-party integration in
  this registry gets execution authority. Existing VectorBT, Freqtrade, Pine,
  skfolio, Native C/CPython and other qualified engines are preserved.
- **Before a new import:** verify approved immutable source and artifacts,
  produce resolved versions/notice inventory and SBOM, review advisories,
  isolate credentials and network, specify platform/resources, then exercise
  the exact adapter using audited fixtures. A matching hash alone does not
  authenticate upstream publication or runtime receipts.
- **Mobile:** Flutter/Native/Pine/Charts/Replay continue local. New Python
  research/model training is not scheduled on Android by this batch.
  Samsung ARM64 Android 13 gates remain separate; no APK was built.

A `Research Reference` source is reviewed but unintegrated. `Blocked` records
a runtime/security prerequisite. `License Restricted` records the specific
prohibited scope, not a blanket claim about all versions. `Partially Integrated`
requires an identified TradeLab path and a first-party runtime test for its
limited scope. No new feature is marked `Integrated` in this snapshot.

## First Strategy Tester metric slice

The closed-trade averages view uses only the existing trade ledger admitted
by the Strategy Tester's broker, source, input and revealed-prefix checks.
It does not use chart prices, open positions, sampled equity or inferred
direction. Results are in account-currency units after engine-reported fees:

- Average net win = sum of strictly positive trade net amounts / wins.
- Average net loss = signed sum of strictly negative trade net amounts / losses.
- Net expectancy per closed trade = sum of trade net amounts / all closed
  trades, including flat outcomes. It is not a prediction or an annualized rate.
- No observations in a denominator produce an unavailable dash. Known zero
  net expectancy is displayed as zero. Integer decimal accumulation avoids
  binary float cancellation; the quotient is rounded half away from zero to
  the larger of eight places or the contributing decimal scale.

QuantStats' geometric per-period expected return is not a reference for the
arithmetic currency-unit trade average. This mobile view does not run the
QuantStats package. A separate local ledger receipt will be needed before
the same figures can appear in saved Quant Lab reports; sampled equity and
trade counts alone cannot reconstruct these averages.

## E — PumpGrok functional reference, separate from the original 14 sources

[PumpGrok 0.1.0 at `0026fd9`](https://github.com/swcstudiospace/PumpGrok/commit/0026fd9edc9df1de10897ac62153aa17f5cbf0cf)
is declared AGPL-3.0-only, copyright 2026 Spectrum Web Co LLC. TradeLab
remains MIT. No PumpGrok code, prompts, skills, assets, gateway, signer or
dependencies are adopted. A separate service is not a license determination.

| Pinned object | Identity |
|---|---|
| Source tree | `c78507c422ecbcaa8c310ddd6723d71938e4887e` |
| LICENSE SHA-256 | `26b6dbe372c4726dfe3add3296b5c8e0e3cbed9fa65cdbad8b1fb8c96edf65fc` |
| pyproject.toml SHA-256 | `1650df2f74d87dad1876f49c5921bfc034dd5a2f2166e42fba4a31a884259fd7` |
| Root uv.lock SHA-256 | `c9e7eeef21f8b517a4e49d4021e71444b3ab51fb1a9292d801cf11c480440a65` |

Upstream [CI](https://github.com/swcstudiospace/PumpGrok/actions/runs/50242504181)
and [security checks](https://github.com/swcstudiospace/PumpGrok/actions/runs/50242504048)
succeeded for the pin, with the optional nightly soak skipped. Upstream
quality gate self-tests passed; a separate gates job skipped. These are
upstream results only; TradeLab did not install or run that code.
The upstream dependency inventory is **not** a TradeLab lock or SBOM.

Run `python quant_lab/quant_desk_evidence.py --operational-capabilities`
to list ten functional assignments onto the existing 24 research roles.
That command does not read local research records, dispatch tasks, call a
model, or grant risk or broker authority. It does not qualify a skill,
a token, or an execution route. Independent implementation of Solana
data admission remains separate from this source entry.
