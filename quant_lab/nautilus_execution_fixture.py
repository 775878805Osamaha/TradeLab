"""Optional NautilusTrader 1.231.0 executable research fixture.

Run explicitly with a separate Python environment containing
nautilus_trader==1.231.0. This uses only synthetic ETHUSDT quote/depth
events and an in-process simulated venue. It imports no exchange adapter,
uses no credentials and is not a paper/live service or strategy validator.
Python socket attempts are denied while running the probe. For a true OS-
level isolation guarantee, run the isolated interpreter with no network.
"""
import json, sys
def deny(event, args):
    if event in {"socket.connect", "socket.getaddrinfo", "socket.sendto"}:
        raise RuntimeError("network blocked for historical execution probe")
sys.addaudithook(deny)
from importlib.metadata import version
from nautilus_trader.backtest.engine import BacktestEngine
from nautilus_trader.backtest.config import BacktestEngineConfig
from nautilus_trader.backtest.models import FillModel
from nautilus_trader.config import LoggingConfig
from nautilus_trader.model.data import QuoteTick
from nautilus_trader.model.enums import AccountType, BookType, OmsType, OrderSide
from nautilus_trader.model.objects import Money
from nautilus_trader.test_kit.providers import TestInstrumentProvider
from nautilus_trader.trading.strategy import Strategy

instrument=TestInstrumentProvider.ethusdt_binance()
T=1735689600000000000

class Probe(Strategy):
    def __init__(self):
        super().__init__()
        self.fills=[]
        self.done=False
    def on_start(self):
        self.subscribe_quote_ticks(instrument.id)
    def on_quote_tick(self, tick):
        if not self.done:
            self.done=True
            self.submit_order(self.order_factory.market(instrument.id,OrderSide.BUY,instrument.make_qty("0.02")))
    def on_order_filled(self, event):
        self.fills.append(dict(ts_ns=event.ts_event,price=str(event.last_px),quantity=str(event.last_qty),fee=str(event.commission)))

def q(t):
    return QuoteTick(instrument.id,instrument.make_price("2000"),instrument.make_price("2000.1"),
                    instrument.make_qty("1"),instrument.make_qty("1"),t,t)

def run_l1(prob):
    engine=BacktestEngine(config=BacktestEngineConfig(logging=LoggingConfig(bypass_logging=True)))
    strategy=Probe()
    try:
        engine.add_venue(venue=instrument.id.venue,oms_type=OmsType.NETTING,account_type=AccountType.CASH,
                       book_type=BookType.L1_MBP,starting_balances=[Money.from_str("10000 USDT")],
                       fill_model=FillModel(prob_fill_on_limit=1,prob_slippage=prob,random_seed=7))
        engine.add_instrument(instrument)
        engine.add_data([q(T),q(T+1000000000)])
        engine.add_strategy(strategy)
        engine.run()
        return strategy.fills
    finally:
        engine.dispose()


from nautilus_trader.model.data import BookOrder, OrderBookDelta, OrderBookDeltas
from nautilus_trader.model.enums import BookAction, RecordFlag
from decimal import Decimal

ONE_SEC=1000000000
F_LAST=int(RecordFlag.F_LAST)
SIZE=instrument.make_qty("0.03")

class BookProbe(Probe):
    def on_start(self):
        self.subscribe_order_book_deltas(instrument.id, BookType.L2_MBP)
    def on_order_book_deltas(self, deltas):
        if not self.done:
            self.done=True
            self.order=self.order_factory.limit(instrument.id,OrderSide.BUY,SIZE,instrument.make_price("2000.10"))
            self.submit_order(self.order)
    def on_order_filled(self,event):
        super().on_order_filled(event)
        self.fills[-1]["order_status"]=self.order.status_string()
        self.fills[-1]["leaves_qty"]=str(self.order.leaves_qty)

def b(action, side, px, q, id_, flags, seq, ts):
    return OrderBookDelta(instrument.id,action,BookOrder(side,instrument.make_price(px),instrument.make_qty(q),id_),flags,seq,ts,ts)

def run_l2():
    engine=BacktestEngine(config=BacktestEngineConfig(logging=LoggingConfig(bypass_logging=True)))
    strategy=BookProbe()
    try:
        engine.add_venue(venue=instrument.id.venue,oms_type=OmsType.NETTING,account_type=AccountType.CASH,
                       book_type=BookType.L2_MBP,starting_balances=[Money.from_str("10000 USDT")],
                       fill_model=FillModel(prob_fill_on_limit=1,prob_slippage=0,random_seed=7),
                       liquidity_consumption=True)
        engine.add_instrument(instrument)
        t=T+ONE_SEC
        tt=T+2*ONE_SEC
        engine.add_data([
            OrderBookDeltas(instrument.id,[
                b(BookAction.ADD,OrderSide.BUY,"2000.00","1",1,0,1,T),
                b(BookAction.ADD,OrderSide.SELL,"2000.10","0.01",2,0,2,T),
                b(BookAction.ADD,OrderSide.SELL,"2000.11","1",3,F_LAST,3,T),
            ]),
            OrderBookDeltas(instrument.id,[
                b(BookAction.ADD,OrderSide.SELL,"2000.09","0.01",4,F_LAST,4,t),
            ]),
            OrderBookDeltas(instrument.id,[
                b(BookAction.DELETE,OrderSide.SELL,"2000.09","0.01",4,0,5,tt),
                b(BookAction.ADD,OrderSide.SELL,"2000.08","0.01",5,F_LAST,6,tt),
            ]),
        ])
        engine.add_strategy(strategy)
        engine.run()
        return strategy.fills,strategy.order.status_string(),str(strategy.order.leaves_qty)
    finally:
        engine.dispose()


