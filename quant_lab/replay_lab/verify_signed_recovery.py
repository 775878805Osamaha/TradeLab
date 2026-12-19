"""Stage28 synthetic faults against a bounded, owner-only copy of real signed packs."""
import argparse
import errno
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import monotonic, sleep
from unittest.mock import patch

import pine_replay_checkpoint_segments as seg
from pine_replay_acceptance import load_ahv
from pine_replay_checkpoint import capture
from pine_replay_checkpoint_codec import CheckpointCancelled, CheckpointError, check_cancelled
from pine_replay_durable_acceptance import state_sha
from pine_replay_segment_acceptance import _layout
from pine_replay_session import PineReplaySession, ReplayCancelled


def digest(p):
    with p.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()

def load(a):
    return load_ahv(a.fixtures,a.extension,a.source)

def session(store, ds):
    bars,script,symbol,tf,_=ds
    return PineReplaySession(bars,[script],symbol=symbol,timeframe=tf,max_checkpoints=0,
                             checkpoint_store=store)

def native(build):
    import sysconfig
    b=build.resolve(strict=True)/('_tradelab_replay_tape'+sysconfig.get_config_var('EXT_SUFFIX'))
    if b.is_symlink() or not b.is_file():
        raise ValueError('explicit trusted local tape build is missing')
    spec=importlib.util.spec_from_file_location('_tradelab_replay_tape',b)
    tape=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tape)
    def decode(raw, *, cancelled=None):
        return tape.decode(raw if type(raw) is bytes else bytes(raw),CheckpointError,
                           None if cancelled is None else lambda:check_cancelled(cancelled))
    seg.decode_binary=decode

def flip(file,at):
    with file.open('r+b') as f:
        f.seek(at); b=f.read(1); assert len(b)==1
        f.seek(at); f.write(bytes([b[0]^1])); f.flush(); os.fsync(f.fileno())

def check(s, cursor, ds, ref):
    frame=s.seek(cursor)
    assert state_sha(s,frame,ds[1].key,ledger=cursor==len(ds[0]))==ref
    return frame

def child(a):
    ds=load(a); n=len(ds[0]); native(a.native_build)
    with _layout(a.index,n,'binary-dense') as store:
        s=session(store,ds); s.seek(n)
        def staged(*a,**kw):
            print('atomic-stage-ready',flush=True); sleep(120)
        with patch('pine_replay_checkpoint_store.os.replace',side_effect=staged):
            s.persist_checkpoint()

