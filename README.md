<div align="center">
  <img src="assets/icon/play_store_512.png" alt="Zajel — Phoenix" width="128" height="128" />

  <h1>زاجل · Zajel</h1>
  <p><strong>نقل ملفات فائق السرعة بين الأجهزة بدون إنترنت، بدون إعلانات، وبتشفير TLS كامل</strong></p>
  <p><em>Offline, ad-free, zero-telemetry peer-to-peer file transfer — Arabic-first (RTL) &amp; English · LocalSend v2.1 compatible</em></p>

  <p>
    <a href="https://github.com/qugoba/Zajel/releases/latest">
      <img src="https://img.shields.io/badge/Release-v1.0.0-EB5A28?style=flat-square" alt="Release v1.0.0" />
    </a>
    <img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/Dart-3.10+-0175C2?style=flat-square&logo=dart&logoColor=white" alt="Dart 3.10+" />
    <img src="https://img.shields.io/badge/Protocol-LocalSend%20v2.1%20%2B%20Zajel-E5A93C?style=flat-square" alt="LocalSend v2.1" />
    <img src="https://img.shields.io/badge/Telemetry-Zero-34C77B?style=flat-square" alt="Zero Telemetry" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-A89B93?style=flat-square" alt="MIT License" />
    </a>
  </p>

  <p>
    <a href="#-تحميل-التطبيق-download">تحميل APK</a> •
    <a href="#-المميزات-الرئيسية">المميزات</a> •
    <a href="#-الأداء-والسرعة">الأداء</a> •
    <a href="#-الهوية-البصرية-زاجل--العنقاء">الهوية البصرية</a> •
    <a href="#-البناء-والتطوير-build--test">البناء والتطوير</a> •
    <a href="#-english-overview">English</a>
  </p>
</div>

---

## نظرة عامة

**زاجل (Zajel)** هو تطبيق مفتوح المصدر لنقل الملفات مباشرةً من جهاز إلى آخر عبر الشبكة المحلية أو Wi-Fi Direct بدون خوادم، بدون حسابات، وبدون أي تتبّع أو تحليلات. طُوّر ضمن مظلة **نواة · فريق فينكس (NAWAT-ORG · Phoenix Team)** بهوية عربية أصلية (RTL-First) ودعم كامل للغة الإنجليزية.

