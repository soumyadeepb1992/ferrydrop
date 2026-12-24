#!/usr/bin/env bash
# Checks that the APK for phones is signed correctly and installs on an emulated
# Android 11 phone. Then opens the same app built for the emulator's own
# processor, because the emulator cannot run all of the code for phones.
#
# Usage: check-android-app.sh <APK for phones> <APK for the emulator>
set -euo pipefail

apk=$1
emulator_apk=$2
package=app.ferrydrop.transfer
image='system-images;android-30;google_apis;x86_64'
tools=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
manager=$ANDROID_HOME/cmdline-tools/latest/bin
adb=$ANDROID_HOME/platform-tools/adb
# Otherwise the tools disagree about where virtual phones are.
export ANDROID_AVD_HOME=$HOME/.android/avd
mkdir -p "$ANDROID_AVD_HOME"

"$tools/apksigner" verify --verbose --print-certs --min-sdk-version 24 "$apk"
"$tools/aapt2" dump badging "$apk" |
  grep -E '^(package|minSdk|sdkVersion|targetSdk|native-code)'

# Lets this user run the emulator at full speed.
sudo chmod a+rw /dev/kvm
(yes || true) | "$manager/sdkmanager" --install emulator "$image" >/dev/null
echo no | "$manager/avdmanager" create avd --force --name phone \
  --package "$image" --device pixel
# The default needs more free space than GitHub's machines have left.
config=$ANDROID_AVD_HOME/phone.avd/config.ini
sed -i '/^disk.dataPartition.size/d' "$config"
echo 'disk.dataPartition.size=2G' >>"$config"
"$ANDROID_HOME/emulator/emulator" -avd phone -no-window -no-audio \
  -no-boot-anim -no-snapshot -gpu swiftshader_indirect >emulator.log 2>&1 &
emulator=$!
trap 'kill "$emulator" 2>/dev/null || true' EXIT

for _ in $(seq 150); do
  if ! kill -0 "$emulator" 2>/dev/null; then
    cat emulator.log
    echo 'The emulator stopped.'
    exit 1
  fi
  booted=$("$adb" shell getprop sys.boot_completed 2>/dev/null || true)
  [ "$booted" = 1 ] && break
  sleep 2
done
[ "$booted" = 1 ] || { cat emulator.log; echo 'The emulator did not start.'; exit 1; }

"$adb" install --abi arm64-v8a "$apk"
"$adb" uninstall "$package"
"$adb" install "$emulator_apk"
"$adb" logcat -c
"$adb" shell am start -W -n "$package/.MainActivity"
sleep 25

"$adb" logcat -d -s flutter:V AndroidRuntime:E DEBUG:F | tail -60 | tee app.log
"$adb" shell uiautomator dump /sdcard/screen.xml >/dev/null || true
echo 'On the screen:'
"$adb" shell cat /sdcard/screen.xml |
  grep -oE '(text|content-desc)="[^"]+"' || true

# Opens the QR scanner, which is a separate screen that Flutter does not test.
"$adb" shell pm grant "$package" android.permission.CAMERA
read -r x y < <("$adb" shell cat /sdcard/screen.xml |
  grep -oE 'content-desc="Scan a QR code"[^>]*bounds="[^"]+"' |
  grep -oE '[0-9]+' | tail -4 | xargs |
  awk '{ print int(($1 + $3) / 2), int(($2 + $4) / 2) }')
"$adb" shell input tap "$x" "$y"
sleep 8
"$adb" shell dumpsys activity activities |
  grep -E 'ResumedActivity.*CaptureActivity' ||
  { echo 'The QR scanner did not open.'; exit 1; }
"$adb" logcat -d -s flutter:V AndroidRuntime:E DEBUG:F >app.log

"$adb" shell pidof "$package" || { echo 'The app closed itself.'; exit 1; }
if grep -E 'FATAL EXCEPTION|Fatal signal|Unhandled Exception' app.log; then
  echo 'The app reported an error.'
  exit 1
fi
