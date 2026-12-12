# Stage 11: isolated Jesse Spot gap execution

Invoked the unmodified public `jesse.research.backtest` engine, not its dashboard
or externally routed execution. [Jesse 3.7.4](https://pypi.org/project/jesse/3.7.4/)
wheel is MIT per its shipped license. SHA-256 verified against PyPI:
`8da083681b27272f069cc69bef297dd11f16f683d011729f03070affa0de7469`.
The resolved native companion was `jesse-rust==1.3.1`.
No dependencies added to TradeLab. Used scratch Python 3.12.16, isolated HOME,
and the same Linux seccomp boundary as [vn.py](OFFLINE_VNPY_STAGE11.md).
No external data requests, real credentials, real orders, or research holdout.

The case uses the shared long-side synthetic OHLC gap geometry with an explicit
one-minute synthetic clock, as required by Jesse. It is neither a resampling of
public candles nor evidence of native time equality across engines.
The eight native runs cross step/fast mode, 0.25/100 bar volume, and 0%/0.1% fee.
Jesse received a Strategy class through its native route API rather than a
string strategy folder. The working directory was not a live Jesse project:
no database or coordinator was used.

| Case | Entry | Protective sell stop | Fees | Net |
|---|---|---|---:|---:|
| Zero fee, both volumes and modes | Market buy 2.5 at 100 | Stop 95 fills 2.5 at opening gap 90 | 0 | -25 |
| 0.1%, both volumes and modes | Market buy 2.5 at 100 | Stop 95 fills 2.4975 at opening gap 90 | 0.474775 | -25.449775 |

Jesse Spot deducts entry fee in received BTC, so a stop trying to sell the
original 2.5 units was rejected in the native exploratory run; the verified
strategy places the stop on open using the available position, 2.4975 units.
Trade-level `qty` still says 2.5, so the order-level `filled_qty` is necessary
for quantity analysis. Both bar-volume settings produced the same full
modeled fills; the difference in order sizes at positive fee is accounting,
not a market partial fill. This improves triangulation of opening-gap stops
and shows why the models cannot be merged under a generic fee setting.
The normalized orders include Jesse's event timestamps; the stop event
timestamp is its processing clock even though price came from the gap open.
Do not compare that timestamp to another engine's raw bar-open timestamp
without clock mapping.

Three clean-environment CLI repeats of all eight cases had an identical
timing-free SHA-256 ledger
`2584921f6fdd4c0b8f8ad4da4b4a846d74c9bc96a01f16cd55b6b5fa3ebc3fbb`.
Host time including imports: median 3.041 s (2.757–3.088 s); not a benchmark
against another engine. Opt-in tests: 2/2; default suite 1 pass, one optional
skip. Jesse is retained as a research comparison, not adopted for production.
This probe does not validate futures, order book, partial fills, larger real
datasets, REST connectivity, or native TradingView parity.

```bash
# In a separate Linux environment where Jesse 3.7.4 and its dependencies were installed.
TRADELAB_JESSE_OFFLINE=1 \
python -m unittest discover -s quant_lab -p test_offline_jesse_stage11.py -v
python quant_lab/offline_jesse_stage11.py
```

## Other external engine status

Full LEAN launcher: prepared official pinned source
`58c3d0e53eae4e39b51afab36c58bba6a5fdd680` and .NET 10.0.405 verified against
Microsoft's release SHA-512. Restore reached dependency resolution; independent
requests to the official NuGet service index v3, v2 compatibility endpoint and
the DynamicInterop package index timed out. No launcher binary or full run was
produced. The existing source-method C# probe is not treated as a replacement.

Hummingbot: see [compiled OrderBook probe](OFFLINE_HUMMINGBOT_STAGE11.md).
No full bot/connector execution was performed.

FinGPT: verified [pinned multi-task adapter configuration](https://huggingface.co/FinGPT/fingpt-mt_llama2-7b_lora/blob/0e3fe7fc386a4c3ae2b45f36885c58d928f97300/adapter_config.json)
requires `base_models/Llama-2-7b-hf`. The adapter card is marked MIT and its
weight is a PyTorch `.bin`; it is not a standalone model. The
[official base model](https://huggingface.co/meta-llama/Llama-2-7b-hf)
metadata lists manual gating and a distinct base-model license. No license
acceptance, gated account action, weights load or predictions were performed.
FinGPT remains unapproved; a future run requires authorized exact base weights,
verified hashes and an isolated loader, plus an evaluation set disjoint from
known training corpora. Repository access is not a model run.
