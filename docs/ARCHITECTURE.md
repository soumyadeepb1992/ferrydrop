# Architecture

This is the design for milestones 2 to 8. The transfer engine, browser mode and
app-to-app transfers exist so far. Devices pair by comparing codes, or with a QR
code that an Android phone scans.

## Parts

```mermaid
flowchart LR
  subgraph A[Sending device]
    UI1[App screens] --> E1[Transfer engine]
  end
  subgraph B[Receiving device]
    E2[Transfer engine] --> UI2[App screens]
  end
  E1 -- "encrypted, over local Wi-Fi" --> E2
```

- **App** (`app`): screens, permissions, file pickers and device discovery.
- **Engine** (`packages/ferrydrop_engine`): identity, pairing, sending,
  receiving and file safety. It has no UI code, so two copies can exchange files
  in an ordinary test.

Every device runs the same engine and can send or receive. That is why each pair
of platforms works without code for that specific pair.

## Finding each other

1. **Automatic:** devices announce `_ferrydrop._tcp` with mDNS/Bonjour while the
   app is open and "Ready to receive" is on. The announcement holds a display
   name, IPv4 addresses, port, protocol version and the start of the certificate
   fingerprint. Any device on the network can read it, and any device can fake
   it, so it only says where to look.
2. **QR code:** holds the addresses, the certificate fingerprint and a one-time
   secret that expires after five minutes. The scanner accepts only IPv4
   addresses, so that a code cannot lead to a website. Pictures from the camera
   stay on the phone.
3. **Typed address:** for networks that block discovery.

The user can change the display name in Settings, for example to "My phone". It
is stored only on the device, and other people see it when they pair or receive
files. It proves nothing about who is sending, so the app relies on pairing for
that.

## Trust

On first launch, each device creates a private key and a self-signed
certificate, and keeps the key in the platform's secure storage. The
certificate's SHA-256 fingerprint is the device's identity. All app-to-app
traffic uses TLS.

A self-signed certificate encrypts but does not prove who is on the other end.
Pairing adds that proof once. Each device then remembers the other's fingerprint
and a random key that only the two of them share.

- **With a QR code:** the sender checks the receiver's certificate against the
  scanned fingerprint, then sends its own fingerprint and the new shared key. It
  proves that it scanned the code with an HMAC over those values, keyed with the
  one-time secret.
- **Without one:** both screens show a six-digit code, and the users confirm that
  they match. The code is derived from both fingerprints, the shared key and a
  random number from each device. The sender commits to its values (by sending
  their hash) before it sees the receiver's number. An attacker in the middle
  therefore gets one one-in-a-million guess, and cannot search for a matching
  code.

On later connections the sender accepts only the remembered certificate. The
receiver sends a random challenge, and the sender answers with an HMAC of it,
keyed with the shared key. The HMAC also covers both fingerprints, so it is
useless against any other device. This works in both directions, so pairing once
is enough.

A device forgotten in Settings must pair again before it can send anything. Keys
are left out of backups, because a copy on another device could pretend to be
this one.

## Sending files

```mermaid
sequenceDiagram
  participant S as Sender
  participant R as Receiver
  S->>R: Prove identity
  R->>S: Session token
  S->>R: Offer: transfer ID, names, sizes
  R->>R: Free space checked, user accepts
  R->>S: Accepted
  S->>R: Ask how much of each file has arrived
  R->>S: Byte counts
  loop Each file
    S->>R: Bytes, starting at an offset
    S->>R: SHA-256 of the whole file
    R->>R: Verify, then rename into place
    R->>S: Confirmed
  end
```

- Files are streamed, so memory use does not depend on file size. Offsets are
  64-bit, so files over 4 GB work.
- Both sides compute SHA-256 as the bytes pass, so no file is read twice.
- The receiver writes to a temporary file and renames it only after the checksum
  matches. It never replaces an existing file.
- After a lost connection, the sender keeps trying for ten minutes, at most ten
  seconds apart. It also looks for the receiver's new address, since Wi-Fi can
  hand out another one. It asks how many bytes the receiver has and continues
  from there. It re-reads the earlier part of its file for the checksum, but
  does not send it again.
- If the original changes during a transfer, the transfer stops.
- If either app is closed, the transfer can still continue. See below.
- The receiver enforces the offered sizes, so a sender cannot fill the disk
  after a small offer.

### Continuing after an app was closed

