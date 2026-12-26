"""Typed nullable map and matrix reads, including reordered names."""
import unittest

from pine_frontend import PineError
from pine_runtime import Bar, PineRuntime


def candle(i, price):
    t = i * 60_000
    return Bar(t, t + 60_000, 10, 1000, 1, price, 1)


def values(frame):
    return tuple(value for _, value in frame.plots)


SOURCE = """
indicator("Nullable market state")
var book = map.new<string,int>()
var grid = matrix.new<float>(1,1)
entry = map.get(key="prior", id=book)
mirror = (book).get(key="prior")
sample = matrix.get(column=0, id=grid, row=0)
direct = grid.get(column=0,row=0)
projected = matrix.row(row=0,id=grid).get(0)
plot(entry)
plot(mirror)
plot(sample)
plot(direct)
plot(projected)
inline = matrix.get(id=matrix.new<int>(1,1), row=0,column=0)
plot(inline)
book.put(key="prior",value=bar_index)
grid.set(row=0,column=0,value=close)
"""


class PineTabularValueTests(unittest.TestCase):
    def test_typed_initial_na_and_realtime_reexecution(self):
        for version in (5, 6):
            with self.subTest(version=version):
                script = f"//@version={version}" + SOURCE
                historical = PineRuntime(script)
                live = PineRuntime(script, object_mutation_journal=True)
                for i, close in enumerate((20.125, 31.75, 101.25)):
                    prior = (20.125, 31.75)[i-1] if i else None
                    index = i-1 if i else None
                    expected = (index, index, prior, prior, prior, None)
                    initial = live.step(candle(i, 901.25), mode="realtime", confirmed=False)
                    self.assertEqual(values(initial), expected)
                    self.assertEqual(values(live.step(candle(i, close), mode="realtime")), expected)
                    self.assertEqual(values(historical.step(candle(i, close))), expected)
                    self.assertEqual(tuple(live.types[k] for k in ("entry","mirror","sample","direct","projected","inline")),
                                     ("int","int","float","float","float","int"))

    def test_no_masking_of_invalid_id_or_coordinate(self):
        for call, message in (
            ('map.get(key="x", id=grid)', "requires a non-na PineMap"),
            ('matrix.get(column=1, id=grid, row=0)', "outside"),
        ):
            with self.subTest(call=call), self.assertRaisesRegex(PineError, message):
                PineRuntime(f"""//@version=6
indicator("Invalid tabular read")
grid = matrix.new<float>(1,1)
x = {call}
plot(x)
""").step(candle(0, 10))
