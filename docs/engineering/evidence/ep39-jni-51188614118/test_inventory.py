"""Verifier-only replay of the job's ELF inventory, no app assembly."""
import ast, json, unittest
from pathlib import Path

root = Path(__file__).resolve().parent
elf = json.loads((root/'elf.json').read_text())
jni = 'lib/arm64-v8a/libdartjni.so'
expected = {k.split('/')[-1]:v for k,v in elf.items()
            if k.split('/')[-1] not in ('libdartjni.so','libapp.so','libflutter.so','libvmservice_snapshot.so')}
def require(ok):
    if not ok:
        raise ValueError()

def verify(files, name='ep39_delivery.py'):
    source = (root/name).read_text()
    start = source.index('        libs = {')
    end = source.index('        require(sha(z.read("assets/tl_history_owner', start)
    import textwrap
    body = textwrap.dedent(source[start:end])
    class Archive:
        namelist = lambda self: list(files)
        read = lambda self,k: files[k]
    exec(compile(ast.parse(body),name,'exec'), dict(expected=expected,require=require,z=Archive(),sha=lambda digest:digest))

class Replay(unittest.TestCase):
    def test_observed(self):
        self.assertEqual(len(expected),8)
        verify(elf)
    def test_missing(self):
        for k in elf:
            if 'vmservice' not in k:
                with self.assertRaises(ValueError):
                    verify({p:v for p,v in elf.items() if p!=k})
    def test_mutated(self):
        for k in elf:
            if not k.endswith('/libapp.so'):
                with self.assertRaises(ValueError):
                    verify({**elf,k:'0'*64})
    def test_extra(self):
        for key in ['lib/arm64-v8a/unreviewed.so','lib/x86/libdartjni.so','lib/arm64-v8a/extra']:
            with self.assertRaises(ValueError):
                verify({**elf,key:elf[jni]})
    def test_optional(self):
        verify({k:v for k,v in elf.items() if 'vmservice' not in k})

if __name__=='__main__':
    unittest.main()