The receiver keeps unfinished files in `.ferrydrop-partial`, in a folder named
after a hash of the sender's fingerprint and the offered names and sizes. So the
same files from the same device find what they left behind. `progress.jsonl` in
that folder lists the accepted transfer ID and the files already saved.

- **The receiver was closed:** the sender offers the same transfer ID again. The
  receiver continues without asking, because its user has already accepted that
  transfer. "Try again" on the sender does the same.
- **The sender was closed:** it has forgotten the files, since Android does not
  let it reopen them. When its user picks them again, they arrive as a new
  transfer. The receiver asks again and says how much is already there.
- The receiver reads the partial data back once for the checksum. Until then it
  answers `busy`, and the sender asks again.
- Names and sizes do not prove that a file is still the same. The checksum of
  the whole file does. If it differs, the receiver starts that file again, or
  keeps the earlier copy and saves the new one beside it.
- Unfinished transfers are deleted after seven days, when their space is needed
  or when either person cancels.
- A browser cannot do this, because it has a new identity each time.

### Speed

The engine runs in its own isolate, a separate thread with its own memory. When
it shared the screen's thread, a real transfer on Linux ran at 2.4 MB per second
instead of 20, because each small step waited for the screen. `BackgroundEngine`
hides this from the rest of the app.

Checksums and encryption run on one processor core. The 4 GB test reaches about
20 MB per second, with one core doing the work of both devices. If real phones
turn out slower than their Wi-Fi, moving checksums to a second core is the first
thing to try.

Connections never use a web proxy, even if the system has one.

### Requests

All requests use HTTPS and JSON, except file contents. Error answers contain one
of the codes in `TransferFailure`.

| Request | Purpose |
| --- | --- |
| `POST /v1/pair/invite` | Pair after scanning a QR code |
| `POST /v1/pair/start`, then `POST /v1/pair/reveal` | Pair by comparing codes |
| `POST /v1/challenge`, then `POST /v1/session` | Prove identity and get a session token |
| `GET /v1/device` | Ask for the display name, and see the certificate |
| `POST /v1/text` | Send a text or link |
| `PUT /v1/transfers/{id}` | Offer files. Answers once the user decides |
| `GET /v1/transfers/{id}` | Ask how much has arrived |
| `PUT /v1/transfers/{id}/files/{n}?offset={bytes}` | Send file contents |
| `POST /v1/transfers/{id}/files/{n}/finish` | Send the checksum and save the file |
| `POST /v1/transfers/{id}/files/{n}/skip` | Leave out an unreadable file of a move |
| `DELETE /v1/transfers/{id}` | Cancel |

## Untrusted input

The other device may be hostile. File names pass through `safeFileName` or
`safeRelativePath`, which stop path traversal, names reserved by Windows, and
invisible characters that disguise a file's extension.

Every new transfer needs a yes. Texts from paired devices appear at once, but
as plain text without links to tap.

Opening a received file is the user's choice, but its name and contents are the
sender's. On a computer, FerryDrop opens only pictures, sound, video and
documents without macros, from a fixed list. Anything else could be a program,
so it is only shown in its folder. On Android, other apps get read access to
that one file, and app packages are not opened.

## Moving to a new phone

A move is an ordinary transfer that its offer marks with `"move": true`, plus the
time each file last changed. The receiver treats it differently in three ways:

- **Folders:** files go back to the folder they had, such as `DCIM/Camera`, with
  their dates. Only Android's shared folders are allowed, and no hidden names,
  because a `.nomedia` file would hide a whole album. Anything else, or what
  Android refuses, goes to the FerryDrop folder. Nothing is ever replaced.
- **Repeating:** a file that is already in place with the same size and time is
  not sent again. Unlike everywhere else, this trusts the size and time without
  a checksum, because reading a whole phone again could take hours.
- **Unreadable files:** the sender leaves them out with
  `POST /v1/transfers/{id}/files/{n}/skip`, and both screens show how many.

