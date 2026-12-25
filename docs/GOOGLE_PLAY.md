# Publishing on Google Play

Everything here works in a browser. Google changes its rules and forms often. This
was checked on 25 December 2026, and the links lead to Google's own pages.

## Before you start

1. **Open a developer account** in the [Play Console](https://play.google.com/console/signup).
   It has a one-time fee, and Google checks your identity. Use **DeepCraft** as the
   developer name.
2. **Know about the testing rule.** With a personal account, at least
   [12 people must test the app for 14 days in a row](https://support.google.com/googleplay/android-developer/answer/14151465)
   before Google allows a public release. They need an Android phone and a Google
   account. After that, Google usually takes up to seven days to decide.
3. **Check the name.** Only a quick search has been done for "FerryDrop". Search
   Google Play and the trademark registers of the countries you care about. The name
   can change later, but the app ID cannot.

## Create the app

1. In the Play Console, choose **Create app**. Name: FerryDrop. Language: English.
   Type: app. Free. A free app can never become a paid one.
2. **Before any public release**, give Google a copy of the app's signing key, under
   [Play app signing](https://support.google.com/googleplay/android-developer/answer/9842756):
   **Change key**, then **Provide a copy of your app signing key**. Then phones that
   have `FerryDrop.apk` can update from Google Play, and the other way round.
   Otherwise they must uninstall one before installing the other. The page provides a
   file to encrypt the key with. Send that file to Claude in this project, which can
   do the encryption. Never upload the key itself anywhere.
3. Under **Test and release > Closed testing**, create a release and upload
   `FerryDrop-Google-Play.aab`. Add the testers' Google addresses and send them the
   link.

## Store listing

The pictures are in the [`store`](../store) folder.

| Field | What to use |
| --- | --- |
| App name | FerryDrop |
| Short description | See below |
| Full description | See below |
| App icon | `store/icon.png` |
| Feature graphic | `store/banner.png` |
| Phone screenshots | The five `store/phone-…png` files, in order |
| Category | Tools |
| Email address | One that you are happy to show in public |
| Privacy policy | https://github.com/soumyadeepb1992/ferrydrop/blob/main/app/assets/legal/privacy_policy.md |

Short description:

<!-- short -->
```text
Send files to phones and laptops nearby. No cloud, account, ads or tracking.
```

Full description:

<!-- full -->
```text
FerryDrop sends files straight from one device to another over your own Wi-Fi or hotspot. Nothing goes through the internet, so it does not use mobile data and there is no upload to wait for.

ANY TWO DEVICES
Send between Android phones, tablets, Windows laptops, Macs and Linux computers. If the other device does not have FerryDrop, such as an iPhone, it opens a page in its browser and can send and receive there. Nothing to install.

ANY FILE
Photos in their original quality, long videos, documents, music, texts and links. There is no size limit except the free space on the other device.

MOVE TO A NEW PHONE
Copy photos, videos, music, documents and contacts from your old Android phone to a new one. Files go back into the same folders with their original dates. Nothing is deleted from the old phone. Apps, chats, text messages and passwords cannot be moved.

CONTINUES AFTER A PROBLEM
If the Wi-Fi drops, the transfer waits and continues where it stopped.

PRIVATE
Transfers are encrypted, and you confirm each new device with a code or by scanning a QR code. There is no account, no ads, no tracking and no server.

HOW TO USE IT
1. Connect both devices to the same Wi-Fi, or to one phone's hotspot.
2. Open FerryDrop on both.
3. Choose the other device, pick your files and send.

Some office and guest networks do not let devices reach each other. Use a phone's hotspot there.

Made by DeepCraft.
```

## App content

The Play Console asks these under **Policy and programs > App content**. You make
these statements, so read them before you send them.

| Question | Answer, and why |
| --- | --- |
| Ads | No |
| App access | Everything works without signing in. Add the note below for the reviewer |
| Target audience | 18 and over, or 13 and over. Do not choose children, because that brings extra rules |
| Content rating | Type: utility. Answer yes if it asks whether users can exchange content, because they can send files to each other. Answer no to the rest |
| Data safety | No data collected and no data shared. The app sends files only to the device that the user chooses, and encrypts them so that only that device can read them. [Google's rules](https://support.google.com/googleplay/android-developer/answer/10787469) leave that out |
| Government, financial and health apps | No |
| Advertising ID | Not used |

Note for the reviewer:

```text
FerryDrop needs a second device on the same Wi-Fi. The second one does not need the app: on the phone, open Send, tap "Send to a browser" and choose a file. Then open the address that the phone shows in a browser on any computer on the same Wi-Fi, accept the browser's certificate warning, and enter the code from the phone. The connection is encrypted with a certificate that the phone makes itself, because local addresses cannot have public ones.
```

### Foreground service

Google [asks for a description and a video](https://support.google.com/googleplay/android-developer/answer/13392821)
of the type **Connected device**.

- **Use case:** continuous data transfer to an external device.
- **What it does:** "Sends and receives the files that the user chose, to or from
  another device on the same Wi-Fi. It starts when the user starts or accepts a
  transfer, shows a notification, and stops when the transfer ends."
- **If it is interrupted:** "The transfer stops when the user turns off the screen or
  opens another app. Large videos could then never be sent."
- **Video:** record the phone's screen while you open FerryDrop, tap a device, compare
  the codes, send a large video, and open another app so that the notification shows.
  Upload it to YouTube as unlisted, and paste the link.

### Contacts

Google has [a rule for reading contacts](https://support.google.com/googleplay/android-developer/answer/16935362).
It covers apps made for Android 17 or later. FerryDrop is made for Android 16, but the
Play Console may still ask.

- **Use case:** backup and restore.
- **Why the contact picker is not enough:** "The user moves everything to a new phone.
  Choosing hundreds of contacts one by one is not practical, and any that they forget
  are lost with the old phone. The app reads contacts only after the user taps
  Contacts in Move to a new phone."

If Google refuses, the permission can be removed. Moving photos and files does not
need it.

## After the 14 days

1. In the Play Console, choose **Apply for production**. It asks how you found the
   testers, what they said and what you changed, so keep notes.
2. When Google agrees, create a production release from the same file.

## Each new version

GitHub makes both Android files on every change and raises the version number by
itself. Upload the new `FerryDrop-Google-Play.aab`. Google
[raises the Android version that apps must be made for](https://support.google.com/googleplay/android-developer/answer/11926878)
every August, so expect at least one update a year.
