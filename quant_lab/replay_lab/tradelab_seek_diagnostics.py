"""Opt-in timing probes for a dedicated, single-threaded Replay lab process."""
from collections import defaultdict
from contextlib import ExitStack, contextmanager
from dataclasses import dataclass
from functools import wraps
import gc
import resource
from time import perf_counter_ns, thread_time_ns
from unittest.mock import patch


@dataclass
class Sample:
    wall: int
    cpu: int
    child_wall: int = 0
    child_cpu: int = 0


def _scheduler():
    # Android may intentionally hide scheduler accounting. Explicitly missing
    # is different from an available counter that recorded zero delay.
    try:
        with open('/proc/thread-self/schedstat', encoding='ascii') as src:
            run, wait, slices = map(int, src.read(256).split())
        return (run, wait, slices) if slices else None
    except (OSError, ValueError):
        return None


class Phases:
    def __init__(self):
        self.row = None
        self.stack = []
        self.gc_depth = None

    def _start(self):
        mark = Sample(perf_counter_ns(), thread_time_ns())
        self.stack.append(mark)
        return mark

    def _stop(self, name, mark):
        wall, cpu = perf_counter_ns() - mark.wall, thread_time_ns() - mark.cpu
        assert self.stack.pop() is mark
        if self.stack:
            self.stack[-1].child_wall += wall
            self.stack[-1].child_cpu += cpu
        nums = self.row[name]
        nums[0] += wall - mark.child_wall
        nums[1] += cpu - mark.child_cpu
        nums[2] += 1

    @contextmanager
    def track(self, name):
        mark = self._start()
        try:
            yield
        finally:
            self._stop(name, mark)

    def _wrap(self, owner, attr, name):
        original = getattr(owner, attr)
        @wraps(original)
        def timed(*args, **kwargs):
            if self.row is None:
                return original(*args, **kwargs)
            with self.track(name):
                return original(*args, **kwargs)
        return patch.object(owner, attr, timed)

    def _gc(self, phase, info):
        if self.row is None:
            return
        if phase == 'start':
            self.gc_depth = self._start()
        elif self.gc_depth is not None:
            self._stop('gc_gen_' + str(info['generation']), self.gc_depth)
            self.gc_depth = None

    @contextmanager
    def probes(self):
        import pine_replay_checkpoint as checkpoint
        import pine_replay_checkpoint_segments as segments
        import pine_replay_session as replay
        from pine_runtime import PineRuntime
        store = segments.ReplayCheckpointSegmentStore
        probes = (
            (store, 'candidates', 'anchor_search'),
            (store, '_open_pack', 'file_open'),
            (store, '_read_at', 'disk_read'),
            (store, '_manifest', 'manifest_parse'),
            (store, '_mac', 'hmac'),
            (store, '_read_record', 'record_validation'),
            (segments, '_inflate', 'inflate'),
            (segments, 'restore_delta', 'delta'),
            (segments, 'decode_binary', 'plain_c_decode'),
            (replay, '_fork_engine', 'fork_seed'),
            (checkpoint, 'restore', 'restore_checks'),
            (checkpoint, 'decode_graph', 'object_graph_construct_and_bind'),
            (checkpoint, '_apply', 'apply_runtime_state'),
            (checkpoint, '_restore_calculated', 'restore_calculated_feeds'),
            (PineRuntime, 'step', 'step_including_output'),
            (replay, 'deepcopy', 'copy_output'),
        )
        with ExitStack() as cleanup:
            for owner, attr, name in probes:
                cleanup.enter_context(self._wrap(owner, attr, name))
            callback = self._gc
            gc.callbacks.append(callback)
            cleanup.callback(gc.callbacks.remove, callback)
            yield

    @contextmanager
    def measure(self, *, profile=True):
        if self.row is not None:
            raise RuntimeError('nested Replay diagnostic sample')
        report = {}
        sched_start = _scheduler()
        usage_start = resource.getrusage(resource.RUSAGE_SELF)
        if profile:
            self.row = defaultdict(lambda: [0, 0, 0])
        wall_start, cpu_start = perf_counter_ns(), thread_time_ns()
        try:
            yield report
        finally:
            wall, cpu = perf_counter_ns() - wall_start, thread_time_ns() - cpu_start
            phases, self.row = self.row, None
            usage_end = resource.getrusage(resource.RUSAGE_SELF)
            sched_end = _scheduler()
            report.update(wall_ns=wall, thread_cpu_ns=cpu,
                          off_cpu_ns=max(0, wall - cpu),
                          scheduler_runqueue_ns=(sched_end[1] - sched_start[1]
                              if sched_end is not None and sched_start is not None else None),
                          voluntary_switches=usage_end.ru_nvcsw - usage_start.ru_nvcsw,
                          involuntary_switches=usage_end.ru_nivcsw - usage_start.ru_nivcsw,
                          minor_faults=usage_end.ru_minflt - usage_start.ru_minflt,
                          major_faults=usage_end.ru_majflt - usage_start.ru_majflt)
            if phases is not None:
                if self.stack or self.gc_depth is not None:
                    raise RuntimeError('unbalanced Replay diagnostic sample')
                report['exclusive_phases'] = {name: dict(wall_ns=v[0], thread_cpu_ns=v[1], calls=v[2])
                                              for name, v in sorted(phases.items())}
                report['unattributed_wall_ns'] = wall - sum(v[0] for v in phases.values())
                report['unattributed_thread_cpu_ns'] = cpu - sum(v[1] for v in phases.values())


