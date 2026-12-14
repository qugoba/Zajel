# خريطة طريق زاجل (Zajel · مظلة نواة `NAWAT-ORG`)

هذا المستند يوثّق حالة تنفيذ دفعات التطوير الخاصة بمشروع **زاجل (Zajel)** تحت مظلة **نواة (`NAWAT-ORG`)**.

## القواعد الهندسية الثابتة
- **صفر تتبع أو خوادم خارجية:** لا إعلانات، لا Analytics، لا ML Kit / Firebase / datatransport (محروس بـ `test/security_audit_test.dart`).
- **أمان النقل:** TLS دائماً مع التحقق من بصمة SHA-256، باستثناء صفحة مشاركة المتصفح الاختيارية مع تحذير صريح. لا `FileProvider` مكشوف ولا `grantUriPermissions`.
- **مسار البيانات:** Pigeon فقط (`pigeons/platform_api.dart`)، مسار استقبال Kotlin أصلي (`NativeDataServer.kt`) عبر `FileChannel`، ولا يُحمّل أي ملف كامل في الذاكرة.
- **التوطين والتصميم:** العربية أولاً (RTL) مع الإنجليزية عبر ملفات ARB، والألوان عبر `ThemeData`.
- **التوافق السلكي:** الحفاظ الدائم على التوافق مع تطبيقات LocalSend v2.1 الرسمية.

## حالة الدفعات

| الدفعة | النطاق | الحالة |
| --- | --- | --- |
| **الدفعة 1** | معرّف `io.github.nawat_org.zajel`، إزالة كتلة Google `dependency info` (`includeInApk=false`)، تقسيم `--split-per-abi` مع `tool/dist_apks.dart`، وقواعد `proguard-rules.pro` | ✅ مكتملة |
| **الدفعة 2** | إغلاق `E2`, `E3`, `E5`, `E6`, `E7`, `E8`, `E9` من `docs/AUDIT.md` | ✅ مكتملة |
| **الدفعة 3** | `E1`: اكتشاف **mDNS** (`_localsend._tcp`) بالتوازي مع UDP Multicast + فحص احتياطي للشبكة الفرعية (Subnet Probe) | ✅ مكتملة |
| **الدفعة 4** | `B7` (طابور قطع مشترك عبر الملفات)، `B2` (إرسال خارج الـ UI Isolate)، `B3` (كتابة مباشرة إلى `MediaStore` على Android 10+)، و `C2` (منتقي ملفات أصلي عبر `ACTION_OPEN_DOCUMENT` دون نسخ للكاش) | ✅ مكتملة |
| **الدفعة 5** | `A8` (استئناف عبر الجلسات لمدة 24 ساعة)، `A6` (أزرار قبول/رفض في إشعار الاستلام)، وتجهيز المرحلة 4 (سطح المكتب) والمرحلة 6 (iOS) | ✅ مكتملة |

## جاهزية سطح المكتب (المرحلة 4) و iOS (المرحلة 6)
- **سطح المكتب (Windows / Linux / macOS):**
  - إطار عرض متجاوب في `lib/app.dart` يوسّط الواجهة بعمود متوازن (`maxWidth: 760`) على النوافذ العريضة (`> 900dp`) مع الحفاظ على العرض الكامل للهواتف.
  - الإرسال في `Isolate` خلفي (`uploadInIsolate`)، اكتشاف موازٍ بـ UDP Multicast + mDNS + Subnet Probe، واختيار مجلد حفظ مخصص من الإعدادات.
  - البناء: `flutter build windows --release` أو `flutter build linux --release` أو `flutter build macos --release`.
- **iOS (المرحلة 6 — على macOS / السحابة):**
  - مجلد `ios/` مُحافظ عليه نظيفاً تماماً بدون أي كود Swift مخصص حتى مرحلة البناء على macOS (التزاماً باختبار `test/security_audit_test.dart`).
  - جميع مسارات البروتوكول، التشفير، mDNS، والـ Isolate تعمل بكود Dart خالص جاهز للتشغيل على iOS فور تفعيل أذونات الشبكة المحلية (`NSLocalNetworkUsageDescription` و `NSBonjourServices` لـ `_localsend._tcp`).