يتحدث التطبيق بروتوكول **[LocalSend v2.1](https://github.com/localsend/protocol)** بحيث يعمل بسلاسة مع تطبيقات LocalSend الرسمية، ويُضيف مساراً أصلياً فائق السرعة (Native TLS Data Path) عند النقل بين جهازَي زاجل.

---

## ✨ المميزات الرئيسية

- **🔒 خصوصية مطلقة وتشفير TLS دائماً:** جميع الاتصالات مشفّرة عبر TLS بشهادات محلية مولّدة على الجهاز (`android:usesCleartextTraffic="false"`)، بدون Firebase أو Google Analytics أو ML Kit أو أي طلبات خارجية.
- **⚡ سرعة فائقة على Wi-Fi Direct (5 GHz):** مسار بيانات أصلي مكتوب بـ Kotlin (`NativeSendClient` و `NativeDataServer`) مع تجميع اتصالات TLS (Keep-Alive Pool) وتقسيم متوازي للملفات (Chunked Parallel Queue) وتجميع الملفات الصغيرة في أرشيف TAR واحد.
- **📡 اكتشاف ذكي بدون راوتر أو معه:**
  - بث Multicast + اكتشاف mDNS متوازي + مسح احتياطي للشبكة الفرعية (Subnet Scanner).
  - إنشاء نقطة اتصال مباشرة (Wi-Fi Direct / Hotspot) مع رمز **QR** ورمز **PIN** لمرة واحدة للاتصال السريع دون الحاجة لراوتر.
- **🌐 مشاركة عبر المتصفح (Browser Share):** إرسال واستقبال الملفات مع أي جهاز لا يثبّت التطبيق (كمبيوتر، iPhone، إلخ) عبر صفحة ويب محلية يخدمها الهاتف مباشرة.
- **🔁 استئناف تلقائي حتى 24 ساعة:** حفظ تقدم الملفات الكبيرة في حالة انقطاع الشبكة واستئناف النقل من حيث توقف دون إعادة الإرسال من الصفر.
- **📂 حفظ مباشر في المجلدات العامة (MediaStore):** تُحفظ الصور والفيديو والصوتيات والملفات مباشرة في المجلدات العامة (`Pictures/Zajel`, `Movies/Zajel`, `Music/Zajel`, `Downloads/Zajel`) بدون صلاحيات تخزين شاملة.
- **🎨 هوية «زاجل — العنقاء» (Material 3):** وضع داكن بركاني افتراضي (`#0E0B0A`) ووضع فاتح عاجي (`#FAF7F2`) مع خط `IBM Plex Sans Arabic` و `Inter` بأرقام ثابتة العرض (`tabularFigures`) لثبات عدّاد السرعة.

---

## 🚀 الأداء والسرعة

تم قياس الأداء الفعلي على هاتفين Android عبر اتصال مباشر بتردد 5 GHz (راجع [`docs/BENCHMARKS.md`](docs/BENCHMARKS.md)):

| المسار | السرعة المقاسة | التفاصيل |
| --- | --- | --- |
| **Wi-Fi Direct 5 GHz (Zajel ↔ Zajel)** | **34.2 – 34.7 MB/s** | نقل 965 MB في 27 ثانية عبر Native TLS Data Port + Keep-Alive Pool |
| **شبكة راوتر مشتركة (LAN)** | حسب قدرة الراوتر | يعرض التطبيق تنبيهاً ذكياً ويقترح الانتقال للاتصال المباشر عند بطء الراوتر |

---

## 🎨 الهوية البصرية («زاجل — العنقاء»)

جميع الرموز والألوان مُعرّفة مركزياً في [`lib/core/theme/app_theme.dart`](lib/core/theme/app_theme.dart) مع توثيق ومراجع التصميم في [`docs/design/DESIGN.md`](docs/design/DESIGN.md):

| الرمز (Token) | الوضع الداكن (الافتراضي) | الوضع الفاتح | الدور |
| --- | --- | --- | --- |
| `bg` | `#0E0B0A` | `#FAF7F2` | الخلفية الرئيسية (رماد بركاني / ورق عاجي) |
| `surface` | `#181311` | `#FFFFFF` | البطاقات والقوائم |
| `surfaceElevated` | `#231C19` | `#F2ECE4` | الأشرطة الثابتة وشرائح الإحصاء |
| `border` | `#2E2521` | `#E5DDD3` | حدود `1dp` نظيفة بدون ضبابية ثقيلة |
| `send` | `#EB5A28` | `#D14313` | **جمرة العنقاء** — الإرسال والعناصر النشطة |
| `receive` | `#E5A93C` | `#B87D14` | **عنبر ذهبي** — الاستقبال والتفاصيل الثانوية |
| `success` | `#34C77B` | `#168A4E` | اكتمال النقل ومؤشر الجاهزية |
| `error` | `#F04438` | `#C81E1E` | الأخطاء وإلغاء النقل |

---

## 📦 تحميل التطبيق (Download)

حمّل أحدث إصدار مباشرة من صفحة **[GitHub Releases](https://github.com/qugoba/Zajel/releases/latest)**:

- **`zajel-v1.0.0-arm64-v8a-debugsigned.apk`** — للهواتف الحديثة 64-bit (**الموصى به لمعظم الأجهزة**).
- **`zajel-v1.0.0-armeabi-v7a-debugsigned.apk`** — للهواتف الأقدم 32-bit.
- **`zajel-v1.0.0-x86_64-debugsigned.apk`** — للمحاكيات وأجهزة x86_64.

> **ملاحظة:** يتطلب التطبيق Android 8.0 (API 26) أو أحدث.

---

## 🛠️ البناء والتطوير (Build & Test)

```bash
# 1. تثبيت الحزم
flutter pub get

# 2. التحليل الساكن (0 أخطاء / 0 تحذيرات)
flutter analyze

# 3. تشغيل الاختبارات (451+ اختبار يشمل الأمان والبروتوكول والواجهات)
flutter test -j 4

# 4. بناء نسخ Release مقسمة لكل معمارية (Split per ABI)
flutter build apk --split-per-abi --release
dart run tool/dist_apks.dart
```

عند تعديل عقود المنصة الأصلية في `pigeons/platform_api.dart`:

```bash
dart run pigeon --input pigeons/platform_api.dart
```

---

## 📚 الوثائق المرجعية

| الملف | الوصف |
| --- | --- |
| [`CLAUDE.md`](CLAUDE.md) | البنية المعمارية والقواعد الصارمة (TLS فقط، صفر تتبع، مسار البيانات الأصلي، ARB) |
| [`docs/SPEC.md`](docs/SPEC.md) | معايير القبول لكل مرحلة من مراحل التطوير |
| [`docs/ZAJEL_EXTENSIONS.md`](docs/ZAJEL_EXTENSIONS.md) | إضافات زاجل للسرعة والاستئناف فوق بروتوكول LocalSend v2.1 |
| [`docs/TRANSPORTS.md`](docs/TRANSPORTS.md) | آلية عمل نقطة الاتصال، اقتران QR، و Wi-Fi Direct |
| [`docs/BENCHMARKS.md`](docs/BENCHMARKS.md) | قياسات السرعة الحقيقية بين الهواتف |
| [`docs/TESTING.md`](docs/TESTING.md) | دليل الاختبار اليدوي على جهازين |
| [`docs/PRIVACY_POLICY.md`](docs/PRIVACY_POLICY.md) | سياسة الخصوصية (كل شيء يبقى على جهازك) |
| [`docs/design/DESIGN.md`](docs/design/DESIGN.md) | مواصفات نظام التصميم والشاشات الثمانية |
| [`docs/NAWAT_ROADMAP.md`](docs/NAWAT_ROADMAP.md) | خارطة الطريق ضمن منظومة نواة |

---

## 🌍 English Overview

**Zajel** is an open-source, offline, zero-telemetry P2P file transfer app built with **Flutter** and **Kotlin** under the **NAWAT-ORG / Phoenix Team** umbrella.

- **LocalSend v2.1 compatible** + native Kotlin TLS data path achieving **34+ MB/s** over 5 GHz Wi-Fi Direct.
- **Zero servers, zero accounts, zero analytics:** verified automatically by [`test/security_audit_test.dart`](test/security_audit_test.dart) (`usesCleartextTraffic="false"`, no FileProvider, no forbidden permissions, no external URLs).
- **Cross-platform ready:** Android (API 26+) and Desktop (Windows / Linux / macOS) responsive layouts, with Arabic (RTL) and English localization.

---

<div align="center">
  <sub>Built with ❤️ under <strong>NAWAT-ORG · Phoenix Team</strong> · Licensed under <a href="LICENSE">MIT</a></sub>
</div>