def _run_profile(runner, stage, work, pin, context):
    import json
    import os
    import sys
    from hashlib import sha256
    from pine_replay_checkpoint_codec import CheckpointError, check_cancelled
    import pine_replay_checkpoint_segments as segments
    from pine_replay_durable_acceptance import state_sha, targets
    from pine_replay_segment_acceptance import _additional_cohorts, _layout, _load_dataset
    from pine_replay_session import PineReplaySession

    settings = runner._settings(stage, work / 'replay-index')
    runner._independent_sequence(settings)  # entire frozen oracle inventory is independently pinned
    bars, script, symbol, timeframe, source_pin = _load_dataset(settings)
    first, second = (json.loads(p.read_bytes()) for p in (settings.oracle, settings.new_oracle))
    actions = [(t, first) for t in (*targets(len(bars)), *first['targets'][:settings.additional])]
    actions += [(t, second) for t in second['targets']]
    actions += [(t, item) for t, _, item in _additional_cohorts(
        settings.additional_oracle, first, pin=source_pin, length=len(bars), previous=second)]
    index = runner._owner_directory(settings.store)
    marker = json.loads(runner._local_bytes(index / '.stage28-private-binding.json', 16 << 10))
    if marker['deck_manifest_sha256'] != pin:
        raise ValueError('REPLAY_INDEX_OTHER_DECK')
    meta = marker['index']
    runner._budget(index, meta)
    native = runner._compile(stage / 'engine' / 'replay_lab' / 'native_tape.c', stage,
                             host_smoke=context['execution'] == 'linux_host_smoke_not_android')
    calls = 0
    def decode(raw, *, cancelled=None):
        nonlocal calls
        calls += 1
        return native.decode(raw if type(raw) is bytes else bytes(raw), CheckpointError,
                             None if cancelled is None else lambda: check_cancelled(cancelled))

    def no_write(*args, **kwargs):
        raise RuntimeError('REPLAY_DIAGNOSTIC_INDEX_WRITE_REJECTED')

    def snapshot():
        result = {}
        for entry in index.iterdir():
            info = entry.stat(follow_symlinks=False)
            result[entry.name] = (info.st_ino, info.st_size, info.st_mtime_ns)
        return result

    # Historical Linux slow cases, then preselected broad positions in all
    # independent cohorts. Intentional rerun of no complete acceptance suite.
    ordinals = (155, 156, 157, 158, 181, 187, 188, 223, 401, 870, 1250, 1740,
                2230, 2750, 3250, 3780, 4150)
    phases, rows, output = Phases(), [], sha256()
    before = snapshot()
    if not {'.lock', '.pack_format', '.seal', '.stage28-private-binding.json'} <= before.keys():
        raise ValueError('REPLAY_INDEX_MISSING_REQUIRED_MARKERS')
    store_cls = segments.ReplayCheckpointSegmentStore
    with patch.object(segments, 'decode_binary', decode), patch.object(store_cls, 'put', no_write), \
            patch.object(store_cls, '_write_atomic', no_write), _layout(index, len(bars), settings.mode) as store, \
            phases.probes():
        if tuple(sorted(store.candidates(meta['route'], len(bars)))) != runner.EXPECTED:
            raise ValueError('REPLAY_INDEX_ANCHORS_MISMATCH')
        for arm, profiled in enumerate((False, True, True, False), 1):
            session = PineReplaySession(bars, [script], symbol=symbol, timeframe=timeframe,
                                        max_checkpoints=0, checkpoint_store=store)
            if session._provenance_digest(None) != meta['route']:
                raise ValueError('REPLAY_INDEX_ROUTE_MISMATCH')
            arm_paths = {}
            for ordinal in ordinals:
                prior, prior_oracle = actions[ordinal - 2]
                target, oracle = actions[ordinal - 1]
                seeded = session.seek(prior)
                if state_sha(session, seeded, script.key, ledger=prior == len(bars)) != prior_oracle['expected'][str(prior)]:
                    raise ValueError('SEEK_DIAGNOSTIC_PREDECESSOR_PARITY_FAILED')
                calls_before = calls
                with phases.measure(profile=profiled) as row:
                    frame = session.seek(target)
                result = state_sha(session, frame, script.key, ledger=target == len(bars))
                if result != oracle['expected'][str(target)]:
                    raise ValueError('SEEK_DIAGNOSTIC_SAMPLE_PARITY_FAILED')
                tier, rejected = session.checkpoint_restore_status
                path = tier, frame.processed_bars, frame.checkpoint_cursor, calls - calls_before
                if rejected or tier == 'origin' or (tier == 'disk') != (calls > calls_before):
                    raise ValueError('SEEK_DIAGNOSTIC_ROUTE_OR_AUTH_FAILED')
                arm_paths[ordinal] = path
                if arm > 1 and baseline_paths[ordinal] != path:
                    raise ValueError('SEEK_DIAGNOSTIC_PATH_CHANGED')
                output.update(result.encode('ascii'))
                rows.append(dict(arm=arm, profiled=profiled, ordinal=ordinal, tier=tier,
                                 processed_bars=frame.processed_bars, plain_c_calls=calls-calls_before) | row)
            if arm == 1:
                baseline_paths = arm_paths
            print(f'Completed diagnostic arm {arm}/4 ({len(rows)}/{4 * len(ordinals)} verified moves).',
                  file=sys.stderr, flush=True)
    if snapshot() != before:
        raise ValueError('REPLAY_DIAGNOSTIC_INDEX_CHANGED')
    return {'matched': len(rows), 'selected_ordinals': ordinals, 'matched_projection_sha256': output.hexdigest(),
            'index_anchors': len(runner.EXPECTED), 'index_unchanged': True,
            'sample_design': 'ABBA; A=clock only, B=phase probes; predecessor recomputed outside timing; not full sequential acceptance',
            'rows': rows}


