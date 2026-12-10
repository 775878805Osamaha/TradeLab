"""Pinned offline Nautilus/TradeLab hourly bar control. Never connects a venue."""
import argparse
from decimal import Decimal as D
from importlib.metadata import version
import json
import sys

from offline_engine_comparison import RATE, compare, pine, public_binance


def run(bars):
    if version("nautilus_trader") != "1.231.0":
        raise RuntimeError("comparison pinned to NautilusTrader 1.231.0")
    from nautilus_trader.backtest.config import BacktestEngineConfig
    from nautilus_trader.backtest.engine import BacktestEngine
    from nautilus_trader.backtest.models import FillModel
    from nautilus_trader.config import LoggingConfig
    from nautilus_trader.model.data import Bar, BarType
    from nautilus_trader.model.enums import AccountType, BookType, OmsType, OrderSide
    from nautilus_trader.model.objects import Money
    from nautilus_trader.test_kit.providers import TestInstrumentProvider
    from nautilus_trader.trading.strategy import Strategy

    instrument=TestInstrumentProvider.btcusdt_binance()
    if instrument.taker_fee != RATE or instrument.maker_fee != RATE:
        raise ValueError("execution instrument fixture changed fee schedule")
    bar_type=BarType.from_str(f"{instrument.id}-1-HOUR-LAST-EXTERNAL")
    # Vendor timestamps denote opening time. Send closed bars only, with an
    # explicit close-time endpoint, not early data at the opening timestamp.
    close_by_index=[(b.time+3_600_000)*1_000_000 for b in bars]
    index_by_close={t:i for i,t in enumerate(close_by_index)}

    class Probe(Strategy):
        def __init__(self):
            super().__init__()
            self.fills=[]

        def on_start(self):
            self.subscribe_bars(bar_type)

        def on_bar(self, bar):
            i=index_by_close[bar.ts_event]
            sides={1:OrderSide.BUY,len(bars)-3:OrderSide.SELL}
            if i in sides:
                self.submit_order(self.order_factory.market(instrument.id,sides[i],instrument.make_qty(1)))

        def on_order_filled(self, e):
            self.fills.append(dict(i=index_by_close[e.ts_event],ts_ns=e.ts_event,px=D(str(e.last_px)),
                                   qty=D(str(e.last_qty)),fee=D(str(e.commission).split()[0]),
                                   side="sell" if e.order_side==OrderSide.SELL else "buy"))

    ns=Probe()
    e=BacktestEngine(config=BacktestEngineConfig(logging=LoggingConfig(bypass_logging=True)))
    try:
        e.add_venue(venue=instrument.id.venue,oms_type=OmsType.NETTING,account_type=AccountType.CASH,
                    book_type=BookType.L1_MBP,starting_balances=[Money.from_str("1000000 USDT")],
                    fill_model=FillModel(prob_fill_on_limit=1,prob_slippage=0,random_seed=7))
        e.add_instrument(instrument)
        e.add_data([Bar(bar_type,*(instrument.make_price(px) for px in (b.opening,b.high,b.low,b.close)),
                        instrument.make_qty(b.volume),t,t) for b,t in zip(bars,close_by_index)])
        e.add_strategy(ns)
        e.run()
        local=pine(bars,"long",False,on_close=True)
        evidence=dict(engine_version="1.231.0",instrument=str(instrument.id),
                      fees_as_reported_by_engine=True,native_fills=ns.fills,pine=local,
                      market_data="hourly OHLC; no historical depth or live venue",
                      paper_or_live_activation=False)
        if len(ns.fills)!=2:
            # Preserve complete native records; don't collapse a partial fill
            # into one trade merely to agree with the single-fill control.
            return evidence | {"differences":{"fill_count":[2,len(ns.fills)]}}
        a,b=ns.fills
        if a["qty"]!=b["qty"] or (a["side"],b["side"])!=("buy","sell"):
            return evidence | {"differences":{"fill_pair":"unequal quantities or order sides"}}
        fee=a["fee"]+b["fee"]
        native=[dict(entry=a["i"],exit=b["i"],quantity=a["qty"],side="long",
                     entry_px=a["px"],exit_px=b["px"],fees=fee,
                     net=(b["px"]-a["px"])*a["qty"]-fee)]
        return evidence | {"differences":compare(local,native,[b.time+3_600_000 for b in bars])}
    finally:
        e.dispose()


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("archive")
    p.add_argument("checksum")
    p.add_argument("--include-synthetic-boundary", action="store_true")
    a=p.parse_args()
    def deny(event,args):
        if event in {"socket.connect","socket.getaddrinfo","socket.sendto"}:
            raise RuntimeError("network prohibited in the offline probe")
    sys.addaudithook(deny)
    b, h=public_binance(a.archive,a.checksum)
    result=run(b)|{"archive_sha256":h,"bars":len(b),"source":"Binance Spot"}
    if a.include_synthetic_boundary:
        from offline_engine_comparison import synthetic
        result["synthetic_low_volume_boundary"]=run(synthetic("long"))
    print(json.dumps(result,default=str,sort_keys=True,indent=2))


if __name__=="__main__":
    main()
