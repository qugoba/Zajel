# Zajel — Router-free transports (Phase 3)

Status: **written and compiled, never run on a phone.** The Dart logic (QR format, pairing, route order and
fallback, error mapping, screens) is covered by automated tests with a stand-in for the phone. The Kotlin that
talks to Android (`WifiTransport.kt`) is only compiled. Test it with `docs/TESTING.md`, Phase 3.

## Order

`TransportManager` tries routes to the same device fastest first: **Wi-Fi Direct**, then a **hotspot joined by
QR**, then the **shared Wi-Fi**. A failure falls back to the next one. If none works, the failure of each is kept
so the screen can say what to fix.

## QR pairing

The receiver ("Receive") starts a network of its own, arms a one-time pairing and shows a QR code plus a 6-digit
PIN. The sender ("Scan QR") joins that network, checks the certificate fingerprint from the code, and sends with
the token or PIN.

Which network the receiver starts:

1. **A Wi-Fi Direct group on 5 GHz** (`DIRECT-zj-xxxxxx`, its own random password), on Android 10+ when Wi-Fi
   is on and the radio has 5 GHz. The receiver owns the group at `192.168.49.1`. The sender does not need
   Wi-Fi Direct: it joins the group like any Wi-Fi network, with the name and password from the code. The
   reason is speed: the system hotspot's band is Android's choice, and measured transfers ran at about
   30 MB/s on 5 GHz but 1 to 7 MB/s on 2.4 GHz (`docs/BENCHMARKS.md`). The log names the group's frequency.
2. **The system LocalOnlyHotspot**, when the group cannot be made (no 5 GHz, Wi-Fi off, Android 8 or 9, or the
   phone refuses a 5 GHz group, as a phone connected to a 2.4 GHz router may). It also works with Wi-Fi off.

The code is `zajel://pair?d=<base64url JSON>`. Format 2 (the only one read) is a JSON array, with no key
names so the QR code stays small: `[2, ssid, pass, ip, port, fp, tok, pin, name]`, where `fp` is the
certificate's SHA-256 as unpadded base64url (43 characters), `tok` the one-time token and `pin` the digits
shown under the code. A scanned code is untrusted: wrong scheme, bad
field, a non-private or non-IPv4 address, or an oversized payload is rejected. The same format is used by iOS later.

- The first accepted transfer uses the pairing up. Wrong guesses lock the sender out after 5 attempts for 60 s.
- While armed, the pairing replaces the permanent PIN (showing the code is the owner's invitation).
- The pairing and the hotspot are removed when the screen closes.

## What Android allows

- **LocalOnlyHotspot band:** the system chooses it. An app cannot ask for 5 GHz on this kind of hotspot, which
  is why the Receive screen tries a Wi-Fi Direct group first: a group can ask for 5 GHz (Android 10+). Asking is
  not a guarantee: a phone whose radio is held on a 2.4 GHz channel by its router connection may refuse, and the
  screen then falls back to the system hotspot.
- **Joining a hotspot:** Android 10+ shows its own approval dialog on the joining phone. Android 8 and 9 add the
  network by hand and may need the user to confirm.
- **If the phone's own hotspot is on**, starting a LocalOnlyHotspot fails (`busy`). The message says to turn it off.
- **Permissions:** Android 13+ uses `NEARBY_WIFI_DEVICES` (declared `neverForLocation`). Android 12 and earlier need
  `ACCESS_FINE_LOCATION` and Location turned on, even though no location is read.
- **Camera:** asked by the scanner. If denied, the screen says so and "Try again" restarts the camera.

## Wi-Fi Direct

Nothing starts by itself. On the discovery screen, "Wi-Fi Direct" opens a sheet to search for receivers or to make
this device visible.

- The receiver becomes group owner (5 GHz where supported) and advertises `_zajel._tcp` over Wi-Fi Direct service
  discovery with its name, fingerprint and port.
- **Android 10+:** the receiver creates the group with its own random name and password and puts them in the
  advertisement, so a sender joins without an invitation prompt. The consequence: any device nearby that reads the
  advertisement can join the group while it is up. It can only reach the transfer port, which needs TLS, a
  fingerprint match and the receiver's accept dialog. The group exists only while "visible" is on.
- **Android 8 and 9:** a normal invitation. The receiver's phone shows the system's accept dialog, so it is not
  fully automatic there.

## Not done

- No automatic Wi-Fi Direct on screen open: it needs permissions and the radio, so it is a choice.
- Wi-Fi Aware (Phase 6, iOS 26) and Bluetooth/BLE discovery are not implemented.
- Nothing here has been measured for speed.
