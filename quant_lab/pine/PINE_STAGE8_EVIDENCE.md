# Stage 8: offline Pine margin and native calibration

The default broker remains unchanged. This is an explicit paper/backtest
research profile, not a broker connection, production execution or change to
TradeLab's risk policy, chart or data-provider policy.

## A bounded margin emulator

- Separate exact-decimal equity/required margin/available funds arithmetic,
  point value, opening collateral check, grid-aware truncation before the
  documented four-times multiplier, side-aware tick rounding for displayed
  liquidation price, partial/full closes, repeated calls at distinct OHLC
  nodes, and position/ledger/exit-bracket updates.
- The theoretical liquidation price and actual observed fill mark are
  different. Historical emulation uses positively priced observed
  open/high/low/close nodes; no synthetic intervening execution mark.
- `strategy.margin_liquidation_price` and explicit `margin_long` and
  `margin_short` are gated by a caller-selected policy and symbol metadata.
  The offline profile accepts zero execution costs. Currency conversion,
  fee/slippage interactions, replay tick data, tick/fill recalculation,
  Bar Magnifier and general OCA/pyramiding are **not** established.
- If cover truncates to zero or a bracket and liquidation touch the same
  OHLC node, strict research mode rejects the ambiguous case unless the
  caller selects a scoped experimental policy. It does not silently use
  one contract as a universal minimum or bracket priority as a universal rule.

References: [TradingView Strategy broker emulator](https://www.tradingview.com/pine-script-docs/concepts/strategies/#margin-and-leverage)
and [leverage and margin arithmetic](https://www.tradingview.com/support/solutions/43000717375-how-to-simulate-trading-with-leverage-in-pine-script/).

## Seven independent native Pine experiments

Separate unsaved native TradingView strategies on TVC:GOLD 60m
(tick 0.001, mincontract 0.1, point value 1), no changing the original
AHV10 source/Inputs. Across the seven bounded official Pine Logs files,
the local engine matched eight executions (ID, time, fill, quantity) and all 216
sampled position-size, equity and liquidation-price fields (1e-8 absolute
for native floating-point reports).

| Isolated configuration | Native observation |
| --- | --- |
| 100% margin short; cover 0.9 quantity steps | Documented truncation gives zero; native closes 1 unit at the observed high |
| 100% margin short; cover 1.9 steps | Native closes 0.4 units, consistent with truncating to 1 step then multiplying by four; not a universal minimum of 1 |
| 50% margin short; cover 0.9 steps | Native closes 1 unit at high in this instrument/configuration |
| 25% margin short; substep cover | Native closes 1 unit at the observed high in this configuration |
| 10% margin short; substep cover | Native closes 1 unit at the observed high in this configuration |
| 100% short; stop and margin touched together | The on-grid stop closed the entire trade, before a margin close, in this observation |
| 50% margin long; adverse reopening gap | Two margin fills in one bar: 1 at the open and 3.6 at the low after recalculation |

These are TVC:GOLD observations, not proof for other assets, positive
costs, different tick/lot metadata, or all reachable ordering states.
Original Pine/CSV sources and SHA receipts are retained privately.

## Other tracks

- Independent diagnostic audit validates 4,608 archived local 5-minute
  bars and all 9,216 ETH high/low request reads at the pinned callsite.
  3,516 reads (2,936 bars) agree only with sealed hourly data; 5,700 are
  indistinguishable. Within the 576-bar evaluation window, 399 reads
  (342 bars) agree only with sealed data. This does not prove how native
  Replay initialized, which SMT events caused other events, or resolve
  the separate 14 Replay differences. No MTF semantics were changed.
- Real pinned Kronos-mini/2k ran on official PyTorch 2.10.0+cpu with one
  thread, in a no-network isolated runtime. Three synthetic origins and
  three seeds required nine real 22-step paths, reused across all 550
  cells. Nine repeat calls reproduced the full grid. Median 239.953 ms,
  228.515–341.203 ms, peak RSS 374,652 KiB. Neither market validation,
  a training cutoff, a holdout, nor profitability is implied.
- Offline broker snapshots shallow-copy the two list containers only
  after verifying their frozen rows contain exact immutable field types;
  unusual/custom state falls back to full deepcopy. The Stage 7 full
  11,298-bar run spent 46.50 seconds of an instrumented 185.15 seconds in
  broker cloning. A corresponding bounded synthetic microbenchmark at
  438 fills and 219 closes: median 4.366 to 0.233 ms, p95 7.036 to 0.472 ms.
  This is not an Android timing or a whole-engine benchmark.
- No new independent native Forever or Fractal parity, production
  Android runtime, or third-party trading/risk integration was certified.

## Same-origin AHV10: all 234 closed legs in the native List of Trades

The original source SHA `c56228d7…504c7` ran unchanged from 1 Jan 2025
23:00 UTC through the Nov 27 cutoff with 11,298 hourly gold bars, 5,895
native 120m gold bars and 11,298 hourly silver bars. The explicit
zero-cost, same-currency margin diagnostic uses the independently
calibrated gold quantity/stop-priority profile and the source's verified
defaults. The older revised-November tape and the original List kept
their own hashes; neither was edited.

- **234/234 ordered closed legs matched** for entry/exit timestamp, side,
  exact entry/exit prices, quantity, entry ID, exit ID (explicit map:
  native List label “Margin call” is Pine Logs “Close position order”),
  fees, and net P&L to native CSV display precision (half a cent).
- **15/15 margin fills matched** for bar, fill price and quantity. All
  15 remaining quantities also match the sum of the subsequent native
  legs of the same entry. Trade 15 liquidates one unit at 2910.86 and
  trade 16 closes the remaining 2.5 at 2928.996; the first 14 still match.
- All 297 independently observed January rows matched for position
  size, average entry price, open P&L, realized P&L and equity
  (1e-8 absolute). The archive does not contain an original requested
  order/stop/target or drawdown trace on every historical bar. Matching
  the closed trade ledger is not a universal claim of Pine/TradingView
  parity, all margin rules, all stop semantics, or real-world fills.
