<img src="app/assets/logo/ferrydrop.svg" alt="" width="96">

# FerryDrop

Send files directly between nearby phones and laptops over the same Wi-Fi or
hotspot. No cloud server, account, ads or tracking.

The Android, Windows, Mac and Linux apps can send
files, texts and links to each other, and continue after a lost connection. They
can also exchange them with any phone
or laptop through its browser. An iPhone app is on
hold, so iPhones and iPads use their browser. The [plan](docs/PLAN.md) lists what
comes later, and the [architecture](docs/ARCHITECTURE.md) explains how it works.

## Which devices it connects

Every device can both send and receive, so any two of these work together:

| Device | With the FerryDrop app | In a browser, with nothing installed |
| --- | --- | --- |
| Android phone or tablet | Yes | Yes |
| iPhone or iPad | On hold | Yes |
| Windows laptop | Yes | Yes |
| Mac | Yes | Yes |
| Linux laptop | Yes | Yes |

At least one of the two devices needs the app. The other can use its browser.

## Install

Download the file for your device from the
[newest release](https://github.com/soumyadeepb1992/ferrydrop/releases/latest).
New versions install over the old one and keep your settings and paired devices.

- **Android** (`FerryDrop.apk`): open the file on the phone. If Android asks, allow
  your browser to install apps.
- **Windows 10 or 11** (`FerryDrop-Windows-Setup.exe`): open the file. If Windows
  warns, choose **More info**, then **Run anyway**. It installs for you only and
  needs no administrator rights. If the firewall asks, allow private networks. That
  can need an administrator. Without it, the laptop can send but may not receive.
- **Mac** (`FerryDrop-Mac.dmg`): open the file and drag FerryDrop to Applications.
  macOS refuses to open it the first time. Then choose **Open Anyway** in **System
  Settings > Privacy & Security**. If it asks about the local network, allow it.
- **Linux** (`FerryDrop-Linux.tar.gz`): unpack the file and run `ferrydrop`. It
  needs Avahi, a keyring such as GNOME Keyring, and `xdg-user-dirs`, which most
  desktop systems include.

The warnings appear because the files are not signed with paid certificates. A
work laptop may refuse them, and its browser is then the better choice.

To try a version before its release, sign in to GitHub, open the newest **CI** run
with a green tick under **Actions**, and find the same files under **Artifacts**.

## Send a file

1. Open FerryDrop on both devices, on the same Wi-Fi or hotspot.
2. On one, open **Send** and tap the other. The first time, check that both show the
   same six digits. Or choose **Show a QR code** under **Receive** on one, and
   **Scan a QR code** under **Send** on the other, which must be a phone.
3. If the other device does not have FerryDrop, use its browser instead, and follow
   the steps on the screen. **Download all** there saves every file at once, in one
   zip file. An iPhone or iPad can also save photos and videos straight to Photos.

Received files are in Downloads, in the FerryDrop folder. Tap one under
**Receive** or **History** to open it in its usual app.

If the Wi-Fi drops, the transfer waits up to ten minutes and continues by itself.
After that, or if the sending app was closed, send the same files again within a
week. Only the missing part is sent.

## Move to a new phone

This copies photos, videos, contacts and files from an old Android phone to a new
one, into the same folders. Both need the app.

1. On both phones, tap **Start** under **Move to a new phone** on the **Send**
   screen. Choose **My old phone** on one and **My new phone** on the other.
2. On the new phone, tap **Show the code**. Scan it with the old one.
3. On the old phone, tap what you want to move. For folders, Android opens the
   right one, and you tap **Use this folder**, then **Allow**.
4. Tap **Move**, and accept on the new phone.
5. If you moved contacts, tap **Add contacts** on the new phone.

Nothing is deleted from the old phone. If you do it again later, only what is new
is copied. Apps, chats, text messages, passwords and settings cannot move.

## Older versions

Versions before 0.5.0 had another app ID, so Android installs this one next to
them. Uninstall the old one. Its settings and paired devices do not carry over.

Google is introducing checks on apps from unregistered developers, so some
phones may show
[extra steps](https://developer.android.com/developer-verification/guides).

## Privacy

FerryDrop collects nothing. The
[privacy policy](app/assets/legal/privacy_policy.md) has the details.

## For developers

The Flutter version is in [`.fvmrc`](.fvmrc).

```sh
flutter pub get
dart format app/lib app/test packages
flutter analyze
(cd packages/ferrydrop_engine && dart test)
(cd app && flutter test)

# Sends a file over 4 GB. Needs 9 GB of free space and a few minutes.
(cd packages/ferrydrop_engine && dart test -P large)

# Makes the pictures for Google Play again, after the screens change.
(cd app && flutter test tool/store_pictures.dart)
```

To publish a release, raise the version in `app/pubspec.yaml`, merge it, and push a
tag with the same number, such as `v0.8.0`. GitHub then makes the installers and
publishes them. [Publishing on Google Play](docs/GOOGLE_PLAY.md) is a separate step.