def main():
    args=argparse.ArgumentParser()
    args.add_argument('--index',required=True,type=Path)
    for key in ('fixtures','extension','source','oracle','native-build'):
        args.add_argument('--'+key,required=True,type=Path)
    args.add_argument('--writer-child',action='store_true')
    a=args.parse_args()
    if a.writer_child:
        child(a)
        return
    a.index=a.index.resolve(strict=True)
    if not all((a.index/name).is_file() and not (a.index/name).is_symlink()
               for name in ('.seal','.lock','.pack_format')):
        raise ValueError('existing sealed input index required')
    native(a.native_build)
    ds=load(a); n=len(ds[0]); candidates=list(a.index.glob('*.tlp'))
    original={p.name:digest(p) for p in candidates}
    oracle=json.loads(a.oracle.read_text())
    assert oracle['source_sha']==ds[-1] and oracle.get('bars',n)==n
    ref=oracle['expected'][str(n)]
    assert len(original)==24
    with _layout(a.index,n,'binary-dense') as base:
        s=session(base,ds); route=s._provenance_digest(None)
        assert base.candidates(route,n)==tuple(sorted(set(range(18,n,18))|{n},reverse=True))
        fname=base._name(route,n)
        fd=base._open_pack(fname)
        try: offsets=base._manifest(fd,route,base._bucket(n),None)
        finally:os.close(fd)
        at, size=offsets[n]; assert len(offsets)>1 and size>256
        prev=base._name(route,base._bucket(n)*base.segment_span)
        assert prev!=fname
    with TemporaryDirectory(prefix='tl28-index-fault-') as tmp:
        d=Path(tmp)
        for name in ('.seal','.pack_format',fname,prev):
            shutil.copyfile(a.index/name,d/name); (d/name).chmod(0o600)
        packet=d/fname
        approved=digest(packet)
        with _layout(d,n,'binary-dense') as store:
            # A structurally valid manifest must not make a tampered record valid.
            flip(packet,at+128)
            assert store.candidates(route,n,limit=1)==(n,)
            try:store.get(route,n)
            except CheckpointError:pass
            else:raise AssertionError('tamper accepted')
            s=session(store,ds); start=monotonic()
            fr=check(s,n,ds,ref)
            assert s.checkpoint_restore_status==('disk',1)
            assert fr.checkpoint_cursor<n and fr.processed_bars==n-fr.checkpoint_cursor
            repaired=s.persist_checkpoint()
            assert repaired>0
            roundtrip=check(session(store,ds),n,ds,ref)
            assert roundtrip.checkpoint_cursor==n and not roundtrip.processed_bars
            assert digest(packet)==approved
            recovery=dict(reprocessed_bars=fr.processed_bars, elapsed_seconds=monotonic()-start, recovered_exact_pack=True)

            # Commit never changes the visible cursor until a verified return.
            previous=min(offsets)-1
            s=session(store,ds); s.seek(previous)
            checks=0
            def abort():
                nonlocal checks
                checks+=1
                return checks==18
            try:s.seek(n,cancelled=abort)
            except ReplayCancelled:pass
            else:raise AssertionError('cancel did not abort')
            assert s.cursor==previous and digest(packet)==approved
            check(s,n,ds,ref)

            # Failure of a write before rename cannot replace the good pack.
            with patch('pine_replay_checkpoint_store.os.write',side_effect=OSError(errno.ENOSPC,'controlled')):
                try:s.persist_checkpoint()
                except OSError as ex:assert ex.errno==errno.ENOSPC
                else:raise AssertionError('ENOSPC did not abort')
            assert digest(packet)==approved and not list(d.glob('.write.*'))

        command=[sys.executable,__file__,'--index',str(d),'--writer-child']
        for key in ('fixtures','extension','source','oracle','native_build'):
            command.extend(('--'+key.replace('_','-'),str(getattr(a,key))))
        child_proc=subprocess.Popen(command,stdout=subprocess.PIPE,stderr=subprocess.PIPE,
                                    text=True,env=os.environ.copy())
        try:
            r,_,_=select.select([child_proc.stdout],[],[],30)
            assert r and child_proc.stdout.readline().strip()=='atomic-stage-ready'
            assert len(list(d.glob('.write.*')))==1
        finally:
            child_proc.kill(); child_proc.communicate(timeout=5)
        assert child_proc.returncode<0 and digest(packet)==approved
        with _layout(d,n,'binary-dense') as store:
            s=session(store,ds); check(s,n,ds,ref)
            s.persist_checkpoint()
            assert not list(d.glob('.write.*')) and digest(packet)==approved
            # Corrupt manifest: entire last pack is ignored, never decoded.
            flip(packet,0)
            assert n not in store.candidates(route,n)
            s=session(store,ds)
            fr=check(s,n,ds,ref)
            assert 0 < fr.checkpoint_cursor < min(offsets) and fr.processed_bars>0
            manifest_fallback=fr.processed_bars
    assert original=={p.name:digest(p) for p in candidates}
    print(json.dumps(dict(scope='signed index; intentional damage only in two-pack owner copy',
        c_decoder='plain', source_packs_verified_unchanged=len(original), source_anchors=638,
        record_tamper=recovery,manifest_tamper_fallback_bars=manifest_fallback,
        cancellation_checks=checks, cursor_unchanged_on_cancel=True,
        deterministic_enospc_leaves_exact_pack=True, killed_writer_reopened_exact=True,
        orphan_staging_reaped_on_next_success=True, terminal_causal_sha256=ref),indent=2))
if __name__=='__main__':main()
