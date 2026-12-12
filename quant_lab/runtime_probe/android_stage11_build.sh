#!/usr/bin/env bash
# Local 64-bit native compile/link check; never builds an Android APK.
set -euo pipefail
if [[ $# != 3 && $# != 4 ]]; then
  echo "Usage: bash $0 NDK_R27D_ROOT CPYTHON_ANDROID_PREFIX OUTPUT_DIRECTORY [arm64-v8a|x86_64]" >&2
  exit 2
fi
src="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ndk="$(cd -- "$1" && pwd)"
prefix="$(cd -- "$2" && pwd)"
mkdir -p -- "$3"
out="$(cd -- "$3" && pwd)"
tool="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
abi="${4:-arm64-v8a}"
case "$abi" in
  arm64-v8a) target=aarch64-linux-android24;;
  x86_64) target=x86_64-linux-android24;;
  *) echo "Unsupported ABI: $abi" >&2; exit 2;;
esac
cc="$tool/$target-clang"
readelf="$tool/llvm-readelf"
py="$prefix/lib/libpython3.14.so"
[[ -x "$cc" && -x "$readelf" && -f "$py" &&
   -f "$prefix/include/python3.14/Python.h" ]] ||
   { echo "Missing Android compiler, Python headers, or Android libpython." >&2; exit 2; }
grep -Eq '^Pkg.Revision *= *27\.3\.13750724$' "$ndk/source.properties" ||
   { echo "Expected NDK r27d (27.3.13750724)." >&2; exit 2; }
echo 'Android inputs:'
"$cc" --version
"$readelf" --file-header --notes "$py"
# ELF link must resolve every Python C-API reference against the actual supplied
# Android libpython. No stubs, host headers, host shared libraries, or RPATH.
flags=(-std=c11 -O2 -Wall -Wextra -Werror -fvisibility=hidden
       -Wl,-z,defs -Wl,-z,max-page-size=16384 -pthread)
"$cc" "${flags[@]}" -shared -fPIC -Wl,-soname,libtradelab_pine.so \
    "-I$prefix/include/python3.14" "$src/native.c" "$py" \
    -o "$out/libtradelab_pine.so"
"$cc" "${flags[@]}" "$src/android_stage11_smoke.c" \
    "-L$out" -ltradelab_pine "-Wl,-rpath-link,$prefix/lib" \
    -o "$out/tradelab_pine_smoke"
python3 "$src/android_stage11_gate.py" --readelf "$readelf" --abi "$abi" \
    --python "$py" --bridge "$out/libtradelab_pine.so" --smoke "$out/tradelab_pine_smoke"
