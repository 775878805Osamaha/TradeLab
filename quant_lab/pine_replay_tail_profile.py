"""Optional, coarse phase clocks for private Replay diagnostics, not acceptance."""
from collections import defaultdict
from contextlib import ExitStack, contextmanager
from functools import wraps
import gc
from time import perf_counter_ns, thread_time_ns
from unittest.mock import patch


def _runqueue_ns():
    try:
        with open("/proc/thread-self/schedstat", encoding="ascii") as source:
            _, waiting, slices = map(int, source.read(256).split())
        return waiting if slices else None
    except (OSError, ValueError):
        return None


class TailProbe:
    """Exclusive phase clocks on one dedicated Replay thread, including GC."""
    def __init__(self):
        self.row = None
        self.stack = []
        self.gc_mark = None

    def _begin(self):
        mark = [perf_counter_ns(), thread_time_ns(), 0, 0]
        self.stack.append(mark)
        return mark

    def _finish(self, name, mark):
        wall, cpu = perf_counter_ns() - mark[0], thread_time_ns() - mark[1]
        if self.stack.pop() is not mark:
            raise RuntimeError("REPLAY_TAIL_PHASE_UNBALANCED")
        if self.stack:
            parent = self.stack[-1]
            parent[2] += wall
            parent[3] += cpu
        record = self.row[name]
        record[0] += wall - mark[2]
        record[1] += cpu - mark[3]
        record[2] += 1

    def _collection(self, phase, info):
        if self.row is None:
            return
        if phase == "start":
            self.gc_mark = self._begin()
        elif self.gc_mark is not None:
            mark, self.gc_mark = self.gc_mark, None
            self._finish(f"gc_gen_{info['generation']}", mark)

    def _wrap(self, owner, attr, name):
        original = getattr(owner, attr)

        @wraps(original)
        def timed(*args, **kwargs):
            if self.row is None:
                return original(*args, **kwargs)
            mark = self._begin()
            try:
                return original(*args, **kwargs)
            finally:
                self._finish(name, mark)
        return patch.object(owner, attr, timed)

    @contextmanager
    def install(self, *, cold=False):
        import pine_replay_checkpoint as checkpoint
        import pine_replay_checkpoint_segments as segments
        import pine_replay_checkpoint_codec as codec
        import pine_replay_session as replay
        import pine_runtime as runtime
        PineRuntime = runtime.PineRuntime

        with ExitStack() as cleanup:
            targets = (
                (segments.ReplayCheckpointSegmentStore, "get", "authenticated_read_and_decode"),
                (segments, "decode_binary", "binary_decode"),
                (checkpoint, "decode_graph", "graph_reconstruction"),
                (checkpoint, "_apply", "apply_runtime_state"),
                (PineRuntime, "step", "execution_and_runtime_output"),
                (replay, "deepcopy", "replay_deepcopy" if cold else "final_frame_copy"),
            )
            if cold:
                targets += (
                    (replay, "compile_pine", "compile_pine"),
                    (replay, "_fork_engine", "fork_state"),
                    (replay.PineReplaySession, "_new_engines", "initialize_engines"),
                    (replay.PineReplaySession, "_best", "resolve_replay_start"),
                    (replay.PineReplaySession, "_checkpoint", "checkpoint_guard"),
                    (runtime, "deepcopy", "runtime_deepcopy"),
                    (runtime, "indexed_object_graph", "graph_validation"),
                    (runtime, "object_ids", "graph_validation"),
                    (runtime, "snapshot_ta", "ta_snapshot"),
                    (runtime, "snapshot_broker_for_bar", "broker_transaction_copy"),
                    (runtime.PineBroker, "snapshot", "broker_report_snapshot"),
                    (runtime.PineBroker, "on_bar_close", "broker_close"),
                )
            if codec._native_bind_prevalidated is not None:
                targets += ((codec, "_native_bind_prevalidated", "native_graph_binding"),)
            for owner, attr, phase in targets:
                cleanup.enter_context(self._wrap(owner, attr, phase))
            callback = self._collection
            gc.callbacks.append(callback)
            cleanup.callback(gc.callbacks.remove, callback)
            yield self

    @contextmanager
    def measure(self):
        if self.row is not None:
            raise RuntimeError("REPLAY_TAIL_MEASURE_NESTED")
        waiting0 = _runqueue_ns()
        report = {}
        self.row = defaultdict(lambda: [0, 0, 0])
        wall0, cpu0 = perf_counter_ns(), thread_time_ns()
        try:
            yield report
        finally:
            wall, cpu = perf_counter_ns() - wall0, thread_time_ns() - cpu0
            rows, self.row = self.row, None
            waiting1 = _runqueue_ns()
            report.update(thread_cpu_ns=cpu, wall_ns=wall, off_cpu_ns=max(0, wall - cpu),
                          scheduler_runqueue_ns=(waiting1 - waiting0 if waiting0 is not None
                              and waiting1 is not None and waiting1 >= waiting0 else None),
                          phases={k: {"wall_ns": v[0], "thread_cpu_ns": v[1], "calls": v[2]}
                                  for k, v in sorted(rows.items())},
                          unassigned_wall_ns=wall - sum(v[0] for v in rows.values()))
