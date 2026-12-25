<img src="app/assets/logo/ferrydrop.svg" alt="" width="96">

# FerryDrop

Send files directly between nearby phones and laptops over the same Wi-Fi or
hotspot. No cloud server, account, ads or tracking.

**Status: early development.** The Android, Windows, Mac and Linux apps can send
files, texts and links to each other, and continue after a lost connection. They
can also exchange them with any phone
or laptop through its browser. An iPhone app is on
hold, so iPhones and iPads use their browser. The [plan](docs/PLAN.md) lists what
comes later, and the [architecture](docs/ARCHITECTURE.md) explains how it works.

## Which devices it will connect

Every device can both send and receive, so any two of these will work together:

| Device | With the FerryDrop app | In a browser, with nothing installed |
| --- | --- | --- |
| Android phone or tablet | Yes | Yes |
| iPhone or iPad | On hold | Yes |
| Windows laptop | Yes | Yes |
| Mac | Yes | Yes |
| Linux laptop | Yes | Yes |

At least one of the two devices needs the app. The other can use its browser.

## Try the Android app

Nothing needs installing on your computer. GitHub builds the app.

1. On your Android phone, sign in to GitHub in the browser.
2. Open the repository's **Actions** tab and tap the newest **CI** run with a
   green tick.
3. Under **Artifacts**, download **FerryDrop-test.apk** and open it.
4. If Android asks, allow your browser to install apps.
5. Open FerryDrop on both devices, on the same Wi-Fi or hotspot. On one, open
   **Send** and tap the other. The first time, check that both show the same six
   digits. Or choose **Show a QR code** under **Receive** on one, and **Scan a QR
   code** under **Send** on the other, which must be a phone.
6. If the other device does not have FerryDrop, use its browser instead, and
   follow the steps on the screen.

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

## Updates

New versions install over the old one and keep your settings and paired devices.
Versions before 0.5.0 had another app ID, so Android installs this one next to
them. Uninstall the old one. Its settings and paired devices do not carry over.

Google is introducing checks on apps from unregistered developers, so some
phones may show
[extra steps](https://developer.android.com/developer-verification/guides).

## Try the Windows, Mac or Linux app

Download it from the same place as the Android app. These test versions are not
signed, so Windows and macOS warn about them. A work laptop may refuse to open
them, and its browser is then the better choice.

- **Windows:** unzip **FerryDrop-test-Windows** and open `ferrydrop.exe`. If
  Windows warns, choose **More info**, then **Run anyway**. If the firewall asks,
  allow private networks.
- **Mac:** unzip **FerryDrop-test-Mac.zip** and open the app. macOS refuses the
  first time. Then choose **Open Anyway** in **System Settings > Privacy &
  Security**. If it asks about the local network, allow it.
- **Linux:** unpack **FerryDrop-test-Linux.tar.gz** and run `ferrydrop`. It needs
  Avahi, a keyring such as GNOME Keyring, and `xdg-user-dirs`, which most desktop
  systems include.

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
```
