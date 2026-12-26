from copy import deepcopy
from unittest import TestCase
from unittest.mock import patch

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime
from pine_replay_session import _fork_engine


def bar(i):
    v = 10 + i
    return Bar(i*60000, (i+1)*60000, v, v, v, v, 1.0)


class LiteralInputCache(TestCase):
    source = """//@version=6
indicator("ALU")
period = input.int(2, "Period", options=[2, 4])
plot(period)
"""

    def test_static_validated_once_but_site_override_change_revalidates(self):
        r = PineRuntime(self.source)
        from pine_runtime import call_input
        with patch("pine_runtime.call_input", wraps=call_input) as validator:
            self.assertEqual(r.step(bar(0)).plots[0][1], 2)
            self.assertEqual(r.step(bar(1)).plots[0][1], 2)
            self.assertEqual(validator.call_count, 1)
            r.inputs["Period"] = 4
            self.assertEqual(r.step(bar(2)).plots[0][1], 4)
            self.assertEqual(validator.call_count, 2)
            location = next(iter(r._literal_input_cache.values()))[0]
            r.inputs[location] = 3
            with self.assertRaisesRegex(PineError, "input outside"):
                r.step(bar(3))
            self.assertEqual(r.count, 3)
            del r.inputs[location]
            self.assertEqual(r.step(bar(3)).plots[0][1], 4)

    def test_input_qualified_active_flag_keeps_validation_path(self):
        r = PineRuntime("""//@version=6
indicator("Dynamic capture")
enabled = input.bool(true, "Enabled")
period = input.float(2.0, "Per bar", active=enabled)
plot(period)
""")
        from pine_runtime import call_input
        with patch("pine_runtime.call_input", wraps=call_input) as validator:
            self.assertEqual(r.step(bar(0)).plots[0][1], 2.0)
            self.assertEqual(r.step(bar(1), mode="realtime", confirmed=False).plots[0][1], 2.0)
            self.assertEqual(validator.call_count, 3)
            self.assertEqual(len(r._literal_input_cache), 1)
            r.inputs["Enabled"] = False
            self.assertEqual(r.step(bar(1), mode="realtime").plots[0][1], 2.0)
            self.assertEqual(validator.call_args.args[2]["active"], False)

    def test_fork_and_deepcopy_do_not_share_override_mutations(self):
        r = PineRuntime(self.source, inputs={"Period": 4})
        r.step(bar(0))
        fork = _fork_engine(r)
        cloned = deepcopy(r)
        fork.inputs["Period"] = 2
        self.assertEqual(fork.step(bar(1)).plots[0][1], 2)
        self.assertEqual(cloned.step(bar(1)).plots[0][1], 4)
        self.assertEqual(r.step(bar(1)).plots[0][1], 4)
