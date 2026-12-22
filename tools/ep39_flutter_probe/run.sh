#!/usr/bin/env bash
set -euo pipefail
src="$GITHUB_WORKSPACE/tools/ep39_flutter_probe"
root="$RUNNER_TEMP/probe"
app=com.tradelab.storageprobe.flutter
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$ANDROID_HOME/build-tools/35.0.0:$PATH"
export ANDROID_USER_HOME="$RUNNER_TEMP/flutter-android"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
mkdir -p "$ANDROID_AVD_HOME"
flutter create --platforms=android --android-language java --org com.tradelab.storageprobe --project-name probe --no-pub "$root"
cd "$root"
cat > pubspec.yaml <<'SPEC'
name: probe
environment:
  sdk: '>=3.8.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  flutter_secure_storage: 9.2.4
flutter:
  uses-material-design: true
SPEC
cp "$src/main.dart" lib/main.dart
cp -R "$src/lib/." lib/
flutter pub get
curl -fsS --retry 3 https://pub.dev/api/archives/flutter_secure_storage-9.2.4.tar.gz -o "$RUNNER_TEMP/plugin.tar.gz"
python "$GITHUB_WORKSPACE/tools/ep39_storage_probe/ep39_guard.py" "$RUNNER_TEMP/plugin.tar.gz" "$root/guarded-storage"
# Disposable emulator only. Trigger on a real modification of a partial XML
# while Android still holds its backup. Never stage this hook in the product.
python - <<'PY'
from pathlib import Path
p, = Path("guarded-storage/android/src/main/java").rglob("FlutterSecureStorage.java")
v = p.read_text()
marker = "        persist(editor);"
assert v.count(marker) == 3
hook = '''
        if (key.endsWith("synthetic-interruption") &&
            "com.tradelab.storageprobe.flutter".equals(applicationContext.getPackageName())) {
            java.io.File dir = new java.io.File(applicationContext.getApplicationInfo().dataDir, "shared_prefs");
            java.io.File active = new java.io.File(dir, "FlutterSecureStorage.xml");
            java.io.File backup = new java.io.File(dir, "FlutterSecureStorage.xml.bak");
            android.os.FileObserver observer = new android.os.FileObserver(dir, android.os.FileObserver.MODIFY) {
                public void onEvent(int event, String path) {
                    if (!active.getName().equals(path)) return;
                    long count = active.length();
                    if (backup.length() > 0 && count > 0 && count < 1048576) {
                        android.util.Log.i("flutter","TLFlutter MID_WRITE bytes=" + count);
                        android.os.Process.killProcess(android.os.Process.myPid());
                    }
                }
            };
            observer.startWatching();
            persist(editor);
            observer.stopWatching();
            throw new IllegalStateException("missed partial write");
        }
'''
p.write_text(v.replace(marker, hook + marker, 1))
PY
cd android
echo 'project(":flutter_secure_storage").projectDir = file("../guarded-storage/android")' >> settings.gradle.kts
sed -i "s/com.tradelab.storageprobe.probe/$app/g" app/build.gradle.kts
grep -F "applicationId = \"$app\"" app/build.gradle.kts
cat >> app/build.gradle.kts <<'GRADLE'

dependencies { add("implementation","com.google.crypto.tink:tink-android:1.24.0") }
check(project(":flutter_secure_storage").projectDir.canonicalFile == rootProject.file("../guarded-storage/android").canonicalFile)
GRADLE
sed -i 's/<application/<application android:allowBackup="false" android:usesCleartextTraffic="false"/' app/src/main/AndroidManifest.xml
printf '<manifest xmlns:android="http://schemas.android.com/apk/res/android"/>\n' > app/src/debug/AndroidManifest.xml
dest=$(find app/src/main -name MainActivity.java)
test -f "$dest"
cp "$src/MainActivity.java" "$dest"
echo 'org.gradle.workers.max=2' >> gradle.properties
cd "$root"
for attempt in 1 2 3; do
  if flutter build apk --debug --target-platform android-x64 --no-pub 2>&1 | tee "$RUNNER_TEMP/build.log"; then break; fi
  [[ $attempt -lt 3 ]] && grep -q '429' "$RUNNER_TEMP/build.log" || exit 1
  sleep 25
done
apk="$root/build/app/outputs/flutter-apk/app-debug.apk"
aapt dump badging "$apk" > "$RUNNER_TEMP/info"
grep -F "package: name='$app'" "$RUNNER_TEMP/info"
if grep -q 'android.permission.INTERNET' "$RUNNER_TEMP/info"; then exit 1; fi
apksigner verify --print-certs "$apk" > "$RUNNER_TEMP/certs"
grep -F 'CN=Android Debug' "$RUNNER_TEMP/certs"
test -c /dev/kvm
if ! test -w /dev/kvm; then sudo setfacl -m "u:$(id -un):rw" /dev/kvm; fi
image='system-images;android-33;google_apis;x86_64'
timeout 300 sdkmanager "$image" 'emulator' > "$RUNNER_TEMP/sdk-manager.log"
printf 'no\n' | avdmanager create avd -n flutterprobe -k "$image" -p "$ANDROID_AVD_HOME/flutterprobe.avd"
adb start-server
nohup emulator -avd flutterprobe -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader -memory 3072 -cores 2 > "$RUNNER_TEMP/emulator.log" 2>&1 </dev/null &
emu=$!
trap 'kill "$emu" || true' EXIT
timeout -k 10 360 bash -c 'until [[ "$(timeout 8 adb -e shell getprop sys.boot_completed 2>/dev/null | tr -d "\r")" == 1 ]]; do sleep 3; done'
adb -e shell getprop ro.build.fingerprint
if adb -e shell pm list packages | grep -F 'com.tradelab.'; then exit 1; fi
adb -e shell wm size 1080x1920
adb -e shell wm dismiss-keyguard
adb -e install "$apk"
wait_phase() {
  for i in {1..65}; do
    log=$(adb -e logcat --pid="$pid" -d -s flutter:I)
    if grep -F "TLFlutter $1" <<< "$log"; then return; fi
    if grep -F 'TLFlutter FAIL' <<< "$log"; then exit 1; fi
    sleep 1
  done
  adb -e logcat --pid="$pid" -d -s AndroidRuntime:E flutter:E | tail -24
  exit 1
}
for phase in MID_WRITE RECOVERED RESTARTED; do
  adb -e shell am start -W -n "$app/.MainActivity"
  pid=$(adb -e shell pidof "$app" | tr -d '\r')
  [[ "$pid" =~ ^[0-9]+$ ]]
  echo "$pid" >> "$RUNNER_TEMP/probe-pids"
  wait_phase READY
  sleep 2
  adb -e shell input tap 540 960
  wait_phase "$phase"
  if [[ "$phase" == MID_WRITE ]]; then
    sleep 1
    test -z "$(adb -e shell pidof "$app" || true)"
    for suffix in .xml .xml.bak; do
      bytes=$(adb -e shell run-as "$app" stat -c %s "shared_prefs/FlutterSecureStorage$suffix" | tr -d '\r')
      echo "Interrupted $suffix $bytes"
      [[ "$bytes" =~ ^[0-9]+$ && "$bytes" -gt 0 && "$bytes" -lt 1048576 ]]
    done
  else
    sleep 2
  fi
  adb -e shell am force-stop "$app"
  test -z "$(adb -e shell pidof "$app" || true)"
done
test "$(sort -u "$RUNNER_TEMP/probe-pids" | wc -l)" = 3
cat "$RUNNER_TEMP/probe-pids"
