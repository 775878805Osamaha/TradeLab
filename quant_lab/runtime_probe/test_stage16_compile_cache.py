"""The worker cache only shares successful compiler programs, never runtime state."""
import copy
from concurrent.futures import ThreadPoolExecutor
import json
import unittest

from .benchmark import example
from .contract import _cached_program, encode, execute
from .native_wire import handle


SCRIPT = '''//@version=6
indicator("State witness")
offset = input.int(0, "Offset")
var arr = array.new<int>()
arr.push(bar_index + offset)
plot(arr.size(), "Count")
plot(arr.last(), "Offset")
'''


class Stage16CompileCache(unittest.TestCase):
    def setUp(self):
        _cached_program.cache_clear()
        self.addCleanup(_cached_program.cache_clear)

    def request(self, offset=0):
        request = example(4, "historical", "events")
        request.update(script=SCRIPT, inputs={"Offset": offset})
        return request

    def test_native_worker_caches_ast_and_never_state(self):
        requests = [self.request(i) for i in range(8)]
        wanted = [execute(req) for req in requests]
        self.assertTrue(all(row["ok"] for row in wanted), wanted)
        self.assertEqual(len({row["output_sha256"] for row in wanted}), 8)

        def call(req):
            return json.loads(handle(encode(req), lambda: False))

        first = call(requests[0])
        with ThreadPoolExecutor(max_workers=4) as pool:
            cached = [first, *pool.map(call, requests[1:])]
        for candidate, reference in zip(cached, wanted):
            self.assertEqual(candidate["output_sha256"], reference["output_sha256"])
            self.assertEqual(candidate["events"], reference["events"])
        self.assertEqual(_cached_program.cache_info().hits, 7)
        self.assertEqual(_cached_program.cache_info().misses, 1)

    def test_lru_bounded_and_exact_source_identity(self):
        initial = self.request()
        for i in range(5):
            req = copy.deepcopy(initial)
            req["script"] += f"\n// editor revision {i}\n"
            self.assertTrue(execute(req, cache_program=True)["ok"])
        self.assertEqual(_cached_program.cache_info().currsize, 4)
        initial["script"] += "\n// editor revision 0\n"
        recompiled = execute(initial, cache_program=True)
        self.assertEqual(_cached_program.cache_info().misses, 6)
        self.assertEqual(recompiled["source_sha256"], execute(initial)["source_sha256"])

    def test_cancelled_invalid_requests_cannot_fill_cache_and_failures_not_retained(self):
        req = self.request()
        self.assertEqual(execute(req, cache_program=True, cancelled=lambda: True)
                         ["error"]["phase"], "cancelled")
        malformed = copy.deepcopy(req)
        malformed["updates"] = []
        self.assertEqual(execute(malformed, cache_program=True)["error"]["phase"], "validation")
        self.assertEqual(_cached_program.cache_info().misses, 0)

        req["script"] = "invalid syntax***"
        for _ in range(2):
            got = execute(req, cache_program=True)
            self.assertEqual(got["error"]["phase"], "compile")
            self.assertEqual(got["error"], execute(req)["error"])
        self.assertEqual(_cached_program.cache_info().currsize, 0)
        self.assertEqual(_cached_program.cache_info().misses, 2)
