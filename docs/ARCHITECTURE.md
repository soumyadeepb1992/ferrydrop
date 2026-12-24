# Architecture

This is the design for milestones 2 to 8. Only the app shell and the file name
rules exist so far.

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

1. **Automatic:** devices announce `_ferrydrop._tcp` with mDNS/Bonjour. The
   announcement holds a display name, port and protocol version. Any device on
   the network can read it, so the user can change the name.
2. **QR code:** holds the address, the certificate fingerprint and a one-time
   secret.
3. **Typed address:** for networks that block discovery.

## Trust

On first launch, each device creates a private key and a self-signed
certificate, and keeps the key in the platform's secure storage. The
certificate's SHA-256 fingerprint is the device's identity. All app-to-app
traffic uses TLS.

A self-signed certificate encrypts but does not prove who is on the other end.
Pairing adds that proof once, and each device then remembers the other's
fingerprint.

- **With a QR code:** the sender checks the receiver's certificate against the
  scanned fingerprint. It then proves that it scanned the code by sending an
  HMAC, keyed with the one-time secret, over both fingerprints.
- **Without one:** both screens show a six-digit code, and the users confirm that
  they match. The code is derived from both fingerprints and a random number
  from each device. The sender commits to its number (by sending its hash) before
  it sees the receiver's. An attacker in the middle therefore gets one
  one-in-a-million guess, and cannot search for a matching code.

On later connections the sender accepts only the remembered certificate. The
receiver sends a random challenge, and the sender signs it together with the
receiver's fingerprint, so the signature is useless against any other device.

## Sending files

```mermaid
sequenceDiagram
  participant S as Sender
  participant R as Receiver
  S->>R: Offer: names, sizes, total
  R->>R: User accepts, free space checked
  R->>S: Transfer ID and token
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
- To resume, the sender asks how many bytes the receiver has. The receiver
  re-reads its partial file to rebuild the checksum, and the sender re-reads the
  same part of the original. If the size or modification date changed, that file
  restarts.
- The receiver enforces the offered sizes, so a sender cannot fill the disk
  after a small offer.

## Untrusted input

The other device may be hostile. File names pass through `safeFileName` or
`safeRelativePath`, which stop path traversal, names reserved by Windows, and
invisible characters that disguise a file's extension.

## Browser mode

The app serves a web page to a device that does not have FerryDrop. It is off by
default, uses a link that works once and expires, and still asks before
accepting files.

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

## Platform notes

| Platform | Notes |
| --- | --- |
| Android | Long transfers use a [`connectedDevice` foreground service](https://developer.android.com/develop/background-work/services/fgs/service-types), whose documented uses include external devices reached over a network. |
| iPhone | Declares `NSBonjourServices` and `NSLocalNetworkUsageDescription`. The screen stays awake during a transfer. |
| Windows | The firewall may ask for permission the first time a device receives. |
| Mac | The sandbox needs the network client, network server and user-selected file entitlements. |

Received files go to a folder the user can open. Files are chosen with system
pickers, so FerryDrop does not need access to all storage.
