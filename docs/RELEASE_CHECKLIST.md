# Zajel — Android release checklist

Nothing below is ticked yet. Items marked **you** need something only you have (a phone, a keystore, an account).

## Before building

- [ ] **you** Run the manual tests in `docs/TESTING.md` for phases 0–3 and 5 on real phones, and record the
      numbers in `docs/BENCHMARKS.md`.
- [ ] **you** Create an upload keystore and a `android/key.properties` (never commit either; both are in
      `.gitignore`). The build already uses them when the file exists, and falls back to the debug key
      (which Google Play rejects) when it does not. Run this yourself and choose the passwords yourself:
      `keytool -genkey -v -keystore zajel-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias zajel`
      Keep the `.jks` file somewhere safe outside the project, with a backup: losing it means the app can
      never be updated on the store. Then create `android/key.properties`:
      ```
      storeFile=C:/path/to/zajel-upload.jks
      storePassword=...
      keyAlias=zajel
      keyPassword=...
      ```
- [x] Decide the final application id: `io.github.nawat_org.zajel` (the NAWAT umbrella; Android ids cannot hold
      a hyphen). It cannot change after publishing. A phone that has an older test build (`com.zajel.zajel`)
      sees the new one as a separate app: uninstall the old one first. The desktop and iOS projects keep
      the old id until their phases (4 and 6); Apple ids cannot hold an underscore, so they will use
      `io.github.nawat-org.zajel`.
- [ ] Set `version:` in `pubspec.yaml` (build number must rise with each upload).
- [ ] Replace the launcher icon (`android/app/src/main/res/mipmap-*`) and the app label.
- [ ] Host `docs/PRIVACY_POLICY.md` at a public URL and fill in its contact address.

## Build

```bash
flutter build apk --split-per-abi --release
flutter build appbundle --release
```

Play wants the `.aab`. The split APKs are for direct installs and testing.

## Automated checks (run before every release)

```bash
flutter analyze
flutter test
```

`test/security_audit_test.dart` fails the build if the manifest, dependencies or code break a hard rule
(cleartext traffic, FileProvider, tracking packages, outside URLs, certificate checks, plain HTTP outside the
browser share, permission list).

## Security checklist (SPEC.md, phase 5)

- [x] No exported FileProvider, no `grantUriPermissions` (audit test).
- [x] `usesCleartextTraffic` is false (audit test). Only the browser share serves HTTP, and says so.
- [x] TLS on every transfer, certificate fingerprint pinned by senders (audit test, integration tests).
- [x] Path traversal: received names are rejected or confined to the download folder (unit + integration tests).
- [x] PIN lockout after 5 wrong attempts for 60 s (integration tests).
- [x] Logs redact tokens, PINs and session ids and export only to a place the user picks (unit tests).
- [ ] **you** Check the merged manifest of the release build:
      `build/app/intermediates/merged_manifests/release/.../AndroidManifest.xml`.
- [ ] **you** Release APK installs and runs on Android 8 and on the newest Android you have.

## Known gaps to decide on

- **Received files on Android 10+** are copied into public MediaStore folders (`Pictures/Zajel`, `Movies/Zajel`,
  `Music/Zajel`, `Download/Zajel`) and removed from the private folder. On Android 8 and 9 they remain in the
  app's own folder (`Android/data/...`).
- **Release build uses R8/minify defaults.** Not yet tried on a device. If `qr_code_scanner_plus` or the Kotlin servers
  misbehave in release only, check the shrinker rules first.
- **Resume survives a dropped connection, not an app restart.** The session is in memory.
- **LocalSend interop is not tested.** The official apps have never talked to this build.
- **Notifications:** the permission is requested at the first transfer on Android 13+; transfers work without it.
- **Wi-Fi Direct on Android 8 and 9** needs the system accept dialog on the receiver.
- **Play policy:** the foreground service type, camera and location/nearby declarations must be filled in
  Play Console (`docs/PLAY_LISTING.md`).

## Release tests with real testers (SPEC.md)

- [ ] **you** 10 testers on at least 6 phone brands. Record brand, Android version, result, speed.

## Release build facts (31 Oct 2026)

- `flutter build apk --split-per-abi --release` builds: arm64-v8a 26.8 MB, armeabi-v7a 23.1 MB, x86_64 29.0 MB.
  These were measured with the first scanner library, before it was replaced (see below), so re-measure.
  The build sometimes fails once on Windows with a locked CMake metadata file; running it again works.
- The only exported component besides the launcher activity is AndroidX's `ProfileInstallReceiver`, which is
  protected by the `DUMP` permission.
- **Scanner library:** the first QR scanner (`mobile_scanner`) pulled in Google ML Kit and the data-transport
  library, which report usage to Google. That breaks "no analytics, no network calls", so it was replaced with a
  ZXing-based scanner (`qr_code_scanner_plus`). `test/security_audit_test.dart` now reads every plugin's Android
  Gradle file and fails on ML Kit, Firebase or data-transport dependencies. Re-check the merged manifest of each
  release for any `mlkit`, `datatransport` or `firebase` entry.
