#!/usr/bin/env bash
# Compile and inspect source only. Requires official API 33 android.jar,
# Flutter's ARM64 engine jar, AndroidX lifecycle-common.jar, kotlinc, and
# the existing pinned NDK/CPython prefix.
set -euo pipefail
if [[ $# != 7 ]]; then
    echo 'usage: verify_android_research_jni.sh NDK CPYTHON_PREFIX API33_JAR FLUTTER_JAR ANDROIDX_LIFECYCLE_JAR KOTLINC OUTPUT_DIR' >&2
    exit 2
fi
ndk="$(realpath "$1")"
prefix="$(realpath "$2")"
android="$(realpath "$3")"
flutter="$(realpath "$4")"
lifecycle="$(realpath "$5")"
kotlinc="$(realpath "$6")"
mkdir -p "$7"
out="$(realpath "$7")"
source="$(cd "$(dirname "$0")" && pwd)"
bash "$source/compile_native.sh" "$ndk" "$prefix" "$out/native" --full-replay
"$kotlinc" -classpath "$android:$flutter:$lifecycle" -d "$out/transport.jar" \
    "$source/MainActivity.kt" "$source/PreviewHistoryAdmission.java" \
    "$source/PreviewFullReplayService.kt" "$source/PreviewFullReplayTransport.kt" \
    "$source/PreviewReplayDirectory.kt"
unzip -Z1 "$out/transport.jar" >"$out/host-kotlin-classes.txt"
grep -Fx 'com/example/tradelab_flutter/MainActivity.class' "$out/host-kotlin-classes.txt"
grep -Fx 'com/example/tradelab_flutter/PreviewQuantResearchService.class' "$out/host-kotlin-classes.txt"
"$kotlinc" "$source/PreviewReplayDirectory.kt" "$source/host_test/"*.kt \
    -include-runtime -d "$out/directories.jar"
java -jar "$out/directories.jar"
readelf="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf"
jni="$out/native/libtl_full_replay_jni.so"
"$readelf" -h -n -lW -d --dyn-syms --wide "$jni" >"$out/android-jni-elf.txt"
grep -Eq 'Machine:[[:space:]]+AArch64' "$out/android-jni-elf.txt"
prefix='Java_com_example_tradelab_1flutter_PreviewFullReplayService_'
for name in bootstrapFixedSynthetic bootstrapResearch runFixedSynthetic; do
    grep -x "$prefix$name" < <(awk '/GLOBAL[[:space:]]+DEFAULT/ {print $NF}' "$out/android-jni-elf.txt")
done
echo 'PASS Android API 33 compile-time Kotlin transport and ARM64 JNI (not a device/Binder runtime test)'
