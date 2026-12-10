#!/usr/bin/env bash
# Run only on an explicitly authorized connected Android guest/test device.
# This uses a new temporary shell directory; it never installs an APK.
set -euo pipefail
if [[ $# != 5 && $# != 6 ]]; then
    echo "Usage: bash $0 ADB SERIAL CPYTHON_ANDROID_PREFIX STAGED_BUNDLE NEW_RESULT_DIRECTORY [REPEATS_1_TO_5]" >&2
    exit 2
fi
adb="$1"
serial="$2"
prefix="$(cd -- "$3" && pwd)"
bundle="$(cd -- "$4" && pwd)"
results="$5"
repeats="${6:-1}"
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
[[ "$repeats" =~ ^[1-5]$ && "$serial" =~ ^[A-Za-z0-9.:-]+$ && -d "$prefix/lib/python3.14" &&
   -f "$bundle/manifest.json" && ! -e "$results" ]] ||
    { echo 'Need matching test inputs and a new results directory.' >&2; exit 2; }
mkdir -p -- "$results"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
# Some older Android adbd versions cannot create symlinks. The pinned
# embeddable distribution uses intra-lib aliases, so copy their bytes.
# Reject escaping links and symlinked directories rather than following them.
python - "$prefix/lib" "$work/lib" <<'PY_PACKAGE'
import os
import pathlib
import shutil
import sys
source = pathlib.Path(sys.argv[1]).resolve(strict=True)
target = pathlib.Path(sys.argv[2])
for parent, dirs, files in os.walk(source):
    for d in dirs:
        if (pathlib.Path(parent) / d).is_symlink():
            raise ValueError("unsupported symlinked directory in CPython package")
    for f in files:
        path = pathlib.Path(parent) / f
        if not path.resolve(strict=True).is_relative_to(source) or not path.is_file():
            raise ValueError("CPython file link escapes its verified package")
shutil.copytree(source, target, symlinks=False)
PY_PACKAGE
function device() { "$adb" -s "$serial" "$@"; }
[[ "$(device get-state | tr -d '\r')" == 'device' ]] ||
    { echo 'Specified Android device is not online or authorized.' >&2; exit 2; }
sdk="$(device shell getprop ro.build.version.sdk | tr -d '\r')"
[[ "$sdk" =~ ^[0-9]+$ && "$sdk" -ge 24 ]] ||
    { echo 'The test requires Android API 24 or higher.' >&2; exit 2; }
abi="$(device shell getprop ro.product.cpu.abi | tr -d '\r')"
case "$abi" in
    x86_64|arm64-v8a) ;;
    *) echo "Unsupported device ABI: $abi" >&2; exit 2;;
esac
PYTHONPATH="$root" python - "$bundle" "$abi" "$work/lib/libpython3.14.so" <<'PY_VERIFY'
import pathlib
import sys
from runtime_probe.android_stage12_bundle import elf_abi, verify_bundle
bundle, abi, python = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
if elf_abi(python) != abi:
    raise ValueError("CPython archive does not match connected test ABI")
print(f"verified {verify_bundle(bundle, abi)} local manifest entries")
PY_VERIFY
remote="$(device shell mktemp -d /data/local/tmp/tradelab-pine.XXXXXXXX | tr -d '\r')"
[[ "$remote" =~ ^/data/local/tmp/tradelab-pine\.[A-Za-z0-9]+$ ]] ||
    { echo 'No safe remote scratch directory was created.' >&2; exit 2; }
trap 'rm -rf -- "$work"; device shell rmdir "$remote" >/dev/null 2>&1 || device shell rm -rf "$remote" >/dev/null 2>&1 || true' EXIT
printf 'android_api=%s\nprimary_abi=%s\n' "$sdk" "$abi" > "$results/guest.txt"
device shell 'echo "build_fingerprint=$(getprop ro.build.fingerprint)"; echo "qemu=$(getprop ro.kernel.qemu)"; echo "boot_completed=$(getprop sys.boot_completed)"' |
    tr -d '\r' >> "$results/guest.txt"
device shell mkdir "$remote/python"
device push "$work/lib" "$remote/python/" >&2
device push "$bundle/." "$remote/" >&2
# Host wall includes ADB dispatch and the guest process, not only compute.
# Trial one is a fresh process, but guest OS storage caches are not flushed.
TIMEFORMAT='%R'
printf 'trial	adb_guest_wall_seconds
' > "$results/wall.tsv"
for ((trial=1; trial<=repeats; trial++)); do
    out="$results/result-$trial.ndjson"
    { time device shell "set -e; cd '$remote'; chmod 700 ./tradelab_pine_smoke; \
        LD_LIBRARY_PATH='$remote:$remote/python/lib' ./tradelab_pine_smoke '$remote/python' '$remote/modules' \
        vectors/historical.json vectors/replay.json vectors/realtime.json -cancel -cancel-in-flight \
        vectors/cancel_inflight.json vectors/compile_error.json vectors/recovery.json" > "$out" 2> "$results/stderr-$trial.log"; } 2> "$results/time-$trial.txt"
    PYTHONPATH="$root" python -m runtime_probe.android_stage11_vectors \
        "$bundle/vectors" --actual "$out"
    printf '%s	%s
' "$trial" "$(cat "$results/time-$trial.txt")" >> "$results/wall.tsv"
done
device shell 'getprop sys.boot_completed' | tr -d '\r' > "$results/boot_completed_after.txt"
