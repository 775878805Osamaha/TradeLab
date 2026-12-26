import unittest
from decimal import Decimal as D

from pine_price_orders import (
    HistoricalBar, PriceOrder, PriceOrderBook, PriceOrderError, PricePolicy, match_price_order,
)


def order(kind, side="buy", **levels):
    return PriceOrder("L", side, kind, 2, 0, **levels)


class PriceMatchingTests(unittest.TestCase):
    def test_favorable_gap_fills_limit_at_open_and_no_slippage(self):
        m = match_price_order(order("limit", limit=100), HistoricalBar(1, 96, 100, 95, 97),
                              PricePolicy(1, 2))
        self.assertIsNone(m.pending)
        self.assertEqual((m.events[0].phase, m.events[0].price, m.events[0].quantity),
                         ("open", D(96), D(2)))

    def test_intrabar_touched_limit_is_filled_without_gap(self):
        m = match_price_order(order("limit", "sell", limit=104), HistoricalBar(1, 99, 104, 96, 100))
        self.assertEqual((m.events[0].phase, m.events[0].price), ("intrabar", D(104)))
        k = order("limit", limit=94)
        self.assertIs(match_price_order(k, HistoricalBar(1, 99, 104, 96, 100)).pending, k)

    def test_stop_gap_and_intrabar_have_distinct_base_prices(self):
        s = order("stop", "sell", stop=95)
        policy = PricePolicy(".25", 2)
        g = match_price_order(s, HistoricalBar(1, 91, 98, 90, 96), policy)
        t = match_price_order(s, HistoricalBar(1, 98, 99, 90, 96), policy)
        self.assertEqual((g.events[0].phase, g.events[0].price), ("open", D("90.50")))
        self.assertEqual((t.events[0].phase, t.events[0].price), ("intrabar", D("94.50")))

    def test_stop_limit_tracks_sequence_and_ignore_pretrigger_touches(self):
        sl = order("stop_limit", stop=103, limit=99)
        high_first = match_price_order(sl, HistoricalBar(1, 102, 104, 96, 101))
        self.assertEqual([(e.action, e.price) for e in high_first.events], [("activate", D(103)), ("fill", D(99))])
        low_first = match_price_order(sl, HistoricalBar(1, 97, 104, 96, 101))
        self.assertEqual([e.action for e in low_first.events], ["activate"])
        self.assertEqual(low_first.pending.activated_bar, 1)
        res = match_price_order(low_first.pending, HistoricalBar(2, 98, 103, 96, 101))
        self.assertEqual((res.events[0].phase, res.events[0].price), ("open", D(98)))

    def test_open_gap_stop_limit_activates_but_does_not_fill_on_gap(self):
        res = match_price_order(order("stop_limit", "sell", stop=97, limit=101),
                                HistoricalBar(1, 95, 100, 93, 94))
        self.assertEqual([(e.action, e.phase, e.price) for e in res.events], [("activate", "open", D(95))])
        self.assertEqual(res.pending.activated_bar, 1)

    def test_equidistant_extremes_fail_closed_only_when_outcome_diverges(self):
        b = HistoricalBar(1, 100, 104, 96, 101)
        with self.assertRaisesRegex(PriceOrderError, "equidistant"):
            match_price_order(order("stop_limit", stop=103, limit=99), b)
        self.assertEqual(match_price_order(order("limit", limit=99), b).events[0].price, D(99))

    def test_invalid_grid_sequence_and_ambiguous_same_tick_rejected(self):
        with self.assertRaises(PriceOrderError):
            order("stop_limit", stop=100, limit=100)
        with self.assertRaises(PriceOrderError):
            match_price_order(order("limit", limit=95), HistoricalBar(0, 98, 100, 96, 99))
        with self.assertRaises(PriceOrderError):
            match_price_order(order("limit", limit="95.5"), HistoricalBar(1, 98, 100, 96, 99), PricePolicy(1))
        with self.assertRaises(PriceOrderError):
            HistoricalBar(1, 90, 98, 92, 96)

    def test_book_lifecycle_rejects_reruns_and_cancel_clears_id(self):
        b = PriceOrderBook()
        b.process(HistoricalBar(0, 100, 105, 96, 100))
        b.submit(order("limit", limit=97))
        with self.assertRaisesRegex(PriceOrderError, "only one"):
            b.submit(order("stop", stop=102))
        self.assertFalse(b.cancel("wrong"))
        self.assertTrue(b.cancel("L"))
        with self.assertRaisesRegex(PriceOrderError, "contiguous"):
            b.process(HistoricalBar(2, 96, 97, 92, 94))
        self.assertEqual(b.process(HistoricalBar(1, 96, 97, 92, 94)).events, ())

    def test_submission_bar_extrema_are_not_peeked_for_close_execution(self):
        b = PriceOrderBook()
        b.process(HistoricalBar(0, 100, 110, 90, 100))
        self.assertFalse(b.submit(order("limit", limit=95), process_on_close=True).events)
        b.cancel("L")
        m = b.submit(order("limit", limit=105), process_on_close=True)
        self.assertEqual((m.events[0].phase, m.events[0].price), ("close", D(100)))
        self.assertIsNone(b.pending)
        with self.assertRaisesRegex(PriceOrderError, "already marketable"):
            b.submit(order("stop", stop=95))

    def test_ambiguity_does_not_advance_the_order_book(self):
        b = PriceOrderBook()
        b.process(HistoricalBar(0, 100, 105, 96, 100))
        b.submit(order("stop_limit", stop=103, limit=99))
        with self.assertRaisesRegex(PriceOrderError, "equidistant"):
            b.process(HistoricalBar(1, 100, 104, 96, 101))
        self.assertIsNone(b.pending.activated_bar)
        self.assertTrue(b.cancel("L"))
        self.assertEqual(b.process(HistoricalBar(1, 100, 104, 96, 101)).events, ())
