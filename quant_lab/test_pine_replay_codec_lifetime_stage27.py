"""A completed owner operation must not pin its transient graph via a closure."""
import gc
import unittest
import weakref

from pine_replay_checkpoint_binary import encode_binary
from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError, decode_graph, encode_graph


class Cancellation:
    def __init__(self, cancel_at=0):
        self.calls = 0
        self.cancel_at = cancel_at

    def __call__(self):
        self.calls += 1
        return self.calls == self.cancel_at


class CheckpointLifetimeTest(unittest.TestCase):
    def run_with_collection_disabled(self, step, *, exception=None, cancel_at=0):
        previous = gc.isenabled()
        gc.disable()  # witness only; the engine never changes interpreter GC
        try:
            cb = Cancellation(cancel_at)
            handle = weakref.ref(cb)
            if exception:
                with self.assertRaises(exception):
                    step(cb)
            else:
                step(cb)
            del cb
            self.assertIsNone(handle(), "completed transient operation requires cyclic GC")
        finally:
            if previous:
                gc.enable()

    def test_binary_emitter_releases_success_and_cancel(self):
        graph = encode_graph(list(range(5000)))
        writer = lambda cb: encode_binary(graph, 1 << 20, cancelled=cb)
        self.run_with_collection_disabled(writer)
        self.run_with_collection_disabled(writer, exception=CheckpointCancelled, cancel_at=3)

    def test_graph_resolver_releases_success_cancel_and_failure(self):
        graph = encode_graph([tuple([i]) for i in range(5000)])
        reader = lambda cb: decode_graph(graph, cancelled=cb)
        self.run_with_collection_disabled(reader)
        self.run_with_collection_disabled(reader, exception=CheckpointCancelled, cancel_at=9)
        invalid = [[0], [["tuple", [[0]]]]]
        self.run_with_collection_disabled(
            lambda cb: decode_graph(invalid, cancelled=cb), exception=CheckpointError)

    def test_mutable_cycle_and_immutable_aliases_preserved(self):
        x = []
        base, separate = (x,), (x,)
        test = [base, base, separate, x]
        x.append(test)
        restored = decode_graph(encode_graph(test))
        self.assertIs(restored[0], restored[1])
        self.assertIsNot(restored[0], restored[2])
        self.assertIs(restored[0][0], restored[3])
        self.assertIs(restored[3][0], restored)
