#!/bin/sh
# Linux and macOS; no additional application is installed on the phone.
set -eu
BASE=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
cd -- "$BASE"
PYTHONPATH="$BASE/host/quant_lab" PYTHONNOUSERSITE=1 exec python3 -m runtime_probe.android_stage22_usb "$@"