from nautilus_trader.model.enums import TriggerType

class StopProbe(Probe):
    def __init__(self, quantity):
        super().__init__()
        self.quantity = quantity
        self.denials = []

    def on_order_denied(self, event):
        self.denials.append({"ts_ns": event.ts_event, "reason": event.reason})

    def on_quote_tick(self,tick):
        if not self.done:
            self.done=True
            stop=self.order_factory.stop_market(instrument.id,OrderSide.SELL,instrument.make_qty(self.quantity),
                 instrument.make_price("95"),trigger_type=TriggerType.BID_ASK)
            self.submit_order(stop)

def q2(t,p):
    return QuoteTick(instrument.id,instrument.make_price(p),instrument.make_price(Decimal(p)+Decimal(".01")),
                        instrument.make_qty("1"),instrument.make_qty("1"),t,t)

def run_stop(quantity):
    engine=BacktestEngine(config=BacktestEngineConfig(logging=LoggingConfig(bypass_logging=True)))
    strategy=StopProbe(quantity)
    try:
        engine.add_venue(venue=instrument.id.venue,oms_type=OmsType.NETTING,account_type=AccountType.CASH,
                       book_type=BookType.L1_MBP,starting_balances=[Money.from_str("10000 USDT"),Money.from_str("1 ETH")],
                       fill_model=FillModel(prob_fill_on_limit=1,prob_slippage=0,random_seed=7))
        engine.add_instrument(instrument)
        engine.add_data([q2(T,"98"),q2(T+1000000000,"91"),q2(T+2000000000,"90"),q2(T+3000000000,"98")])
        engine.add_strategy(strategy)
        engine.run()
        return strategy.fills, strategy.denials
    finally:
        engine.dispose()


def main():
    if version("nautilus_trader") != "1.231.0":
        raise RuntimeError("this evidence fixture is pinned to NautilusTrader 1.231.0")
    control, slip = run_l1(0), run_l1(1)
    fills, status, remaining = run_l2()
    stops, denials = run_stop("0.20")
    too_small, too_small_denials = run_stop("0.02")
    if len(control) != 1 or len(slip) != 1:
        raise RuntimeError("unexpected market order count")
    if (Decimal(control[0]["price"]) != Decimal("2000.10")
            or Decimal(slip[0]["price"]) - Decimal(control[0]["price"]) != Decimal(".01")):
        raise RuntimeError("unexpected L1 adverse slippage")
    if ([f["ts_ns"] for f in fills] != [T, T+ONE_SEC, T+2*ONE_SEC]
            or [Decimal(f["quantity"]) for f in fills] != [Decimal(".01")]*3
            or [f["order_status"] for f in fills] != ["PARTIALLY_FILLED", "PARTIALLY_FILLED", "FILLED"]
            or [Decimal(f["leaves_qty"]) for f in fills] != [Decimal(".02"), Decimal(".01"), Decimal("0")]
            or status != "FILLED" or Decimal(remaining)):
        raise RuntimeError("unexpected L2 partial-fill lifecycle")
    if denials or len(stops) != 1 or Decimal(stops[0]["price"]) != 91 or stops[0]["ts_ns"] != T+ONE_SEC:
        raise RuntimeError("unexpected BID_ASK stop/gap sequence")
    if too_small or len(too_small_denials) != 1 or "NOTIONAL_LESS_THAN_MIN" not in too_small_denials[0]["reason"]:
        raise RuntimeError("unexpected below-minimum denial behavior")
    print(json.dumps({
        "engine": "NautilusTrader", "engine_version": "1.231.0",
        "mode": "offline_synthetic_execution_semantics_only", "python_socket_audit_deny": True,
        "instrument": str(instrument.id), "price_increment": str(instrument.price_increment),
        "l1_market": {"ask": "2000.10", "ask_size": "1", "requested_qty": "0.02", "seed": 7,
                      "prob_slippage_control": 0, "prob_slippage_adverse": 1, "control": control, "adverse": slip},
        "l2_limit": {"liquidity_consumption": True, "queue_position": False,
                     "limit_price": "2000.10", "requested_qty": "0.03", "fills": fills,
                     "final_status": status, "final_remaining_qty": remaining},
        "stop_gap": {"book": "L1_MBP", "trigger": "BID_ASK", "trigger_price": "95",
                     "bid_path": ["98", "91", "90", "98"], "requested_qty": "0.20", "prob_slippage": 0, "fills": stops},
        "minimum_notional": {"instrument_fixture_min_quote": str(instrument.min_notional),
                             "trigger_price": "95", "requested_qty": "0.02", "fills": too_small, "denials": too_small_denials},
        "not_tested": ["actual exchange queue position", "historical Binance depth",
                       "latency distribution", "equity/strategy parity"],
        "full_parity_certified": False, "paper_or_live_activation": False,
    }, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
