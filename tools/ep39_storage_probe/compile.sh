#!/usr/bin/env bash
# Compile three DEX files, never an application package.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="${1:?fresh output path}"
mkdir "$out"
out="$(cd "$out" && pwd)"
mkdir -p "$out"/{classes,old,next,host,worker}
sdk="${ANDROID_HOME:?}"
lib="${ANDROID_JAR:-$sdk/platforms/android-35/android.jar}"
d8="${D8_JAR:-$sdk/build-tools/35.0.0/lib/d8.jar}"
cd "$out"
fetch() {
  if [[ -n "${INPUT_DIR:-}" ]]; then cp "$INPUT_DIR/$1.jar" "$1.jar"
  else curl -fsS --retry 3 --max-time 90 --proto '=https' "https://repo.maven.apache.org/maven2/com/google/$2" -o "$1.jar"
  fi
  echo "$3  $1.jar" | sha256sum -c -
}
fetch old crypto/tink/tink-android/1.9.0/tink-android-1.9.0.jar d49bdd9ac249e09a717d51dfa36a54ff25f09ff90e0fbc309f53879e69cb7889
fetch next crypto/tink/tink-android/1.24.0/tink-android-1.24.0.jar 86ff5d879d4ac5e827ae3974c90fce1a25e7c2698538af833ed824efbfe4c06e
fetch gson code/gson/gson/2.13.2/gson-2.13.2.jar dd0ce1b55a3ed2080cb70f9c655850cda86c206862310009dcb5e5c95265a5e0
compiler=(java -m jdk.compiler/com.sun.tools.javac.Main -proc:none -encoding UTF-8 -source 17 -target 17)
"${compiler[@]}" -cp old.jar -d worker "$here/../../flutter_app/tool/engineering_preview/Ep39Storage.java"
"${compiler[@]}" -cp "$lib" -d classes "$here/Probe.java"
for side in old next; do
  java -cp "$d8" com.android.tools.r8.D8 --min-api 33 --lib "$lib" --output "$side" "$side.jar" gson.jar worker/*.class
  cp "$side/classes.dex" "$side.dex"
done
java -cp "$d8" com.android.tools.r8.D8 --min-api 33 --lib "$lib" --output host classes/com/tradelab/storageprobe/ep39/*.class
test -z "$(find . -name '*.apk' -print -quit)"
sha256sum host/classes.dex old.dex next.dex
