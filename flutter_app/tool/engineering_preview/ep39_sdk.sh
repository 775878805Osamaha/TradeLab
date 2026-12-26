#!/usr/bin/env bash
# For ephemeral Ubuntu x64 Actions runners, before any Flutter or Gradle command.
set -euo pipefail
root="$(mktemp -d "${RUNNER_TEMP:?}/ep39-tools.XXXXXXXX")"
cd "$root"
download() {
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --retry 2 --max-time 420 "$1" -o "$2"
  echo "$3  $2" | sha256sum -c -
}
download 'https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_x64_linux_hotspot_17.0.21.1_2.tar.gz' jdk.tar.gz \
  0b0ac5eab6db6abaec68c9913bcddb31321e5da411c45073d520d9c125e6f7b4
download 'https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.3-stable.tar.xz' flutter.tar.xz \
  2e33e549e2dc61593bad95296ca55da2bae072c2d84e9c010d80a982037364ce
mkdir java
tar --no-same-owner --strip-components=1 -xzf jdk.tar.gz -C java
tar --no-same-owner -xJf flutter.tar.xz
test "$(git -C flutter rev-parse HEAD)" = 493b58a7f990b9f69491a0116208c713946ece77
test "$(cat flutter/bin/internal/engine.version)" = 95122026668d749d712dbdb069255e7385e5029f
grep -Fx 'JAVA_VERSION="17.0.21.1"' java/release
printf 'JAVA_HOME=%s/java\nFLUTTER_ROOT=%s/flutter\n' "$root" "$root" >> "$GITHUB_ENV"
printf '%s/java/bin\n%s/flutter/bin\n' "$root" "$root" >> "$GITHUB_PATH"
# Isolate the exact platform and verification tools from hosted SDK updates.
download https://dl.google.com/android/repository/platform-36_r02.zip platform.zip \
  37607369a28c5b640b3a7998868d45898ebcb777565a0e85f9acf36f29631d2e
download https://dl.google.com/android/repository/build-tools_r35_linux.zip tools.zip \
  bd3a4966912eb8b30ed0d00b0cda6b6543b949d5ffe00bea54c04c81e1561d88
mkdir -p sdk/platforms sdk/build-tools
unzip -q platform.zip -d sdk/platforms
unzip -q tools.zip -d sdk/build-tools
mv sdk/build-tools/android-15 sdk/build-tools/35.0.0
test -s sdk/platforms/android-36/android.jar
test -x sdk/build-tools/35.0.0/apksigner
printf 'TL_EP39_VERIFIER_SDK=%s/sdk\n' "$root" >> "$GITHUB_ENV"
