#!/usr/bin/env bash
# Isolated Java compilation and identity inspection only. Never invoke package tasks.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${RUNNER_TEMP:?}/guard-compile.XXXXXXXX")
cd "$work"
export PATH="$JAVA_HOME_17_X64/bin:$PATH"
fetch() {
  if ! curl -fsS --proto '=https' --retry 2 --max-time 90 "$1" -o "$2"; then
    [[ "$1" == https://repo.maven.apache.org/maven2/* ]] || return 1
    curl -fsS --proto '=https' --retry 2 --max-time 90 "https://maven-central.storage-download.googleapis.com/maven2/${1#https://repo.maven.apache.org/maven2/}" -o "$2"
  fi
  echo "$3  $2" | sha256sum -c -
}
version=1.0.0-95122026668d749d712dbdb069255e7385e5029f
fetch "https://storage.googleapis.com/download.flutter.io/io/flutter/flutter_embedding_profile/$version/flutter_embedding_profile-$version.jar" flutter.jar ebcc4cca64373efba4603f61d3fe2626aa5b5aa2b0154db9bd30a9acf3050f9f
fetch https://dl.google.com/dl/android/maven2/androidx/annotation/annotation-jvm/1.10.0/annotation-jvm-1.10.0.jar annotations.jar ddd072ddbb553178e205517ce777b2f05aa9e412982d9ecb4eedc74f1212f697
fetch https://dl.google.com/dl/android/maven2/androidx/security/security-crypto/1.1.0-alpha06/security-crypto-1.1.0-alpha06.aar security.aar 976111170b3f13d2f0f9457d9f9f579347143cb65c054265906d33c7618a4c2a
unzip -p security.aar classes.jar > security.jar
fetch https://pub.dev/api/archives/flutter_secure_storage-9.2.4.tar.gz plugin.tar.gz 9cad52d75ebc511adfae3d447d5d13da15a55a92c9410e50f67335b6d21d16ea
python3 "$here/ep39_guard.py" plugin.tar.gz guarded
mapfile -t sources < <(find guarded/android/src/main/java -type f -name '*.java' | sort)
test "${#sources[@]}" = 9
fetch https://repo.maven.apache.org/maven2/org/jetbrains/kotlin/kotlin-stdlib/2.4.20/kotlin-stdlib-2.4.20.jar kotlin.jar 2226de463d309d4a5500a481320b3dea515a6981dcae1def531fbc158884e25f
javac -Werror -proc:none -encoding UTF-8 -d classes -cp "$ANDROID_HOME/platforms/android-35/android.jar:flutter.jar:annotations.jar:security.jar:kotlin.jar" "${sources[@]}"
test -s 'classes/com/it_nomads/fluttersecurestorage/FlutterSecureStoragePlugin$MethodRunner.class'
test -s guarded/LICENSE
grep -F "com.google.crypto.tink:tink-android:1.24.0" guarded/android/build.gradle
test -z "$(find . -name '*.apk' -print -quit)"
echo 'PASS complete guarded Java plugin, 9 sources, profile Flutter embedding, no Android package.'
