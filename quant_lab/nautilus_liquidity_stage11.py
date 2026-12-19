"""Offline, synthetic, one-factor NautilusTrader 1.231.0 liquidity diagnostics."""
import json
import sys
from importlib.metadata import version

T = 1_735_689_600_000_000_000
NS_HOUR = 3_600_000_000_000


def run_case(feed, size, *, slippage=0, consumption=False, side="buy",
             bar_execution=True, trade_execution=True, queue_position=False, ioc=False):
    """One 1-unit market order submitted after the second input event."""
    if version("nautilus_trader") != "1.231.0":
        raise RuntimeError("Nautilus liquidity oracle pinned to 1.231.0")
    from nautilus_trader.backtest.config import BacktestEngineConfig
    from nautilus_trader.backtest.engine import BacktestEngine
    from nautilus_trader.backtest.models import FillModel
    from nautilus_trader.config import LoggingConfig
    from nautilus_trader.model.data import (Bar, BarType, BookOrder, OrderBookDelta,
                                           OrderBookDeltas, TradeTick)
    from nautilus_trader.model.enums import (AccountType, AggressorSide, BookAction, BookType,
                                             OmsType, OrderSide, RecordFlag, TimeInForce)
    from nautilus_trader.model.identifiers import TradeId
    from nautilus_trader.model.objects import Money
    from nautilus_trader.test_kit.providers import TestInstrumentProvider
    from nautilus_trader.trading.strategy import Strategy

    if feed not in {"bar", "trade", "depth"} or side not in {"buy", "sell"}:
        raise ValueError("invalid synthetic case")
    inst = TestInstrumentProvider.btcusdt_binance()
    btype = BarType.from_str(f"{inst.id}-1-HOUR-LAST-EXTERNAL")
    side_ = OrderSide.BUY if side == "buy" else OrderSide.SELL
    target = T + NS_HOUR
    px, qty = inst.make_price, inst.make_qty
    book = BookType.L2_MBP if feed == "depth" else BookType.L1_MBP

    class Probe(Strategy):
        def __init__(self):
            super().__init__()
            self.order = None
            self.fills = []
            self.reasons = []

        def on_start(self):
            if feed == "bar":
                self.subscribe_bars(btype)
            elif feed == "trade":
                self.subscribe_trade_ticks(inst.id)
            else:
                self.subscribe_order_book_deltas(inst.id, book)

        def place(self, stamp):
            if self.order is None and stamp == target:
                tif = TimeInForce.IOC if ioc else TimeInForce.GTC
                self.order = self.order_factory.market(inst.id, side_, qty("1"), time_in_force=tif)
                self.submit_order(self.order)

        def on_bar(self, bar):
            self.place(bar.ts_event)

        def on_trade_tick(self, tick):
            self.place(tick.ts_event)

        def on_order_book_deltas(self, deltas):
            self.place(deltas.ts_event)

        def on_order_filled(self, event):
            self.fills.append({"px": str(event.last_px), "qty": str(event.last_qty),
                               "fee": str(event.commission), "ts_ns": event.ts_event})

        def on_order_rejected(self, event):
            self.reasons.append(event.reason)

    records = []
    for i, t in enumerate((T, target)):
        if feed == "bar":
            records.append(Bar(btype, px("100"), px("102"), px("98"), px("100"), qty(size), t, t))
        elif feed == "trade":
            records.append(TradeTick(inst.id, px("100"), qty(size), AggressorSide.BUYER,
                                     TradeId(str(i + 1)), t, t))
        else:
            # Exact 0.50 adverse next level, not the simulator's synthetic tick.
            action = BookAction.ADD if i == 0 else BookAction.UPDATE
            levels = ((OrderSide.BUY, "100", size), (OrderSide.BUY, "99.50", "1"),
                      (OrderSide.SELL, "100.01", size), (OrderSide.SELL, "100.51", "1"))
            records.append(OrderBookDeltas(inst.id, [
                OrderBookDelta(inst.id, action, BookOrder(s, px(p), qty(q), n),
                               int(RecordFlag.F_LAST) if n == len(levels) else 0,
                               i * len(levels) + n, t, t)
                for n, (s, p, q) in enumerate(levels, 1)
            ]))

    engine = BacktestEngine(config=BacktestEngineConfig(logging=LoggingConfig(bypass_logging=True)))
    probe = Probe()
    try:
        engine.add_venue(venue=inst.id.venue, oms_type=OmsType.NETTING, account_type=AccountType.CASH,
                         book_type=book, starting_balances=[Money.from_str("1000000 USDT"),
                                                            Money.from_str("5 BTC")],
                         fill_model=FillModel(prob_fill_on_limit=1, prob_slippage=slippage, random_seed=7),
                         bar_execution=bar_execution, trade_execution=trade_execution,
                         liquidity_consumption=consumption, queue_position=queue_position)
        engine.add_instrument(inst)
        engine.add_data(records)
        engine.add_strategy(probe)
        engine.run()
        assert probe.order is not None, "strategy received no matching event"
        return {"feed": feed, "input_size": str(size), "side": side, "prob_slippage": slippage,
                "liquidity_consumption": consumption, "queue_position": queue_position,
                "bar_execution": bar_execution, "trade_execution": trade_execution, "ioc": ioc,
                "book_type": book.name, "price_increment": str(inst.price_increment),
                "size_increment": str(inst.size_increment), "fills": probe.fills,
                "status": probe.order.status_string(), "leaves": str(probe.order.leaves_qty),
                "rejections": probe.reasons}
    finally:
        engine.dispose()


CASES = {
    "bar_1": ("bar", "1", {}),
    "bar_2": ("bar", "2", {}),
    "bar_4": ("bar", "4", {}),
    "bar_1_sell": ("bar", "1", {"side": "sell"}),
    "bar_1_consumption": ("bar", "1", {"consumption": True}),
    "bar_1_slip_always": ("bar", "1", {"slippage": 1}),
    "bar_4_slip_always": ("bar", "4", {"slippage": 1}),
    "bar_1_ioc": ("bar", "1", {"ioc": True}),
    "bar_1_no_bar_execution": ("bar", "1", {"bar_execution": False}),
    "trade_025": ("trade", "0.25", {}),
    "trade_1": ("trade", "1", {}),
    "trade_025_no_trade_execution": ("trade", "0.25", {"trade_execution": False}),
    "depth_025": ("depth", "0.25", {}),
    "depth_025_consumption": ("depth", "0.25", {"consumption": True}),
    "depth_025_queue_and_consumption": ("depth", "0.25", {"consumption": True, "queue_position": True}),
}


def run_matrix():
    return {key: run_case(feed, size, **params) for key, (feed, size, params) in CASES.items()}


def main():
    def deny(event, _args):
        if event in {"socket.connect", "socket.getaddrinfo", "socket.sendto"}:
            raise RuntimeError("network prohibited for synthetic venue probe")

    sys.addaudithook(deny)
    print(json.dumps({"version": version("nautilus_trader"), "synthetic": True,
                      "external_execution": False, "cases": run_matrix()}, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
