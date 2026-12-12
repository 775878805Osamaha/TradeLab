#!/usr/bin/env bash
# Run only on an explicitly authorized connected Android guest/test device.
# This uses a new temporary shell directory; it never installs an APK.
set -euo pipefail
umask 077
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
host_python="${TL_HOST_PYTHON:-python3}"
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
[[ "$repeats" =~ ^[1-5]$ && "$serial" =~ ^[A-Za-z0-9.:-]+$ && -d "$prefix/lib/python3.14" &&
   -f "$bundle/manifest.json" && ! -e "$results" ]] ||
    { echo 'Need matching test inputs and a new results directory.' >&2; exit 2; }
staged_root="${TL_STAGED_ROOT:-}"
receipt_sha="${TL_PACKAGE_RECEIPT_SHA256:-}"
expected_page="${TL_EXPECTED_ANDROID_PAGE_SIZE:-}"
if [[ -n "$staged_root" || -n "$receipt_sha" || -n "$expected_page" ]]; then
    [[ -n "$staged_root" && "$receipt_sha" =~ ^[0-9a-f]{64}$ &&
       "$expected_page" =~ ^(4096|16384)$ ]] || {
        echo 'Audited mode requires an independent receipt SHA-256 and expected device page size.' >&2
        exit 2
    }
    staged_root="$(cd -- "$staged_root" && pwd)"
    [[ "$prefix" == "$staged_root/python" && "$bundle" == "$staged_root/probe" ]] || {
        echo 'Audited mode must use the receipt-bound Python and probe paths.' >&2
        exit 2
    }
fi
mkdir -p -- "$results"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
# Some older Android adbd versions cannot create symlinks. The pinned
# embeddable distribution uses intra-lib aliases, so copy their bytes.
# Reject escaping links and symlinked directories rather than following them.
lib="$prefix/lib"
if [[ -z "$staged_root" ]]; then
lib="$work/lib"
"$host_python" - "$prefix/lib" "$lib" <<'PY_PACKAGE'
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
fi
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
if [[ -n "$staged_root" ]]; then
    # Android 7 shell lacks getconf. The first KernelPageSize is for the
    # shell's executable mapping (regular ELF pages, not anonymous huge pages).
    page_size="$(device shell 'getconf PAGE_SIZE 2>/dev/null || getconf PAGESIZE 2>/dev/null ||
      while read -r key kib unit; do
        if [ "$key" = "KernelPageSize:" ] && [ "$unit" = "kB" ]; then
          case "$kib" in 4|16) echo $((kib * 1024)); exit 0;; *) exit 1;; esac
        fi
      done < /proc/self/smaps' | tr -d '\r')"
    [[ "$page_size" == "$expected_page" ]] || {
        echo "Observed Android page size '$page_size'; expected $expected_page." >&2
        exit 2
    }
    PYTHONPATH="$root" "$host_python" -m runtime_probe.android_stage16_verify \
        "$staged_root" "$receipt_sha" "$abi" > "$results/device_sha256.txt"
fi
PYTHONPATH="$root" "$host_python" - "$bundle" "$abi" "$lib/libpython3.14.so" <<'PY_VERIFY'
import pathlib
import sys
from runtime_probe.android_stage12_bundle import elf_abi, verify_bundle
bundle, abi, python = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
if elf_abi(python) != abi:
    raise ValueError("CPython archive does not match connected test ABI")
print(f"verified {verify_bundle(bundle, abi)} local manifest entries")
PY_VERIFY
function assert_boot_binding() {
if [[ -n "${TL_EXPECTED_BOOT_BINDING:-}" ]]; then
    boot_fingerprint="$(device shell getprop ro.build.fingerprint | tr -d '\r')"
    boot_uuid="$(device shell 'cat /proc/sys/kernel/random/boot_id' | tr -d '\r')"
    observed_binding="$(printf '%s\n%s' "$boot_fingerprint" "$boot_uuid" | "$host_python" -c         'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')"
    [[ "$observed_binding" == "$TL_EXPECTED_BOOT_BINDING" ]] || {
        echo 'Android target changed between preflight and deployment; no files pushed.' >&2
        exit 2
    }
fi
}
assert_boot_binding
if [[ -n "${TL_PRIVATE_DECK:-}" || -n "${TL_PRIVATE_DECK_SHA256:-}" ]]; then
    [[ -n "${TL_PRIVATE_DECK:-}" && "${TL_PRIVATE_DECK_SHA256:-}" =~ ^[0-9a-f]{64}$ &&
        -n "${TL_EXPECTED_BOOT_BINDING:-}" && "$abi" == arm64-v8a ]] ||
        { echo 'Private phase 2 requires the official receipt-bound local ARM64 run.' >&2; exit 2; }
    PYTHONPATH="$root" "$host_python" -m runtime_probe.android_stage21_private usb --adb "$adb" --serial "$serial"
    PYTHONPATH="$root" "$host_python" -m runtime_probe.android_stage21_private device-copy \
      --deck "$TL_PRIVATE_DECK" --pin "$TL_PRIVATE_DECK_SHA256" --out "$work/private" > "$work/private-checksums.txt"
