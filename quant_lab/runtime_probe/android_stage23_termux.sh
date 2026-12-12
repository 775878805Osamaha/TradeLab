#!/bin/sh
# Run from Termux; the Android application under test is not installed or modified.
set -eu
BASE=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
cd -- "$BASE"
PYTHONPATH="$BASE/host/quant_lab" PYTHONNOUSERSITE=1 exec python3 -m runtime_probe.android_stage23_termux "$@"
