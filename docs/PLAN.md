# Milestone plan

Each milestone is one pull request, and ends with steps to try on real devices.

The order differs from the original brief in one way: browser mode moved from
sixth to third. It is the only mode that works on a laptop where nothing can be
installed. It also lets an iPhone exchange files with an Android phone through
Safari, before the iPhone app exists.

| # | Milestone | What you can do afterwards |
| --- | --- | --- |
| 1 | Project setup, logo and automatic builds | Install the app on Android and look around |
| 2 | Transfer engine, tested with two local instances | Nothing new to see. Tests prove that files arrive intact |
| 3 | Browser mode, and an editable device name in Settings | Move files between an Android phone and any laptop or iPhone, through a browser. The other person sees the name you chose, such as "My phone" |
| 4 | Discovery, pairing, app-to-app sending, and sending text | Android to Android, Windows, Mac or Linux, without typing addresses |
| 5 | iPhone and iPad app, and pairing by QR code | iPhone or iPad to Android, Windows, Mac or Linux and back, app to app. They find each other automatically |
| 6 | Resume, history and error handling | Continue a transfer after the Wi-Fi drops |
| 7 | "Move to a new phone" mode | A guided move of photos, videos, contacts and files |
| 8 | Two signed Android files, builds for the other systems, privacy policy and store checklist | Install FerryDrop on your own phone with one file, and publish it on Google Play with the other |

## The two Android files in milestone 8

| File | For | Notes |
| --- | --- | --- |
| `FerryDrop.apk` | Installing directly on your own phones | Already available as `FerryDrop-test.apk`. Signed with a permanent key, so a new version installs over the old one |
| `FerryDrop.aab` | Uploading to Google Play | An app bundle, the format that Google Play requires for new apps. It cannot be installed directly |

GitHub builds both from the same code. The signing key is kept in the
repository's encrypted secrets, as `ANDROID_SIGNING_KEY`, and never in the code.
The owner keeps a private copy, because without it no update can install over the
app. Google Play signs its own
copies with a key that Google holds, so a phone may have to uninstall one before
it can install the other. The app ID cannot change after the first upload, so the
owner confirms it before then.

## Needed from the owner

| When | What | Why |
| --- | --- | --- |
| Before testing 5 | A paid Apple developer account | Without a Mac, TestFlight is the practical way onto an iPhone |
| Before 8 | A Google Play developer account | To publish on Google Play |
| Before 8 | A name and trademark check | Only a quick search has been done for "FerryDrop" |

## Main risks

| Risk | What we do about it |
| --- | --- |
| Office and guest Wi-Fi often blocks devices from reaching each other | Detect it, explain it, and suggest a phone hotspot |
| A managed laptop may block local web pages or certificate warnings | Try browser mode on the owner's laptop in milestone 3, before building on it |
| iPhones stop apps in the background | Keep the screen awake and ask the user to keep the app open. Resume afterwards |
| A sleeping device stops its transfer | The apps and the browser page stay awake during transfers. Closing a laptop's lid still stops them. The iPhone app follows in milestone 5 |
| Android 17 adds a [local network permission](https://developer.android.com/privacy-and-security/local-network-permission) for apps that target it | We target Android 16, which [Google Play accepts](https://support.google.com/googleplay/android-developer/answer/11926878). Request the permission when we move to 17 |
| GitHub can compile for iPhone, Mac and Windows but cannot test Wi-Fi between real devices | Each milestone ends with a real-device checklist |

## Out of scope

WhatsApp chats, other apps' data, logins, system settings, and transfers over
the internet.
