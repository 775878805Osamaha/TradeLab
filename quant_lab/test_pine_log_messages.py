"""Scoped runtime logging, without claiming a TradingView log pane."""
import unittest

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime


def bar(index, price=12.5):
    return Bar(index * 60000, (index + 1) * 60000, 12, 20, 10, price, 25)


def pine(version, body):
    return f'//@version={version}\nindicator("Log witness")\n' + body


class PineLogMessagesTest(unittest.TestCase):
    def test_level_messages_and_documented_spacing_in_two_dialects(self):
        body = """
emit(float price) =>
    log.warning("price {0, number, 0.00} on {1}", price, bar_index)
    price
value = emit(close)
log.info("literal {not formatted}")
if barstate.isconfirmed
    log.error("sample {0}: {1}", bar_index, value)
plot(value)
"""
        for version in (5, 6):
            with self.subTest(version=version):
                out = PineRuntime(pine(version, body)).step(bar(0))
                self.assertEqual(out.logs, (
                    "[WARNING] price 12.50 on 0",
                    "literal {not formatted}",
                    "[ERROR] sample 0: 12.5",
                ))
                self.assertEqual(out.plots, (("Plot", 12.5),))

    def test_independent_unconfirmed_frames_and_acceptance_of_plain_markup(self):
        script = pine(6, """
if barstate.isconfirmed
    log.info("closed {0}", close)
else
    log.warning("tick {0}", close)
plot(close)
""")
        machine = PineRuntime(script)
        for close in (12.5, 14.0):
            out = machine.step(bar(0, close), mode="realtime", confirmed=False)
            self.assertEqual(out.logs, (f"[WARNING] tick {close:g}",))
        self.assertEqual(machine.step(bar(0, 13), mode="realtime").logs,
                         ("closed 13",))
        replay = PineRuntime(script)
        self.assertEqual(replay.step(bar(0, 13), mode="replay").logs,
                         ("closed 13",))

    def test_invalid_format_does_not_pretend_to_produce_a_pine_message(self):
        for source in (
            'log.error(close)',
            'log.warning("{5}", 1)',
            'log.error("{0, printf}", 1)',
            'log.info("{0}{0}", str.repeat("x", 3000))',
            'log.info("x",' + ','.join('1' for _ in range(65)) + ')',
        ):
            with self.subTest(source=source), self.assertRaisesRegex(PineError, "log\\."):
                machine = PineRuntime(pine(6, source))
                machine.step(bar(0))

    def test_shared_format_dialect_and_opt_out_of_output_collection(self):
        code = pine(6, 'log.info(str.format("{ 0, number, 0.0 }", close))')
        vm = PineRuntime(code)
        self.assertEqual(vm.step(bar(0)).logs, ("12.5",))
        self.assertIsNone(vm.step(bar(1), mode="replay", _collect_output=False))
        self.assertEqual(vm.step(bar(2, 12)).logs, ("12.0",))