def main():
    import argparse
    from hashlib import sha256
    import importlib.util
    import os
    from pathlib import Path
    import re
    import stat
    import sys
    import tempfile
    from zoneinfo import ZoneInfo, reset_tzpath
    parser = argparse.ArgumentParser(description='Profile bounded Replay samples from your existing Stage28 index.')
    parser.add_argument('--work', type=Path, required=True)
    parser.add_argument('--linux-reference', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    os.umask(0o077)
    try:
        if not sys.flags.isolated:
            raise ValueError('RUN_WITH_PYTHON_ISOLATED_MODE')
        deck = Path.cwd()
        for name, expected in {
            'termux_private_replay.py': '5ff6affb6f73561b4955c20fb370193cd52c490e65e20aa7ed43f59fa6f41a15',
            'termux_native_tape.py': '7ab27f45381315628f724b0fb4fbe0e19a85c0b6ec561347f1ee88a744d040c3',
        }.items():
            p = deck / name
            with os.fdopen(os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as src:
                info = os.fstat(src.fileno())
                if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o022:
                    raise ValueError('USE_ORIGINAL_OWNER_ONLY_STAGE28_FINAL_DECK')
                if sha256(src.read(64 << 10)).hexdigest() != expected or info.st_size >= 64 << 10:
                    raise ValueError('USE_ORIGINAL_STAGE28_FINAL_LAUNCHERS')
        spec = importlib.util.spec_from_file_location('_stage28_runner', deck / 'termux_private_replay.py')
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        runner._load_runner_helper()
        deck = runner._owner_directory(deck)
        work = runner._owner_directory(args.work.expanduser())
        context = runner._android_info(args.linux_reference)
        if not args.linux_reference:
            home = Path.home().resolve(strict=True)
            if not deck.is_relative_to(home) or not work.is_relative_to(home):
                raise ValueError('USE_PRIVATE_TERMUX_HOME')
        pin = '4b65be894a5ec31dd880eeedce2e56cc599a738c10f89bf6d5d4bce995d9b05e'
        out = work / 'seek-profile-receipt.json'
        with runner._lock(work):
            if out.exists() or out.is_symlink():
                raise ValueError('DIAGNOSTIC_RECEIPT_ALREADY_EXISTS')
            print('Reusing your existing Stage28 index. No rebuild. Ctrl+C cancels.', flush=True)
            with tempfile.TemporaryDirectory(dir=work, prefix='.diagnostics-') as tmp:
                stage = Path(tmp)
                meta = runner._stage(deck, stage, pin)
                if meta['git_tree'] != '886dcfef16af76e3808e656e2e14a5ce671af5ef':
                    raise ValueError('UNEXPECTED_STAGE28_ENGINE_TREE')
                reset_tzpath([str(stage / 'engine' / '_tz')])
                ZoneInfo.clear_cache()
                sys.path.insert(0, str(stage / 'engine'))
                sys.dont_write_bytecode = True
                try:
                    data = _run_profile(runner, stage, work, pin, context)
                finally:
                    sys.path.pop(0)
            runner._publish(out, {'schema': 1, 'case': 'seek-profile', 'platform': context,
                                  'deck_manifest_sha256': pin, 'git_tree': meta['git_tree'],
                                  'peak_rss_kib': resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
                                  'not_release_or_device_attestation': True, 'result': data})
        print('Receipt ready:', out / out.name)
    except KeyboardInterrupt:
        parser.exit(130, 'CANCELLED: no diagnostic receipt written. Existing index and receipts unchanged.\n')
    except Exception as error:
        if args.linux_reference:
            raise
        code = str(error)
        parser.exit(2, (code if re.fullmatch(r'[A-Z_0-9]+', code) else 'REPLAY_DIAGNOSTIC_FAILED') + '\n')


if __name__ == '__main__':
    main()
