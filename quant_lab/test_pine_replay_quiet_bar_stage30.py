"""Intermediate bars keep semantics when their transient frame is not returned."""
import unittest
from unittest.mock import patch

from pine_frontend import PineError
from pine_replay_checkpoint import capture
from pine_replay_session import ReplayCancelled, ReplayScript
from pine_runtime import PineRuntime
from test_pine_replay_session import IND, STRAT, bar, create


class QuietReplayBarTests(unittest.TestCase):
    def test_broker_drawings_output_history_and_checkpoint_match(self):
        indicator = IND + """
p = plot(close, "price", color=color.green)
q = plot(open, "open")
fill(p, q, color=color.red)
bgcolor(close > open ? color.green : na)
log.info("event")
"""
        scripts = [ReplayScript("indicator", indicator), ReplayScript("strategy", STRAT)]
        bars = tuple(map(bar, range(48)))
        for checkpoint_limit in (0, 4):
            baseline = create(bars, scripts, stride=8, max_checkpoints=checkpoint_limit)
            candidate = create(bars, scripts, stride=8, max_checkpoints=checkpoint_limit,
                               _omit_intermediate_output=True)
            seen = []
            original = PineRuntime.step

            def observe(engine, *args, **kwargs):
                output = original(engine, *args, **kwargs)
                if not kwargs.get("_collect_output", True):
                    seen.append(engine.count)
                    self.assertIsNone(output)
                return output

            for cursor in (23, 13, 16, 42, 32, 48):
                expected = baseline.seek(cursor)
                with patch.object(PineRuntime, "step", observe):
                    actual = candidate.seek(cursor)
                self.assertEqual(actual, expected)
                self.assertEqual(candidate.drawings("indicator"), baseline.drawings("indicator"))
                self.assertEqual(capture(cursor, candidate._engine, candidate._rows),
                                 capture(cursor, baseline._engine, baseline._rows))
            self.assertTrue(seen)
            if checkpoint_limit:
                self.assertFalse(any(cursor % 8 == 0 for cursor in seen))

    def test_nonmaterialized_bar_still_checks_visual_limit(self):
        script = ReplayScript("visual", """//@version=6
indicator("Limit")
for i = 0 to (bar_index == 2 ? 256 : 0)
    bgcolor(color.red)
plot(close)
""")
        bars = tuple(map(bar, range(6)))
        for quiet in (False, True):
            session = create(bars, [script], max_checkpoints=0,
                             _omit_intermediate_output=quiet)
            prior = session.seek(2)
            with self.assertRaisesRegex(PineError, "visual receipt limit exceeded"):
                session.seek(6)
            self.assertEqual(session.cursor, prior.cursor)
            self.assertEqual(session.seek(2).scripts, prior.scripts)

    def test_rollback_after_cancel_restores_exactly(self):
        scripts = [ReplayScript("strategy", STRAT)]
        bars = tuple(map(bar, range(20)))
        session = create(bars, scripts, max_checkpoints=0, _omit_intermediate_output=True)
        prior = session.seek(4)
        current = iter((False, False, False, False, True))
        with self.assertRaises(ReplayCancelled):
            session.seek(18, cancelled=lambda: next(current))
        self.assertEqual(session.cursor, 4)
        self.assertEqual(prior.scripts, session.seek(4).scripts)