fi
remote="$(device shell mktemp -d /data/local/tmp/tradelab-pine.XXXXXXXX | tr -d '\r')"
[[ "$remote" =~ ^/data/local/tmp/tradelab-pine\.[A-Za-z0-9]+$ ]] ||
    { echo 'No safe remote scratch directory was created.' >&2; exit 2; }
trap 'rm -rf -- "$work"; device shell rmdir "$remote" >/dev/null 2>&1 || device shell rm -rf "$remote" >/dev/null 2>&1 || true' EXIT
printf 'android_api=%s\nprimary_abi=%s\n' "$sdk" "$abi" > "$results/guest.txt"
device shell 'echo "build_fingerprint=$(getprop ro.build.fingerprint)"; echo "qemu=$(getprop ro.kernel.qemu)"; echo "boot_completed=$(getprop sys.boot_completed)"' |
    tr -d '\r' >> "$results/guest.txt"
device shell mkdir "$remote/python"
device push "$lib" "$remote/python/" >&2
device push "$bundle/." "$remote/" >&2
if [[ -n "$staged_root" ]]; then
    printf 'page_size_bytes=%s\npackage_receipt_sha256=%s\n' "$page_size" "$receipt_sha" >> "$results/guest.txt"
    # Round-trip the transferred payload: old Android shell images do not
    # consistently offer sha256sum, whereas ADB pull works without root/install.
    if device shell "command -v tar >/dev/null 2>&1 || /system/bin/toybox tar --help >/dev/null 2>&1"; then
        device exec-out "set -e; cd '$remote'; if command -v tar >/dev/null 2>&1; then tar -cf - .; else /system/bin/toybox tar -cf - .; fi" |
            PYTHONPATH="$root" "$host_python" -m runtime_probe.android_stage16_verify \
                --round-trip-tar - "$results/device_sha256.txt" > "$results/device_checksum.log"
    else
        mkdir -- "$work/guest"
        device pull "$remote/." "$work/guest" >&2
        PYTHONPATH="$root" "$host_python" -m runtime_probe.android_stage16_verify \
            --round-trip "$work/guest" "$results/device_sha256.txt" > "$results/device_checksum.log"
        rm -rf -- "$work/guest"
    fi
fi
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
    PYTHONPATH="$root" "$host_python" -m runtime_probe.android_stage11_vectors \
        "$bundle/vectors" --actual "$out"
    printf '%s	%s
' "$trial" "$(cat "$results/time-$trial.txt")" >> "$results/wall.tsv"
done
if [[ -n "${TL_PRIVATE_DECK:-}" ]]; then
    # Phase 1 (synthetic) matched before touching any private frame on the device.
    PYTHONPATH="$root" "$host_python" -m runtime_probe.android_stage21_private usb --adb "$adb" --serial "$serial"
    assert_boot_binding
    device shell mkdir -m 700 "$remote/private"
    device push "$work/private/." "$remote/private/" >&2
    private_args=""
    while read -r digest name; do
        [[ "$digest" =~ ^[0-9a-f]{64}$ && "$name" =~ ^case-[1-6]\.json$ ]] || exit 2
        private_args+=" $name"
    done < "$work/private-checksums.txt"
    [[ -n "$private_args" ]] || exit 2
    device exec-out "cd '$remote/private' && sha256sum$private_args" > "$work/private-observed.txt"
    cmp "$work/private-checksums.txt" "$work/private-observed.txt"
    private_cli_args=""
    for name in $private_args; do private_cli_args+=" private/$name"; done
    (ulimit -f 128; device shell -T "set -e; cd '$remote'; LD_LIBRARY_PATH='$remote:$remote/python/lib' ./tradelab_pine_smoke '$remote/python' '$remote/modules'$private_cli_args" \
        > "$results/private-summary.ndjson" 2> "$results/private-stderr.log")
    device shell rm -r "$remote/private"
fi
device shell 'getprop sys.boot_completed' | tr -d '\r' > "$results/boot_completed_after.txt"
