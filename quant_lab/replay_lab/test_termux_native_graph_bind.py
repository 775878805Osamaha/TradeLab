import math, unittest, tempfile, shutil
from unittest.mock import patch
from pathlib import Path
import pine_replay_checkpoint_codec as ref
from termux_native_tape import _compile
from collections import deque
from types import MappingProxyType
from decimal import Decimal

class BindTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not shutil.which("cc"):
            raise unittest.SkipTest("host C compiler unavailable")
        scratch = tempfile.TemporaryDirectory()
        cls.addClassCleanup(scratch.cleanup)
        cls.native = _compile(Path(__file__).with_name("native_graph_bind.c"),
                              Path(scratch.name), host_smoke=True, module_name="_tl_checkpoint_bind")

    def expedited(self, doc, **options):
        with patch.object(ref, "_native_bind_prevalidated", self.native.bind):
            return ref.decode_graph(doc, **options)

    def both(self, doc):
        a = ref.decode_graph(doc)
        b = self.expedited(doc)
        self.assertEqual(ref.encode_graph(a), ref.encode_graph(b))
        return a, b

    def test_cycles_identity_and_distinct(self):
        links=[]
        lhs=tuple([links]); rhs=tuple([links])
        proxy_data={}
        proxy=MappingProxyType(proxy_data)
        root=[lhs,rhs,lhs,links,proxy,deque([None], maxlen=2),Decimal('1.25')]
        links.extend((root,proxy,links))
        proxy_data['x']=root
        _, got = self.both(ref.encode_graph(root))
        self.assertIs(got[0],got[2]); self.assertIsNot(got[0],got[1])
        self.assertIs(got[0][0],got[3]); self.assertIs(got,got[3][0]); self.assertIs(got[3],got[3][2])
        self.assertIs(got[4]['x'],got); self.assertIs(got[4],got[3][1])
        self.assertIsNot(got[3],links)
    def test_numeric_identity_combinations(self):
        mixed = [*range(200), *map(float, range(200)), True, False, None,
                 '\u0639'*3, 2**63-1, -(2**63), -0.0, 1e-200]
        before, after = self.both(ref.encode_graph(mixed))
        self.assertEqual([type(x) for x in before], [type(x) for x in after])
        self.assertEqual(-1.0, math.copysign(1.0, after[-2]))
    def test_bad_graphs(self):
        malformed = [
            [[0],[['tuple',[[0]]]]],
            [[0],[['tuple',[[1]]],['frozenset',[[0]]]]],
            [[0],[['list',[[999]]]]],
            [[0],[['list',[[True]]]]],
            [[0],[['list',[2**63]]]],
            [[0],[['list',[float('nan')]]]],
            [[0],[['list',[float('inf')]]]],
            [[0],[['dict',[[0,'a'],[0,'b']]]]],
            [[0],[['readonly',[[0,'a'],[0,'b']]]]],
            [[0],[['dict',[['x']]]]],
            [[0],[['list',[]], ['tuple',[[1]]]]],
            [[0],[['tuple',[[i+1]]] for i in range(65)] + [['tuple',[]]]],
        ]
        for doc in malformed:
            with self.subTest(doc_id=id(doc)):
                with self.assertRaises(ref.CheckpointError) as a:
                    ref.decode_graph(doc)
                with self.assertRaises(ref.CheckpointError) as b:
                    self.expedited(doc)
                self.assertEqual(str(a.exception),str(b.exception))
    def test_orphan_immutable_nodes_charge_edges_and_validate_nested_tokens(self):
        # The engine audits every wire node, including ones not reached by
        # the returned root. Eager native resolution must count the same
        # implicit owner reference as read([i]) in the reference binder.
        doc = [None, [['tuple', [[1], 7]], ['tuple', [21]]]]
        with patch.object(ref, "_MAX_EDGES", 5):
            self.assertEqual(self.both(doc), (None, None))
        with patch.object(ref, "_MAX_EDGES", 4):
            for decode in (ref.decode_graph, self.expedited):
                with self.assertRaisesRegex(ref.CheckpointError, "graph edge limit"):
                    decode(doc)
        invalid = [None, [['tuple', [[1]]], ['tuple', [[999]]]]]
        for decode in (ref.decode_graph, self.expedited):
            with self.assertRaisesRegex(ref.CheckpointError, "out of bounds"):
                decode(invalid)

    def test_dense_float_windows_charge_edges_and_keep_exact_aliasing(self):
        window = [float(i) / 7.0 for i in range(90)]
        window[19] = -0.0
        small = window[:31]
        doc = ref.encode_graph([window, window, small, window[:]])
        _, got = self.both(doc)
        self.assertIs(got[0], got[1])
        self.assertIsNot(got[0], got[3])
        self.assertEqual(math.copysign(1.0, got[0][19]), -1.0)
        self.assertTrue(all(type(v) is float for v in got[0]))

        float_node = [[0], [["list", window]]]
        for limit in (len(window), len(window) + 1):
            with patch.object(ref, "_MAX_EDGES", limit):
                if limit > len(window):
                    self.both(float_node)
                else:
                    for decode in (ref.decode_graph, self.expedited):
                        with self.assertRaisesRegex(ref.CheckpointError, "graph edge limit"):
                            decode(float_node)
        # A late reference or invalid scalar must leave fast-path validation
        # and use the original edge-counted lookup, including error order.
        cyclic = [[0], [["list", window[:-1] + [[0]]]]]
        _, cycle = self.both(cyclic)
        self.assertIs(cycle, cycle[-1])
        for bad in (float("nan"), float("-inf"), [99]):
            malformed = [[0], [["list", window[:-1] + [bad]]]]
            for limit in (len(window) - 1, len(window) + 1):
                with patch.object(ref, "_MAX_EDGES", limit):
                    with self.assertRaises(ref.CheckpointError) as old:
                        ref.decode_graph(malformed)
                    with self.assertRaises(ref.CheckpointError) as new:
                        self.expedited(malformed)
                    self.assertEqual(str(new.exception), str(old.exception))

    def test_cancellation_uses_reference_resolver(self):
        def forbidden(*_):
            self.fail("C binder must not run with cancellation callback")

        n = [0]

        def cancellation():
            n[0] += 1
            return n[0] == 2

        with patch.object(ref, "_native_bind_prevalidated", forbidden):
            with self.assertRaises(ref.CheckpointCancelled):
                ref.decode_graph(ref.encode_graph([*range(9000)]), cancelled=cancellation)


if __name__=='__main__':
    unittest.main(verbosity=2)
