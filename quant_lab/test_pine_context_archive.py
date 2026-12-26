import unittest

from pine_context_archive import combine_batches, read_native_batch


def make(start=0, end=7200000, bar_end=3600000, frame="60", end_count=1, remote="",
         sha="a"*64, origin=""):
    return read_native_batch((f"Date,Message\nt,TV6CTX|META|TVC:GOLD|{frame}|UTC|regular|0.001|1\n{origin}"
                              f"t,TV6CTX|CHART|{start}|{start}|{bar_end}|10|20|9|11|4\n{remote}"
                              f"t,TV6CTX|END|{end_count}|{int(bool(remote))}|{start}|{end}\n").encode(),
                             source_sha256=sha)


class PineContextArchiveTest(unittest.TestCase):
    def test_adjacent_windows_keep_short_session_end_and_gap(self):
        a, b = make(bar_end=1800000), make(7200000,14400000,10800000)
        data = combine_batches((a,b), expected_chart_opens=(0,7200000))
        self.assertEqual((1800000,10800000), tuple(c.end for c in data.chart))
        self.assertTrue(data.chart_timeline_verified)
        self.assertFalse(combine_batches((a,b)).chart_timeline_verified)

    def test_reject_missing_or_unexpected_sessions(self):
        with self.assertRaisesRegex(ValueError,"independent"):
            combine_batches((make(),), expected_chart_opens=[0, 3600000])
        with self.assertRaisesRegex(ValueError,"adjacent"):
            combine_batches((make(),make(7200001,14400000,10800000)))

    def test_detect_truncation_and_source_change(self):
        with self.assertRaisesRegex(ValueError,"count"):
            make(end_count=2)
        with self.assertRaisesRegex(ValueError,"source"):
            combine_batches((make(),make(7200000,14400000,10800000,sha="b"*64)))

    def test_remote_can_begin_before_observation_and_keeps_own_close(self):
        batch = make(3600000,7200000,7200000,
                     remote="t,TV6CTX|GOLD120|3600000|0|5400000|10|22|8|12|10\n")
        self.assertEqual(5400000,batch.requested[0].end)
        with self.assertRaisesRegex(ValueError,"future"):
            make(remote="t,TV6CTX|GOLD120|0|0|7200000|10|22|8|12|10\n")

    def test_validates_continuity_from_native_dataset_index(self):
        a=make(origin="t,TV6CTX|ORIGIN|0|0|1\n")
        b=make(7200000,14400000,10800000,origin="t,TV6CTX|ORIGIN|0|1|2\n")
        self.assertTrue(combine_batches((a,b)).indexed_origin_verified)
        self.assertFalse(combine_batches((b,)).indexed_origin_verified)
        with self.assertRaisesRegex(ValueError,"index"):
            combine_batches((a,make(7200000,14400000,10800000,origin="t,TV6CTX|ORIGIN|0|2|2\n")))

    def test_open_bounded_capture_preserves_peer_close_after_window(self):
        a=make(end=1800000, bar_end=3600000)
        self.assertEqual(1800000,a.end)
        self.assertEqual(3600000,a.chart[-1].end)
        with self.assertRaisesRegex(ValueError,"overlapping"):
            combine_batches((a,make(1800000,5400000,5400000)))
