<img src="app/assets/logo/ferrydrop.svg" alt="" width="96">

# FerryDrop

Send files directly between nearby phones and laptops over the same Wi-Fi or
hotspot. No cloud server, account, ads or tracking.

**Status: early development.** The Android app can exchange files with any phone
or laptop through its browser. Sending from app to app comes next. The [plan](docs/PLAN.md) lists what comes later, and the
[architecture](docs/ARCHITECTURE.md) explains how it works.

## Which devices it will connect

Every device can both send and receive, so any two of these will work together:

| Device | With the FerryDrop app | In a browser, with nothing installed |
| --- | --- | --- |
| Android phone or tablet | Yes | Yes |
| iPhone or iPad | Yes | Yes |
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

5. In FerryDrop, choose files or start receiving, and follow the steps on the
   screen. Both devices must use the same Wi-Fi or hotspot.

Received files are in Downloads, in the FerryDrop folder.

Uninstall the previous test version first. Each test build is signed with a
temporary key, so Android will not install one over another. Milestone 8 adds a
permanent key.

Google is introducing checks on apps from unregistered developers, so some
phones may show
[extra steps](https://developer.android.com/developer-verification/guides).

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
