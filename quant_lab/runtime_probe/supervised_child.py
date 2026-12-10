"""Internal Linux trampoline. Limit per-worker CPU and file output before exec."""

import os
import resource
import sys


def main():
    cpu = int(sys.argv[1])
    max_file = int(sys.argv[2])
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_CPU, (cpu + 1, cpu + 1))
    resource.setrlimit(resource.RLIMIT_FSIZE, (max_file, max_file))
    os.execv(sys.executable, [sys.executable, "-m", "runtime_probe.worker"])


if __name__ == "__main__":
    main()
