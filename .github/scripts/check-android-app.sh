#!/usr/bin/env bash
# Checks that the APK for phones is signed correctly and installs on an emulated
# Android 11 phone. Then installs what Google Play would make for that phone from
# the app bundle, because the emulator cannot run all of the code in the APK. There
# it opens the QR scanner, receives a file and opens that file. Then it plays the
# new phone in a move, and the old one.
#
# Usage: check-android-app.sh <APK> <app bundle for Google Play>
set -euo pipefail

apk=$1
bundle=$2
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
  grep -E '^(package|minSdk|sdkVersion|targetSdk|native-code|uses-permission)'

curl -sSfL -o bundletool.jar \
  https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar
echo 'a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29  bundletool.jar' |
  sha256sum --check
java -jar bundletool.jar validate --bundle "$bundle" >/dev/null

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
clean_up() {
  if [ "$1" != 0 ]; then
    echo 'Failed. The last messages of the phone:'
    "$adb" logcat -d -s flutter:V AndroidRuntime:E DEBUG:F ActivityManager:W | tail -60
    "$adb" shell pidof "$package" || echo 'The app is closed.'
  fi
  kill "$emulator" 2>/dev/null || true
}
trap 'clean_up $?' EXIT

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
# Signed with a key for this check only, as Google Play signs with its own.
keytool -genkeypair -keystore check.p12 -storepass android -alias check \
  -keyalg RSA -dname CN=check
java -jar bundletool.jar build-apks --bundle "$bundle" --output app.apks \
  --connected-device --adb "$adb" \
  --ks check.p12 --ks-pass pass:android --ks-key-alias check
java -jar bundletool.jar install-apks --apks app.apks --adb "$adb"
"$adb" logcat -c
"$adb" shell am start -W -n "$package/.MainActivity"
sleep 25

"$adb" logcat -d -s flutter:V AndroidRuntime:E DEBUG:F | tail -60 | tee app.log
"$adb" shell uiautomator dump /sdcard/screen.xml >/dev/null || true
echo 'On the screen:'
"$adb" shell cat /sdcard/screen.xml |
  grep -oE '(text|content-desc)="[^"]+"' || true

read_screen() {
  "$adb" shell uiautomator dump /sdcard/screen.xml >/dev/null || true
  "$adb" shell cat /sdcard/screen.xml
}

scroll() {
  "$adb" shell input swipe 500 1400 500 900 400
  sleep 1
}

# Waits until something with this label is on the screen, then taps it.
tap() {
  local bounds=''
  for attempt in $(seq 15); do
    [ "$attempt" -gt 8 ] && scroll
    # A label can continue after a line break, written as "&#10;".
    bounds=$(read_screen |
      grep -oiE "(content-desc|text)=\"$1[\"&][^>]*bounds=\"[^\"]+\"" |
      grep -oE 'bounds="[^"]+"' | head -1 | grep -oE '[0-9]+' | xargs || true)
    [ -n "$bounds" ] && break
    sleep 1
  done
  [ -n "$bounds" ] || { read_screen; echo "Not on the screen: $1"; exit 1; }
  # shellcheck disable=SC2086
  set -- $bounds
  "$adb" shell input tap $((($1 + $3) / 2)) $((($2 + $4) / 2))
}

# Opens the QR scanner, which is a separate screen that Flutter does not test.
"$adb" shell pm grant "$package" android.permission.CAMERA
tap 'Scan a QR code'
sleep 8
"$adb" shell dumpsys activity activities |
  grep -E 'ResumedActivity.*CaptureActivity' ||
  { echo 'The QR scanner did not open.'; exit 1; }
"$adb" shell input keyevent KEYCODE_BACK

# Receives a file, with curl as the browser, and opens it in another app.
tap Receive
tap 'Receive from a browser'
code=''
for _ in $(seq 15); do
  # Screen readers get the digits one by one.
  code=$(read_screen | grep -oE '([0-9] ){5}[0-9]' | head -1 | tr -d ' ' || true)
  [ -n "$code" ] && break
  scroll
