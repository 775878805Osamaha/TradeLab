# Phase 06 | Binance public collector isolation

2026-12-20. Supersedes the earlier collector quarantine only for a clean CPython 3.12 Linux x86_64 environment using the exact updated profile. No upstream orjson patch is claimed. Other environments and installed clients are not certified.

## Reachability

The previous ccxt 4.5.96 profile required orjson on this platform. CCXT can import the accelerator automatically for response parsing and serialization. Public market discovery, rolling quotes, server time and candle reads use binance_public._transport. Remote JSON decoding was reachable. The presence of a particular buffer type or nested serializer condition was not established. No exploit testing. The new pin makes the accelerator an unrequested extra. The collector refuses an importable or loaded orjson module before constructing the exchange and requires CCXT's standard-library JSON parser.

## Advisory register

PyPI version JSON and OSV were checked for the retired pin. All four list 3.13.0 and no fixed release was documented in the PyPI response. The OSV enumerations below describe the snapshots retrieved, not a claim about later releases.

|Source|Identifier|Affected versions listed by OSV, inclusive|Surface|
|---|---|---|---|
|[PYSEC-2026-4403](https://osv.dev/vulnerability/PYSEC-2026-4403)|CVE-2026-111182, GHSA-8w9h-qcf8-jg86|2.0.10–3.13.0|JSON decoding|
|[PYSEC-2026-4404](https://osv.dev/vulnerability/PYSEC-2026-4404)|CVE-2026-111186, GHSA-gxwc-9pfr-x84p|3.12.0 and 3.13.0|Serialization|
|[PYSEC-2026-4405](https://osv.dev/vulnerability/PYSEC-2026-4405)|CVE-2026-111189, GHSA-xx49-6mph-j9xm|3.5.0–3.13.0|Input buffer decoding|
|[PYSEC-2026-4406](https://osv.dev/vulnerability/PYSEC-2026-4406)|CVE-2026-120506, GHSA-x24x-6cph-g679|3.8.4–3.8.9 and 3.10.6–3.13.0|Serialization|

[PyPI retired release](https://pypi.org/pypi/orjson/3.13.0/json) · [previous dependency metadata](https://pypi.org/pypi/ccxt/4.5.96/json)

## Changed wheel license register

|Package|Old|New|License metadata|PyPI alerts on new pin|
|---|---|---|---|---|
|[ccxt](https://pypi.org/pypi/ccxt/4.5.98/json)|4.5.96|4.5.98|MIT|0 reported|
|[cffi](https://pypi.org/pypi/cffi/2.1.1/json)|2.0.0|2.1.1|MIT-0|0 reported|
|[uvloop](https://pypi.org/pypi/uvloop/0.23.0/json)|0.22.1|0.23.0|MIT License|0 reported|
|[zlib-ng](https://pypi.org/pypi/zlib-ng/1.1.0/json)|1.0.0|1.1.0|PSF-2.0|0 reported|

## Reproduction

Use a fresh isolated environment. Install only wheels with `python -m pip install --only-binary=:all: -r quant_lab/requirements-binance.txt`, run `python -m pip check`, then run `python -m unittest test_binance_public test_ccxt_public_market` from quant_lab. Local result: 22 installed dependencies, no orjson, 15 tests passed including denial of contaminated runtimes, public HTTP boundary, retries, identity and stale data checks. No live order, wallet or authenticated request.
