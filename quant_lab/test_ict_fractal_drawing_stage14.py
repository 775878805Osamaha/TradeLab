import unittest
from collections import Counter

from ict_fractal_drawing_stage14 import (
    Timeline, _chart_revision, _counter, _engine, _inputs_at_sites,
    _hour_preview, opacity_byte,
)
from pine_feed_context import RequestContext
from pine_frontend import PineError
from pine_runtime import Bar

BASE = '''//@version=6
indicator("draw lifecycle control", overlay=true, max_lines_count=2)
'''
CLOSED = Bar(300_000, 600_000, 100, 105, 98, 103, 20)
DRAFT = Bar(300_000, 600_000, 100, 104, 99, 104, 12)


class Stage14DrawingReceiptTests(unittest.TestCase):
    def test_alpha_distinguishes_absent_color_from_transparent_paint(self):
        self.assertIsNone(opacity_byte(None))
        self.assertEqual(opacity_byte("#12345600"), 0)
        self.assertEqual(opacity_byte("#12345680"), 128)
        self.assertEqual(opacity_byte("#123456"), 255)
        self.assertEqual(opacity_byte("color.blue"), 255)
        for invalid in ("#1234", "#gg123400", 255, False):
            with self.assertRaises(ValueError):
                opacity_byte(invalid)

    def test_resolves_input_site_without_editing_source_or_using_blank_title(self):
        script = BASE + """
skip = input.int(1, "")
wanted = input.int(2, "")
line.new(bar_index, open, bar_index+1, close, width=wanted)
"""
        inputs = _inputs_at_sites(script, {"wanted": 7})
        runtime, store = _engine(script, {}, allow_future=False, inputs=inputs)
        _, tick = store.observed_step(runtime, CLOSED)
        self.assertEqual(tick[0]["values"]["width"], 7)
        with self.assertRaisesRegex(ValueError, "ambiguous"):
            _inputs_at_sites(script + 'wanted = input.int(3, "")\n', {"wanted": 7})
        with self.assertRaisesRegex(ValueError, "site missing"):
            _inputs_at_sites(script, {"unknown": 7})

    def test_reducer_reconstructs_style_opaque_width_and_terminal_order(self):
        script = BASE + '''
l = line.new(bar_index, open, bar_index+1, close, color=#FF000080, style=line.style_dotted, width=3)
line.set_color(l, #00000000)
line.set_width(l, 4)
line.set_style(l, line.style_dashed)
b = box.new(bar_index, high, bar_index+1, low, border_color=na, bgcolor=#44556640, border_width=2)
box.delete(b)
'''
        runtime, store = _engine(script, {}, allow_future=False)
        _, events = store.observed_step(runtime, CLOSED)
        state = Timeline()
        canonical = state.apply(events, 0)
        state.checked(store)
        counts, alphas, widths, styles = Counter(), Counter(), Counter(), Counter()
        _counter(events, counts, alphas, widths, styles)
        self.assertEqual([e[0] for e in canonical], ["new", "set", "set", "set", "new", "delete"])
        self.assertEqual(alphas, {"line.color.128": 1, "line.color.0": 1, "box.bgcolor.64": 1,
                                  "box.border_color.na": 1, "box.text_color.255": 1})
        self.assertEqual(widths, {"line.width.3": 1, "line.width.4": 1, "box.border_width.2": 1})
        self.assertEqual(styles["line.style.line.style_dashed"], 1)
        self.assertEqual(state.visible()[0]["width"], 4)
        self.assertEqual(state.visible()[0]["color"], "#00000000")

    def test_lifecycle_requires_live_copy_and_correct_gc_ancestry(self):
        script = BASE + '''
l = line.new(bar_index, open, bar_index+1, close, width=3)
cp = line.copy(l)
line.new(bar_index, low, bar_index+1, high)
'''
        runtime, store = _engine(script, {}, allow_future=False)
        _, events = store.observed_step(runtime, CLOSED)
        canonical = Timeline().apply(events, 0)
        self.assertEqual(canonical[1][:4], ("copy", "line", 2, 1))
        self.assertEqual(canonical[-1][:4], ("gc", "line", 1, None))
        bad_copy = [events[0], {**events[1], "values": {**events[1]["values"], "source_id": 999}}]
        with self.assertRaisesRegex(ValueError, "live parent"):
            Timeline().apply(bad_copy, 0)
        with self.assertRaisesRegex(ValueError, "oldest ID"):
            Timeline().apply((*events[:-1], {**events[-1], "id": events[1]["id"]}), 0)
        with self.assertRaisesRegex(ValueError, "tick index"):
            Timeline().apply(events, 1)

    def test_local_replay_matches_historical_without_mtf_and_realtime_rolls_back(self):
        script = BASE + '''
var line retained = na
if close > open
    if na(retained)
        retained := line.new(bar_index, open, bar_index+1, close, color=#33445544)
    else
        line.set_y2(retained, close)
if barstate.isrealtime and not barstate.isconfirmed
    label.new(bar_index, close, "provisional")
'''
        historic, historic_store = _engine(script, {}, allow_future=False)
        replay, replay_store = _engine(script, {}, allow_future=False)
        live, live_store = _engine(script, {}, allow_future=False)
        control = Timeline()
        _, hist = historic_store.observed_step(historic, CLOSED)
        expected = control.apply(hist, 0)
        _, replay_events = replay_store.observed_step(replay, CLOSED, mode="replay",
                                                     request_context=RequestContext("replay", "s1"))
        r_timeline = Timeline()
        self.assertEqual(expected, r_timeline.apply(replay_events, 0))
        r_timeline.checked(replay_store)
        _, provisional = live_store.observed_step(live, DRAFT, mode="realtime", confirmed=False)
        self.assertEqual([e["kind"] for e in provisional], ["line", "label"])
        _, live_events = live_store.observed_step(live, CLOSED, mode="realtime", confirmed=True)
        committed = Timeline()
        self.assertEqual(expected, committed.apply(live_events, 0))
        committed.checked(live_store)
        self.assertFalse(live_store.all("label"))
        self.assertGreater(live_store.all("line")[0].id, provisional[-1]["id"])

    def test_a_failed_step_does_not_leak_a_provisional_receipt(self):
        script = BASE + '''
line.new(bar_index, open, bar_index+1, close)
line.new(bar_index, open, bar_index+900, close)
'''
        runtime, store = _engine(script, {}, allow_future=False)
        with self.assertRaises(PineError):
            store.observed_step(runtime, CLOSED)
        self.assertEqual(runtime.count, 0)
        self.assertIsNone(store.tick_events)
        self.assertEqual(store.visible(), [])

    def test_controlled_preview_uses_earlier_bars_from_active_hour_only(self):
        previous_hour = Bar(0, 300_000, 120, 130, 110, 125, 7)
        consumed = Bar(3_600_000, 3_900_000, 100, 103, 98, 102, 2)
        target = Bar(3_900_000, 4_200_000, 102, 112, 94, 110, 12)
        draft = _chart_revision(target, 0.25)
        preview = _hour_preview([previous_hour, consumed], draft)
        self.assertEqual(preview, Bar(3_600_000, 7_200_000, 100, 104.5, 98, 104, 5))
        self.assertLess(preview.high, target.high)
        self.assertLess(preview.volume, target.volume)


if __name__ == "__main__":
    unittest.main()
