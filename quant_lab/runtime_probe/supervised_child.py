"""Internal Linux trampoline. Limit per-worker CPU and file output before exec."""

import ctypes
import os
import resource
import signal
import sys


def main():
    # Linux clears a process's parent-death signal on fork. Install it in
    # the child before exec and close the race where the parent already died.
    # The executing worker is unprivileged and retains it across this exec.
    expected_parent = int(sys.argv[3])
    libc = ctypes.CDLL(None, use_errno=True)
    pr_set_pdeathsig = 1
    ulong = ctypes.c_ulong
    if libc.prctl(pr_set_pdeathsig, ulong(signal.SIGKILL), ulong(0), ulong(0), ulong(0)) != 0:
        raise OSError(ctypes.get_errno(), "cannot arm supervisor life binding")
    if os.getppid() != expected_parent:
        raise SystemExit(125)
    cpu = int(sys.argv[1])
    max_file = int(sys.argv[2])
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_CPU, (cpu + 1, cpu + 1))
    resource.setrlimit(resource.RLIMIT_FSIZE, (max_file, max_file))
    os.execv(sys.executable, [sys.executable, "-m", "runtime_probe.worker"])


if __name__ == "__main__":
    main()
