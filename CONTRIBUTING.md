# Contributing to Zajel (المساهمة في زاجل)

Thank you for your interest in contributing to **Zajel**!

## Hard Engineering Rules

Every contribution must pass `flutter analyze` and `flutter test` (including `test/security_audit_test.dart`):

1. **Zero telemetry & offline-only:** Never add analytics, crash-reporting SDKs, Firebase, Google Play Services, or external network calls inside `lib/`.
2. **TLS everywhere:** Never enable cleartext HTTP for device-to-device transfers (`android:usesCleartextTraffic="false"` must remain enforced).
3. **Localization first:** Every user-facing string belongs in both `lib/l10n/app_ar.arb` and `lib/l10n/app_en.arb`. Run `flutter gen-l10n` after editing ARB files.
4. **Theme tokens only:** Never hardcode hex colors inside widget/screen files — use `context.zajelColors` and `Theme.of(context)` defined in `lib/core/theme/app_theme.dart`.
5. **Minimal permissions:** Do not introduce broad storage, contacts, phone, or package-query permissions.

## Submitting a Pull Request

```bash
flutter pub get
flutter analyze
flutter test -j 4
```

Keep PRs focused, include unit or widget tests for behavioral changes, and describe how you tested on real hardware when touching transport or native Android code.
