"""Run offline in isolated Nautilus 1.231.0 from quant_lab with PYTHONPATH=.
Synthetic zero-spread, single-price events. Neither a market study nor routing."""
import json
from decimal import Decimal as D
import nautilus_execution_fixture as n
from pine_strategy import PineBroker, StrategyConfig
from january_execution import first_difference
from hashlib import sha256
from importlib.metadata import version
assert version('nautilus_trader')=='1.231.0'
asset=n.instrument
assert asset.maker_fee==asset.taker_fee
rate=D(str(asset.taker_fee))
paths=dict(market=[100,101,102,103,104,105],limit=[100,99,93,98,101,105],
           stop=[100,101,109,110,111,112],stop_limit=[100,102,109,106,103,105],
           cancel=[100,99,98,93,95,96])
def run(kind,size,slip):
    prices=paths[kind]
    qty=asset.make_qty(size)
    events=[]
    activation=[]
    class Cell(n.Probe):
        def on_order_accepted(self,e):
            events.append(["accepted",(e.ts_event-n.T)//n.ONE_SEC])
        def on_order_triggered(self,e):
            events.append(["triggered",(e.ts_event-n.T)//n.ONE_SEC])
        def on_order_canceled(self,e):
            events.append(["canceled",(e.ts_event-n.T)//n.ONE_SEC])
        def on_quote_tick(self,tick):
            i=(tick.ts_event-n.T)//n.ONE_SEC
            if i==0:
                base=(asset.id,n.OrderSide.BUY,qty)
                if kind=='market':
                    self.order=self.order_factory.market(*base)
                elif kind in ('limit','cancel'):
                    self.order=self.order_factory.limit(*base,price=asset.make_price(95))
                elif kind=='stop':
                    self.order=self.order_factory.stop_market(*base,trigger_price=asset.make_price(105),trigger_type=n.TriggerType.BID_ASK)
                else:
                    self.order=self.order_factory.stop_limit(*base,trigger_price=asset.make_price(105),price=asset.make_price(104),trigger_type=n.TriggerType.BID_ASK)
                self.submit_order(self.order)
            if i==1 and kind=='cancel':
                self.cancel_order(self.order)
            if i==5 and self.fills:
                self.submit_order(self.order_factory.market(asset.id,n.OrderSide.SELL,qty))
        def on_order_filled(self,e):
            events.append(["filled",(e.ts_event-n.T)//n.ONE_SEC])
            self.fills.append([(e.ts_event-n.T)//n.ONE_SEC,'buy' if e.order_side==n.OrderSide.BUY else 'sell',
                               D(str(e.last_qty)),D(str(e.last_px)),D(str(e.commission).split()[0])])
    test=Cell()
    e=n.BacktestEngine(config=n.BacktestEngineConfig(logging=n.LoggingConfig(bypass_logging=True)))
    try:
        e.add_venue(venue=asset.id.venue,oms_type=n.OmsType.NETTING,account_type=n.AccountType.CASH,
            book_type=n.BookType.L1_MBP,starting_balances=[n.Money.from_str("10000 USDT")],
            fill_model=n.FillModel(prob_fill_on_limit=1,prob_slippage=slip,random_seed=7))
        e.add_instrument(asset)
        e.add_data([n.QuoteTick(asset.id,asset.make_price(p),asset.make_price(p),asset.make_qty(10),asset.make_qty(10),
                               n.T+i*n.ONE_SEC,n.T+i*n.ONE_SEC) for i,p in enumerate(prices)])
        e.add_strategy(test)
        e.run()
        status=test.order.status_string()
        assert status==('CANCELED' if kind=='cancel' else 'FILLED'),status
    finally:
        e.dispose()
    b=PineBroker(StrategyConfig(initial_capital=D(10000),default_qty=D(size),tick_size=D('.01'),
          commission_percent=100*rate,slippage_ticks=slip,process_orders_on_close=True))
    for i,v in enumerate(prices):
        p=D(v)
        b.on_bar_open(i,p,high=p,low=p,close=p)
        b.mark_close(i,p)
        if i==0:
            b.entry('x','long',limit=95 if kind in ('limit','cancel') else 104 if kind=='stop_limit' else None,
                    stop=105 if kind in ('stop','stop_limit') else None)
        if i==1 and kind=='cancel': b.cancel('x')
        if i==5 and b.position_size: b.close('x')
        b.on_bar_close(i,p)
        for order in b.pending_orders:
            if getattr(order,'activated_bar',None)==i:
                activation.append(i)
    assert not b.position_size and not b.pending_orders
    pine=[[f.filled_bar,'buy' if f.action=='entry' else 'sell',f.quantity,f.price,f.fee] for f in b.fills]
    assert len(pine)==len(test.fills)==(0 if kind=='cancel' else 2)
    def ledger(fills):
        cash=D(10000)
        units=D(0)
        curve=[]
        for i,v in enumerate(prices):
            for ix,side,q,price,fee in fills:
                if ix==i:
                    delta=q if side=='buy' else -q
                    units+=delta
                    cash-=delta*price+fee
            curve.append(cash+units*v)
        assert units==0
        return dict(archive_sha256=None,bars_sha256=sha256(bytes(prices)).hexdigest(),signals=[0,1 if kind=='cancel' else 5],
                    start_ms=n.T//1000000,fills=fills,cash=cash,position=units,reconstructed_net=cash-10000,
                    reconstructed_equity=curve,engine_equity=None)
    x,y=ledger(pine),ledger(test.fills)
    return dict(kind=kind,synthetic=True,qty=size,fee_rate=rate,one_tick_slip=slip,prices=prices,
                nautilus_events=events,pine_activated=activation,nautilus_status=status,pine=x,nautilus=y,first_difference=first_difference(x,y))


def trace(c):
    return dict(prices=c["prices"], events=c["nautilus_events"], activated=c["pine_activated"],
                **{k:dict(fills=c[k]["fills"], cash=c[k]["cash"], equity=c[k]["reconstructed_equity"])
                   for k in ("pine","nautilus")})


def publish(screen, cells):
    """Compact, non-executable report. Never export the strategy ranking."""
    if (screen["archive_sha256"] != "e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118"
            or screen["final_holdout_opened"] is not False or screen["validation_ran"] is not False
            or screen["routing_allowed"] is not False or screen["train_bars"] != 446
            or screen["stage"] != "offline_training_screen_only"
            or not screen["comparison"]["all_configurations_match"]):
        raise ValueError("unapproved training evidence")
    if len(cells)!=11 or not all(c["synthetic"] for c in cells):
        raise ValueError("missing execution cases")
    tests=[]
    for c in cells:
        diff=first_difference(c["pine"],c["nautilus"])
        if diff != c["first_difference"]:
            raise ValueError("comparison drift")
        tests.append(dict(kind=c["kind"],qty=c["qty"],ticks=c["one_tick_slip"],difference=diff,
                          trace=trace(c)))
    fields=("archive_sha256","train_start","train_end_exclusive","train_bars","vectorbt_version",
            "screened_configurations","comparison","model","stage")
    return dict(training={k:screen[k] for k in fields}, synthetic=tests, nautilus=version('nautilus_trader'))



if __name__=='__main__':
    reports=[run(k,q,0) for k in paths for q in ['0.2','0.5']]
    reports.append(run('market','0.5',1))
    import sys
    if len(sys.argv) == 2:
        with open(sys.argv[1], encoding='utf8') as source:
            reports = publish(json.load(source), reports)
    elif len(sys.argv) != 1:
        raise SystemExit("Supply one training report or no arguments")
    print(json.dumps(reports,default=str,indent=2,allow_nan=False))
