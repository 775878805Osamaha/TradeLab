"""Scalar UDT field history and the Pine v6 migration path.

https://www.tradingview.com/pine-script-docs/migration-guides/to-pine-version-6/#history-of-udt-fields
Local replay fixtures; not a TradingView runtime comparison.
"""
import unittest
from tempfile import TemporaryDirectory

from pine_frontend import PineError, compile_pine
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from test_pine_replay_session import create

BODY = '''
indicator("Field history")
type State
    float measure
    bool trigger
var State reading = State.new()
reading.measure := close
reading.trigger := close > 20
'''

def bar(i, close):
    return Bar(60_000*i,60_000*(i+1),10,100,5,close,1)

def value(tick):
    return tuple(field for _, field in tick.plots)

class FieldHistoryTests(unittest.TestCase):
    def test_v5_native_scalar_field_syntax_matches_explicit_alias(self):
        source = '//@version=5\n' + BODY + '''
float observed = reading.measure
bool flag = reading.trigger
plot(reading.measure[2])
plot(observed[2])
plot(na(reading.trigger[1]) ? -1 : reading.trigger[1] ? 1 : 0)
plot(na(flag[1]) ? -1 : flag[1] ? 1 : 0)
plot((reading).measure[bar_index % 3])
'''
        vm = PineRuntime(source)
        expected = [(None,None,-1,-1,10),(None,None,0,0,10),
                    (10,10,1,1,10),(27,27,0,0,32),(15,15,1,1,32)]
        for i, (price, result) in enumerate(zip((10,27,15,32,20),expected)):
            # An unfinished live tick cannot supply the historical witness.
            vm.step(bar(i, 99), mode="realtime", confirmed=False)
            self.assertEqual(value(vm.step(bar(i, price), mode="realtime")), result)
            self.assertEqual(vm.count,i+1)

    def test_v6_rejects_both_direct_field_forms_but_accepts_the_documented_alias(self):
        for text in ('reading.measure[1]', 'reading.measure[bar_index]',
                     '(reading).measure[1]', '(reading).measure[bar_index]'):
            with self.subTest(text=text), self.assertRaisesRegex(PineError, "assign the field to a variable"):
                compile_pine('//@version=6\n'+BODY+'plot('+text+')')
        vm = PineRuntime('//@version=6\n'+BODY+'float mark = reading.measure\nplot(mark[1])')
        self.assertEqual(value(vm.step(bar(0,10))), (None,))
        self.assertEqual(value(vm.step(bar(1,20))), (10,))

    def test_v6_preserves_chart_point_property_and_checks_untyped_local_udt(self):
        point = PineRuntime('''//@version=6
indicator("Point property")
marker = chart.point.from_index(bar_index, close)
plot((marker).price[1])
''')
        self.assertEqual(value(point.step(bar(0,10))), (None,))
        self.assertEqual(value(point.step(bar(1,22))), (10,))
        udt = PineRuntime('//@version=6\n'+BODY+'''
read_back(entry) =>
    entry.measure[1]
plot(read_back(reading))
''')
        with self.assertRaisesRegex(PineError, "assign the field to a variable"):
            udt.step(bar(0,10))
        self.assertEqual(udt.count,0)

    def test_v5_field_samples_survive_durable_reopen_without_future_information(self):
        source = '//@version=5\n'+BODY+'plot(reading.measure[2])'
        bars = tuple(bar(i, 10+i) for i in range(30))
        scripts = (ReplayScript("field",source),)
        with TemporaryDirectory() as root:
            with ReplayCheckpointStore(root) as store:
                a = create(bars, scripts, checkpoint_store=store, max_checkpoints=0)
                a.seek(12)
                self.assertGreater(a.persist_checkpoint(),0)
                want = a.seek(20).scripts
            with ReplayCheckpointStore(root) as store:
                b = create(bars, scripts, checkpoint_store=store, max_checkpoints=0)
                self.assertEqual(b.seek(12).processed_bars,0)
                self.assertEqual(b.checkpoint_restore_status,("disk",0))
                self.assertEqual(b.seek(20).scripts,want)
