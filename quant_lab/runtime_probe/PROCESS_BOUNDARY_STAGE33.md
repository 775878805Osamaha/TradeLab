# Forever: Linux-only process-boundary diagnostic

This is a prototype for existing owner-authorized offline diagnostics only. A
process boundary is useful for lifecycle and physical containment, **not** for
fitting Forever into the foreground logical allowance and **not** a security
sandbox. It does not create a Pine, FFI, Dart, application wire, or network
service, and neither application nor source strategy is changed.

## Policy and decision

| Dimension | Foreground | Diagnostic prototype |
|---|---|---|
| Pine logical cells | Existing 100,000 default | Existing 250,000 ceiling, for the same pinned, owner-approved historical diagnostic only |
| Admission | Existing application policy unchanged | Existing experimental Isolated Analysis profile: 1 worker per supervisor, 384 MiB worker RSS reservation plus 64 MiB checkpoint reservation, 1,800 CPU s and 3,600 wall s |
| Host memory | No change | Explicit operator capacity and foreground headroom required; live MemAvailable, optional configured cgroup hierarchy and thermal thresholds |
| Output | Existing application route unchanged | Only a small verified final receipt, not candles, draws, logs or intermediate state |
| Failure | Existing app cap still rejects | Cancel/fail/pressure/overrun/stale: kill/reap, discard partial result, release reservations. No fallback into the foreground. |

The stage 32 ownership audit observed 100,096 live cells at bar 7,275,
100,017 exclusively in FVG; this excludes fitting the pinned execution under
100,000 by merely changing storage representation or moving that graph behind
a process boundary. The observed peak was 185,017 cells / 53,502 references.
Historical reads from old SwingPivot and AnchorPivot records rule out generic
age-based pruning. Lack of a read over a finite suffix cannot establish
semantic deadness for a live slot. The existing app guard remains enabled and
individual aliases/entries keep their original semantics and accounting.

If application support for those workloads is approved later, use a
**separate, owner-approved isolated analysis policy**, with profiles chosen
by workload + target device rather than a Forever-specific foreground bypass.
Retain the current typed foreground refusal. Physical representation or
out-of-RAM storage can reduce pressure but does not remove logical cells.
A new route or budget requires approval after device validation; the
prototype is not that approval. Do not replace the logical criterion with RSS.

## Boundary

One trusted, pinned interpreter is started in its own session with an
exec-clean environment and inherited read-only directory handle. The fixed
case is either `historical` or `archived`. No script, executable, source path,
profile, or custom command is accepted from an app or Pine message. The
inherited handle only identifies the local fixture directory. Fixed leaf
names are opened without following symlinks, files must be regular and bounded,
and exact SHA-256 verification of the in-memory snapshot precedes parsing.
They remain separate acceptance tracks: the historical reference and the
archived native Replay witness do not qualify strict causal Replay.
The independent historical and archive gates check their pinned source and
native result, and the parent validates counts/digest, typed envelope,
generation, exit status and resources before releasing a final result into
the local publication slot. Private paths, fixture rows, errors containing
local rows, and intermediate outputs are not provided to the caller channel.

Cancellation and generation supersession are polled; invalidating the
generation fences publication under the same mutex. The result is ephemeral
and always tied to the current publication generation. If extending this to
persistent or UI results, include the generation at the consumer boundary as
well. Syscall and scheduling delays make wall/RSS intervention best-effort,
not an OS-enforced instant bound. CPU uses a kernel limit and final
`wait4` check; RSS checks live procfs RSS and post-exec VmHWM on completed
children, not inherited fork high-water. Hard process-size containment and
thermal guarantees need platform-specific controls. The kernel parent-death
signal protects the owned worker on supervisor death; the worker does not
launch subprocesses. Untrusted Pine code or fixtures are not supported here.
This is not cross-process capacity accounting: launch one diagnostic
supervisor (not parallel standalone CLIs). No device, GPU or temperature
claim follows from Linux.

## Offline validation

Only on a Linux diagnostic host with the original private inputs already
present in an owner-controlled folder. Example with explicitly configured
host capacity/headroom (not a device recommendation):

```bash
cd quant_lab
python -m runtime_probe.offline_analysis historical /path/to/owner-fixtures \
  --available-mib 1024 --foreground-headroom-mib 256
```

Use `archived` for the archived acceptance. Ctrl-C cancels and reaps; any
failure emits no verified receipt. Supply `--cgroup` per configured visible
ancestor and `--thermal-sensor PATH LIMIT` only for known Linux sensors.
An unavailable *requested* reading fails closed; no thermal readings are
claimed if none were configured.

Before Android approval: measure running/peak RSS and low-memory kill
behavior with a resident chart plus the diagnostic worker, CPU/wall budgets,
cancellation latency, foreground p95/p99 frame budget, and thermal
headroom/recovery under sustained and repeated load. Use an Android-owned
process lifecycle, a fresh Android memory/thermal observer, and separate
measurement of logical counts. An Android app integration build requires
explicit approval and has not been made.
