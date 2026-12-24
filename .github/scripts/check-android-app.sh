#!/usr/bin/env bash
# Checks that an APK is signed correctly, then installs and opens it on an
# emulated Android 11 phone. That is the oldest emulator that also runs the
# processor code of real phones.
set -euo pipefail

apk=$1
package=io.github.soumyadeepb1992.ferrydrop
image='system-images;android-30;google_apis;x86_64'
tools=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
manager=$ANDROID_HOME/cmdline-tools/latest/bin
adb=$ANDROID_HOME/platform-tools/adb

"$tools/apksigner" verify --verbose --print-certs --min-sdk-version 24 "$apk"
"$tools/aapt2" dump badging "$apk" |
  grep -E '^(package|minSdk|sdkVersion|targetSdk|native-code)'

# Lets this user run the emulator at full speed.
sudo chmod a+rw /dev/kvm
(yes || true) | "$manager/sdkmanager" --install emulator "$image" >/dev/null
echo no | "$manager/avdmanager" create avd --force --name phone \
  --package "$image" --device pixel
"$ANDROID_HOME/emulator/emulator" -avd phone -no-window -no-audio \
  -no-boot-anim -no-snapshot -gpu swiftshader_indirect >emulator.log 2>&1 &
emulator=$!
trap 'kill "$emulator"' EXIT

timeout 300 "$adb" wait-for-device
timeout 300 "$adb" shell \
  'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 1; done'

"$adb" install "$apk"
"$adb" logcat -c
"$adb" shell am start -W -n "$package/.MainActivity"
sleep 25

"$adb" logcat -d -s flutter:V AndroidRuntime:E DEBUG:F | tail -60 | tee app.log
"$adb" shell uiautomator dump /sdcard/screen.xml >/dev/null || true
echo 'On the screen:'
"$adb" shell cat /sdcard/screen.xml |
  grep -oE '(text|content-desc)="[^"]+"' || true

"$adb" shell pidof "$package" || { echo 'The app closed itself.'; exit 1; }
if grep -E 'FATAL EXCEPTION|E/flutter|E flutter' app.log; then
  echo 'The app reported an error.'
  exit 1
fi
