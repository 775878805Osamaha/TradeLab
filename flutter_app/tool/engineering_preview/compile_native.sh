#!/usr/bin/env bash
set -euo pipefail
ndk="$1"
prefix="$2"
out="$3"
repo="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$repo"
grep -Eq '^Pkg.Revision *= *27\.3\.13750724$' "$ndk/source.properties"
mkdir -p "$out"
tool="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
cc="$tool/aarch64-linux-android24-clang"
readelf="$tool/llvm-readelf"
py="$prefix/lib/libpython3.14.so"
flags=(-std=c11 -O2 -Wall -Wextra -Werror -fvisibility=hidden -Wl,-z,defs -Wl,-z,max-page-size=16384 -pthread -I"$prefix/include/python3.14")
"$cc" --version
"$cc" "${flags[@]}" -DTL_ENABLE_EMBEDDED_REPLAY=1 -shared -fPIC -Wl,-soname,libtradelab_pine.so \
   quant_lab/runtime_probe/native.c "$py" -o "$out/libtradelab_pine.so"
"$cc" "${flags[@]}" -shared -fPIC -Wl,-soname,libtl_replay_tape.so \
   quant_lab/replay_lab/native_tape.c "$py" -o "$out/libtl_replay_tape.so"
"$cc" "${flags[@]}" -shared -fPIC -Wl,-soname,libtl_checkpoint_bind.so \
   quant_lab/replay_lab/native_graph_bind.c "$py" -o "$out/libtl_checkpoint_bind.so"
if [[ "${4:-}" == --full-replay ]]; then
    "$cc" "${flags[@]}" -shared -fPIC -Wl,-soname,libtl_full_replay_jni.so \
       quant_lab/runtime_probe/full_replay_jni.c "$py" -o "$out/libtl_full_replay_jni.so"
fi
"$readelf" --dyn-syms --wide "$out/libtradelab_pine.so" | awk '/GLOBAL.*DEFAULT.*tl_/ {print $NF}' | sort > "$out/exports.txt"
diff -u <(printf '%s\n' tl_job_cancel tl_job_free tl_job_is_running tl_job_new tl_job_processed tl_job_run tl_replay_free tl_replay_new tl_replay_run tl_runtime_abi tl_runtime_init) "$out/exports.txt"
