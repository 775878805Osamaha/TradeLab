"""Named market percentage close resolves quantity before FIFO/ANY attribution."""
from decimal import Decimal as D
from tempfile import TemporaryDirectory
import unittest

from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineError, PineRuntime
from pine_strategy import PineBroker, PineBrokerError, StrategyConfig
from test_pine_replay_session import MIN, create


PRICES = (100, 103, 105, 107, 108, 110, 112)
BARS = tuple(Bar(i*MIN,(i+1)*MIN,p,p+1,p-1,p,1) for i,p in enumerate(PRICES))


def script(version=6, rule="FIFO", *, percent=True):
    first = 'qty_percent=50' if percent else 'qty=3'
    second = ('qty_percent=50' if percent else
              'qty=2.5' if rule == "FIFO" else 'qty=1.5')
    return f"""//@version={version}
strategy("Percent market close", pyramiding=2, close_entries_rule="{rule}", process_orders_on_close=true,
         commission_type=strategy.commission.percent, commission_value=0.1)
if bar_index == 0
    strategy.entry("older", strategy.long, qty=2)
if bar_index == 1
    strategy.entry("linked", strategy.long, qty=6)
if bar_index == 2
    strategy.close("linked", {first})
if bar_index == 3
    strategy.close("linked", {second})
plot(strategy.position_size)
"""


class PinePercentMarketCloseTests(unittest.TestCase):
    def test_v5_v6_differential_per_bar_against_explicit_fifo_and_any_quantities(self):
        for version in (5,6):
            for rule in ("FIFO","ANY"):
                with self.subTest(version=version,rule=rule):
                    a=PineRuntime(script(version,rule), audit_strategy=True)
                    b=PineRuntime(script(version,rule,percent=False), audit_strategy=True)
                    for bar in BARS:
                        self.assertEqual(a.step(bar),b.step(bar))
                    self.assertEqual(a.broker.fills,b.broker.fills)
                    self.assertEqual(a.broker.closed_trades,b.broker.closed_trades)
                    got=[(row.entry_id,row.quantity,row.entry_bar) for row in a.broker.closed_trades]
                    if rule == "FIFO":
                        self.assertEqual(got,[("older",D(2),0),("linked",D(1),1),("linked",D("2.5"),1)])
                        self.assertEqual(a.broker.position_size,D("2.5"))
                    else:
                        self.assertEqual(got,[("linked",D(3),1),("linked",D("1.5"),1)])
                        self.assertEqual(a.broker.position_size,D("3.5"))

    def test_any_multiple_same_id_rejects_partial_and_allows_full_linked_percentage(self):
        broker=PineBroker(StrategyConfig(pyramiding=3,close_entries_rule="ANY"))
        for i,(tag,qty) in enumerate((("S",1),("H",2),("S","1.5"))):
            broker.on_bar_open(i,PRICES[i])
            broker.mark_close(i,PRICES[i])
            self.assertTrue(broker.entry(tag,"short",qty))
            broker.on_bar_close(i,PRICES[i])
        broker.on_bar_open(3,107)
        broker.mark_close(3,107)
        with self.assertRaisesRegex(PineBrokerError,"partial ANY"):
            broker.close("S",qty_percent=50)
        self.assertFalse(broker.pending_orders)
        self.assertTrue(broker.close("S",qty_percent=100))
        broker.on_bar_close(3,107)
        self.assertEqual(broker.on_bar_open(4,108).quantity,D("2.5"))
        self.assertEqual([(t.entry_id,t.quantity,t.entry_bar) for t in broker.closed_trades],
                         [("S",D(1),1),("S",D("1.5"),3)])
        self.assertEqual(broker.position_size,D(-2))

    def test_qty_override_and_next_open_durable_restore(self):
        raw=script(6,"ANY").replace('process_orders_on_close=true','process_orders_on_close=false')
        raw=raw.replace('qty_percent=50','qty=2.25, qty_percent=101',1)
        scripts=(ReplayScript("market",raw),)
        with TemporaryDirectory() as temp:
            with ReplayCheckpointStore(temp) as store:
                s=create(BARS,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                s.seek(3)
                self.assertEqual(s._engine[0][1].broker.pending_orders[0].quantity,D("2.25"))
                s.persist_checkpoint()
                expected=s.seek(5).scripts
            with ReplayCheckpointStore(temp) as store:
                s=create(BARS,scripts,checkpoint_store=store,stride=8,max_checkpoints=0)
                self.assertEqual(s.seek(5).scripts,expected)
                self.assertEqual(s.checkpoint_restore_status,("disk",0))
                self.assertEqual([t.quantity for t in s._engine[0][1].broker.closed_trades],
                                 [D("2.25"),D("1.875")])

    def test_malformed_percentage_and_positional_extension_fail_closed(self):
        for expression,msg in [('qty_percent=101','qty_percent'),('qty_percent=0','qty_percent'),
                               ('qty_percent=true','qty_percent'),('qty_percent=0.000000000000000001','resolved close'),
                               ('na,false,50','must be named')]:
            r=PineRuntime(script().replace("qty_percent=50",expression,1))
            r.step(BARS[0])
            r.step(BARS[1])
            with self.assertRaisesRegex(PineError,msg):
                r.step(BARS[2])
            self.assertFalse(r.broker.closed_trades)
