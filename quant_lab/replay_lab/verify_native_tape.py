"""Differential tests for the explicitly built Linux TLRBN002 accelerator."""
import argparse
import math
from pathlib import Path
from random import Random
import struct
import sys
import unittest

import pine_replay_checkpoint_binary as reference
from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError, decode_graph, encode_graph


def compatible(a,b):
    if type(a) is not type(b): return False
    if isinstance(a,list): return len(a)==len(b) and all(compatible(x,y) for x,y in zip(a,b))
    if isinstance(a,float): return struct.pack("<d",a)==struct.pack("<d",b)
    return a==b


class DeltaTapeTests(unittest.TestCase):
    def test_scalar_lanes_signed_zero_limits_and_surrogates(self):
        graph=[None,True,False,-2**63,2**63-1,2**40,-2**41,0.0,-0.0,
               "f\ud800", [i+.25 for i in range(2049)], [4], [[3]], "🚩", []]
        b=reference.encode_binary(graph,8<<20)
        self.assertTrue(compatible(graph,self.native.decode(b,CheckpointError,None)))

    def test_graph_alias_and_cycles(self):
        loop=[]
        distinct1,distinct2=([3],),([3],)
        obj={'shared':[distinct1,distinct1], 'distinct':distinct2, 'cycle':loop}
        loop.append(obj)
        b=reference.encode_binary(encode_graph(obj),1<<20)
        restored=decode_graph(self.native.decode(b,CheckpointError,None))
        self.assertIs(restored['shared'][0],restored['shared'][1])
        self.assertIsNot(restored['shared'][0],restored['distinct'])
        self.assertIs(restored['cycle'][0],restored)

    def test_callback_before_and_inside_each_workload(self):
        b=reference.encode_binary([[float(j) for j in range(21000)],["x"+str(i) for i in range(4000)]],8<<20)
        for threshold in [1,2,5,14]:
            count=0
            def cb():
                nonlocal count
                count+=1
                if count==threshold: raise CheckpointCancelled("owner cancelled")
            with self.assertRaisesRegex(CheckpointCancelled,"owner cancelled"):
                self.native.decode(b,CheckpointError,cb)

    def test_differential_mutations_lengths_and_types(self):
        rng=Random(26025)
        graph=[[-2**63,-2,0,1,True,False,None,2**57],["abc","def","a\ud800","🚩"],[j/7 for j in range(39)],[[3], [125]]]
        b=reference.encode_binary(graph,65536)
        cases=[b[:i] for i in range(len(b))]
        for _ in range(1500):
            mut=bytearray(b)
            for j in range(rng.randint(1,3)): mut[rng.randrange(len(b))]=rng.randrange(256)
            cases.append(bytes(mut))
        invalid=0
        for v in cases:
            try: a=reference.decode_binary(v)
            except CheckpointError:
                invalid+=1
                with self.assertRaises(CheckpointError): self.native.decode(v,CheckpointError,None)
            else:
                self.assertTrue(compatible(a,self.native.decode(v,CheckpointError,None)))
        self.assertGreater(invalid,1000)
        self.assertGreater(len(cases)-invalid,100)
        with self.assertRaises(TypeError):
            self.native.decode(memoryview(b),CheckpointError,None)


    def test_readonly_reference_memo_does_not_unify_distinct_runtime_nodes(self):
        shared = [1]
        x = [shared, shared, [1], []]
        x[-1].append(x)
        graph = encode_graph(x)
        b = reference.encode_binary(graph, 1 << 20)
        tape = self.native.decode_graph_tape(b, CheckpointError,None)
        self.assertTrue(compatible(graph,tape))
        self.assertIs(tape[1][0][1][0],tape[1][0][1][1])
        restored = decode_graph(tape)
        self.assertIs(restored[0],restored[1])
        self.assertIsNot(restored[0],restored[2])
        self.assertIs(restored[3][0],restored)
        for truncate in range(len(b)):
            with self.assertRaises(CheckpointError):
                self.native.decode_graph_tape(b[:truncate],CheckpointError,None)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("explicit_build_directory",type=Path)
    a=p.parse_args()
    sys.path.insert(0,str(a.explicit_build_directory.resolve()))
    import _tradelab_replay_tape as native
    DeltaTapeTests.native=native
    tests=unittest.defaultTestLoader.loadTestsFromTestCase(DeltaTapeTests)
    result=unittest.TextTestRunner(verbosity=2).run(tests)
    sys.exit(not result.wasSuccessful())

if __name__=="__main__":
    main()