done
[ -n "$code" ] || { read_screen; echo 'There is no code for a browser.'; exit 1; }
"$adb" forward tcp:8443 tcp:8443
browser() {
  curl --silent --show-error --fail --insecure --max-time 60 \
    --cookie cookies.txt --cookie-jar cookies.txt \
    --header 'X-FerryDrop: 1' "$@"
}
api=https://127.0.0.1:8443/api
transfer=$api/transfers/00112233445566778899aabbccddeeff
echo 'Hello from FerryDrop' >hello.txt
browser --data "{\"secret\":\"$code\"}" "$api/connect"
browser --request PUT --data "{\"files\":[{\"path\":\"hello.txt\",\"size\":$(stat -c %s hello.txt)}]}" \
  "$transfer" &
offer=$!
tap Accept
wait "$offer"
browser --request PUT --data-binary @hello.txt "$transfer/files/0?offset=0"
browser --data "{\"sha256\":\"$(sha256sum hello.txt | cut -d' ' -f1)\"}" \
  "$transfer/files/0/finish"
echo
"$adb" shell cat /sdcard/Download/FerryDrop/hello.txt | diff - hello.txt
tap Open
sleep 6
"$adb" shell dumpsys activity activities |
  grep -m 1 "dat=content://$package.files/" ||
  { read_screen; echo 'No other app opened the received file.'; exit 1; }
"$adb" shell dumpsys activity activities | grep ResumedActivity
if "$adb" shell dumpsys activity activities |
  grep ResumedActivity | grep "$package/"; then
  read_screen
  echo 'FerryDrop is still on the screen.'
  exit 1
fi

restart_app() {
  "$adb" shell am force-stop "$package"
  "$adb" shell am start -W -n "$package/.MainActivity"
  sleep 10
}

root=$(dirname "$0")/../..
picture=$root/app/assets/logo/ferrydrop.png
dart compile exe "$root/packages/ferrydrop_engine/tool/other_phone.dart" -o other_phone

# Becomes the new phone. Files must go to the folders they had, with their dates.
restart_app
"$adb" forward tcp:47653 tcp:47653
./other_phone old 47653 "$picture" &
old_phone=$!
tap 'Codes match'
tap Accept
for _ in $(seq 6); do
  sleep 4
  tap Accept
done
wait "$old_phone"
"$adb" shell 'cd /sdcard && find DCIM Pictures Documents Download -type f -name "moved*" \
  -exec stat -c "%n %Y" {} +' | LC_ALL=C sort | tee moved.txt
diff - moved.txt <<'EXPECTED'
DCIM/Camera/moved.png 1715938200
Documents/Bills/moved.pdf 1715938200
Download/FerryDrop/DCIM/Camera/moved.txt 1715938200
Pictures/Trip/2024/moved.png 1715938200
EXPECTED
"$adb" shell content query --uri content://media/external/images/media \
  --projection relative_path:_display_name | tee gallery.txt
grep -q 'relative_path=DCIM/Camera/, _display_name=moved.png' gallery.txt

# Becomes the old phone, with a photo and a contact.
"$adb" push "$picture" '/sdcard/DCIM/Camera/from old phone.png'
"$adb" shell "rm /sdcard/DCIM/Camera/moved.png
  touch -d 2023-03-04T05:06:07 '/sdcard/DCIM/Camera/from old phone.png'"
"$adb" shell content insert --uri content://com.android.contacts/raw_contacts \
  --bind account_type:n: --bind account_name:n:
"$adb" shell content insert --uri content://com.android.contacts/data \
  --bind raw_contact_id:i:1 --bind mimetype:s:vnd.android.cursor.item/name \
  --bind "'data1:s:Test Person'"
./other_phone new 47700 "$picture" &
new_phone=$!
"$adb" shell pm grant "$package" android.permission.READ_CONTACTS
restart_app
tap Start
tap 'My old phone'
tap 'Enter an address'
sleep 2
# The computer that runs the emulator.
"$adb" shell input text 10.0.2.2:47700
tap Connect
tap 'Codes match'
tap 'Camera photos and videos'
tap 'Use this folder'
tap Allow
tap Contacts
tap 'Move 2 files[^"&]*'
wait "$new_phone"
"$adb" logcat -d -s flutter:V AndroidRuntime:E DEBUG:F >app.log

"$adb" shell pidof "$package" || { echo 'The app closed itself.'; exit 1; }
if grep -E 'FATAL EXCEPTION|Fatal signal|Unhandled Exception' app.log; then
  echo 'The app reported an error.'
  exit 1
fi