The old phone does not ask for access to all photos. Google Play
[restricts that permission](https://support.google.com/googleplay/android-developer/answer/14115180)
to apps that need it and reviews each one. Instead, the user picks each folder in
Android's own folder picker. That also keeps the place where a photo was taken,
which Android removes from photos that an app reads with the permission alone.

Contacts need `READ_CONTACTS`. Google Play
[allows it](https://support.google.com/googleplay/android-developer/answer/16935362)
for backup and connecting to another device, after a declaration. They travel as
one `Contacts.vcf`, and the new phone's contacts app imports it, so FerryDrop
needs no permission to change contacts. The file stays in Downloads until the
user deletes it.

Text messages and call history are left out, because Google Play limits those
permissions to a few kinds of apps. Android does not let apps read each other's
private data.

## History

The history is a file in the app's own folder: names, sizes, times, the other
device's name and where received files are. It never leaves the device and holds
at most 300 transfers. Clearing it does not delete any files. It also lists what
a browser downloaded, but not texts.

## Browser mode

The app serves a web page to a device that does not have FerryDrop. It runs only
while the user is sharing, and still asks before accepting files.

- **Connecting:** the QR code holds the address and a random secret, which works
  once and ends after ten minutes. A laptop that cannot scan uses the address and
  a six-digit code instead. Five wrong tries end the code.
- **Mistyped addresses:** a browser that connects without encryption, because
  "https://" was left out, is sent to the encrypted page. Nothing else is served
  without encryption.
- **Staying connected:** the browser then has a cookie that scripts cannot read
  and other websites cannot use. One browser is connected at a time.
- **Sending to the app:** the page sends each file in 8 MB pieces with a SHA-256
  checksum. The app treats them like files from another app, with the same
  questions, checks and resuming.
- **Getting all files at once:** `GET /api/all-files` sends one zip file, made
  while it is being sent, so it needs no space on the sender. The files are not
  compressed. An interrupted zip file starts again, unlike a single file.
- **Photos on an iPhone or iPad:** a page can put files in Photos only through the
  system's share menu, which needs them in memory. So the page offers them in
  groups of up to 30 files and 150 MB. Larger videos have their own button.
- **Getting files from the app:** the browser's own download manager is used, so
  size is not limited and interrupted downloads can continue. The page cannot
  check these with SHA-256, so they rely on the encryption to detect damage.
- **Staying awake:** while files move in either direction, the page asks the
  browser to keep the screen on. Browsers allow this only while the page is
  visible, and closing a laptop's lid still puts it to sleep. After waking, the
  page continues where it stopped, and interrupted downloads can be resumed.
- **The certificate:** a new one is made for each session and lists the device's
  addresses. The app shows its fingerprint under "Security details".

Browsers trust only certificates issued by known authorities, and those are not
issued for addresses such as `192.168.1.20`. That left three options:

| | A. HTTPS with a warning | B. Plain HTTP | C. HTTP, encrypted by the page |
| --- | --- | --- | --- |
| What the user sees | A "not private" warning to click past | A "not secure" label | A "not secure" label |
| Someone listening on the Wi-Fi | Cannot read the files | Can read the files | Cannot read the files |
| Someone actively altering traffic | Can get in, unless the user checks the fingerprint | Can get in | Can get in, by changing the page |
| Large files | Work | Work | Limited, because the browser must hold a download in memory to decrypt it |
| Managed laptops | May forbid clicking past the warning | More likely to work | More likely to work |

**Decision: A**, chosen by the owner on 24 December 2026. It protects against the
most likely threat on shared Wi-Fi and has no size limit. If the owner's laptop
blocks it, B can be added as an explicit choice, with a warning to use it only on
a private hotspot.

Firewalls and guest Wi-Fi can still block the page. Then a phone hotspot is the
best alternative.

## Platform notes

| Platform | Notes |
| --- | --- |
| Android | Picked files are read in place, because copying a large video first would need twice the space. Files are saved in Downloads, which needs a permission only on Android 10 and older. Long transfers use a [`connectedDevice` foreground service](https://developer.android.com/develop/background-work/services/fgs/service-types), whose documented uses include external devices reached over a network. |
| iPhone | On hold. Declares `NSBonjourServices` and `NSLocalNetworkUsageDescription`. The screen stays awake during a transfer. |
| Windows | The firewall may ask for permission the first time a device receives, which can need an administrator. The installer works for one user and needs none, so it cannot add the firewall rule itself. |
| Mac | The sandbox needs the network client, network server, Downloads and user-selected file entitlements. Without a paid certificate, the app must use the older login keychain. |
| Linux | Needs Avahi to find devices, and a keyring for the private key. |

Received files go to a folder the user can open. Files are chosen with system
pickers, so FerryDrop does not need access to all storage.
