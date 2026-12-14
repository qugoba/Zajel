// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get appName => 'زاجل';

  @override
  String get send => 'إرسال';

  @override
  String get receive => 'استقبال';

  @override
  String get recentTransfers => 'آخر عمليات النقل';

  @override
  String get noRecentTransfers => 'لا توجد عمليات نقل بعد';

  @override
  String get comingSoon => 'قريباً';

  @override
  String get showQr => 'عرض QR';

  @override
  String get scanQr => 'مسح QR';

  @override
  String get filePickerTitle => 'اختيار الملفات';

  @override
  String get tabPhotos => 'الصور';

  @override
  String get tabVideos => 'الفيديو';

  @override
  String get tabApps => 'التطبيقات';

  @override
  String get tabFiles => 'الملفات';

  @override
  String sendCount(int count) {
    return 'إرسال ($count)';
  }

  @override
  String get discoveryTitle => 'الأجهزة القريبة';

  @override
  String get qrShowTitle => 'عرض رمز QR';

  @override
  String get qrScanTitle => 'مسح رمز QR';

  @override
  String get transferTitle => 'جاري النقل';

  @override
  String get cancel => 'إلغاء';

  @override
  String get doneTitle => 'تم النقل';

  @override
  String get openFiles => 'فتح الملفات';

  @override
  String get sendMore => 'إرسال المزيد';

  @override
  String get settingsTitle => 'الإعدادات';

  @override
  String get deviceName => 'اسم الجهاز';

  @override
  String get downloadFolder => 'مجلد التنزيل';

  @override
  String get language => 'اللغة';

  @override
  String get languageArabic => 'العربية';

  @override
  String get languageEnglish => 'English';

  @override
  String get theme => 'المظهر';

  @override
  String get themeDark => 'داكن';

  @override
  String get themeLight => 'فاتح';

  @override
  String get themeSystem => 'حسب النظام';

  @override
  String get securityPin => 'رمز الأمان (PIN)';

  @override
  String get device => 'الجهاز';

  @override
  String get unavailable => 'غير متاح';

  @override
  String get searchingDevices => 'جاري البحث عن أجهزة قريبة…';

  @override
  String get noDevicesFound =>
      'لم يتم العثور على أجهزة. تأكد أن الجهاز الآخر على نفس شبكة الواي فاي ومفتوح عليه زاجل أو LocalSend.';

  @override
  String get searchAgain => 'إعادة البحث';

  @override
  String readyToReceive(String name) {
    return 'جاهز للاستقبال باسم $name';
  }

  @override
  String get preparingFiles => 'جاري تحضير الملفات…';

  @override
  String appInParts(int count) {
    return 'مقسّم إلى $count أجزاء. قد يحتاج الطرف الآخر تطبيقاً لتثبيت التطبيقات المقسّمة.';
  }

  @override
  String get chooseFiles => 'اختر ملفات';

  @override
  String get noFilesSelected => 'لم تختر أي ملف بعد';

  @override
  String get pickFilesFirst => 'اختر ملفات أولاً';

  @override
  String get incomingTitle => 'طلب استلام ملفات';

  @override
  String incomingBody(String sender, int count, String size) {
    return '$sender يريد إرسال $count ملف ($size)';
  }

  @override
  String get accept => 'قبول';

  @override
  String get decline => 'رفض';

  @override
  String get declinedByReceiver => 'رفض الجهاز الآخر الطلب';

  @override
  String get stopTransferTitle => 'إيقاف النقل؟';

  @override
  String get stopTransferBody => 'النقل ما زال جارياً. إذا خرجت الآن سيتوقف.';

  @override
  String get stopTransferConfirm => 'إيقاف النقل';

  @override
  String get keepTransferring => 'متابعة النقل';

  @override
  String get receiverBusy =>
      'الجهاز الآخر مشغول بنقل آخر الآن. انتظر حتى ينتهي ثم حاول من جديد.';

  @override
  String get serviceFailed =>
      'تعذّر تشغيل خدمة النقل، فلا يمكن الإرسال ولا الاستقبال الآن. أغلق التطبيقات المشابهة ثم أعد المحاولة.';

  @override
  String get tryAgain => 'حاول مرة ثانية';

  @override
  String get chooseAnotherDevice => 'اختر جهازاً آخر';

  @override
  String get receiverNoSpace =>
      'لا توجد مساحة كافية على الجهاز الآخر لهذه الملفات.';

  @override
  String get sendFailed => 'فشل الإرسال';

  @override
  String get settingsWaitForTransfer =>
      'يوجد نقل جارٍ الآن. غيّر هذا الإعداد بعد انتهائه، لأن تغييره يوقف النقل.';

  @override
  String get sendFailedGeneric =>
      'فشل الإرسال. حاول مرة أخرى، وإن تكرر فصدّر السجل من الإعدادات.';

  @override
  String get sendInterrupted =>
      'انقطع الاتصال أثناء الإرسال. قرّب الجهازين من بعض ثم حاول مرة أخرى.';

  @override
  String get sendRefused =>
      'لم يقبل الجهاز الآخر الطلب، ربما لأن الرمز انتهى. افتح شاشة الاستقبال عليه من جديد ثم أعد المحاولة.';

  @override
  String get sendDamaged =>
      'وصل ملف بشكل مختلف عن الأصل، فلم يُحفظ. حاول مرة أخرى.';

  @override
  String get enterPin => 'أدخل رمز PIN';

  @override
  String get pinRequiredHint => 'الجهاز الآخر يطلب رمز PIN';

  @override
  String get ok => 'موافق';

  @override
  String sendingTo(String name) {
    return 'الإرسال إلى $name';
  }

  @override
  String get homeReadyTitle => 'جاهز للإرسال والاستقبال';

  @override
  String get homeReadySubtitle => 'شبكة محلية مباشرة • بدون إنترنت أو إعلانات';

  @override
  String get sendSubtitle => 'صور، فيديو، مستندات وتطبيقات بسرعة عالية';

  @override
  String get receiveSubtitle =>
      'استقبال الملفات من الأجهزة القريبة بدون إنترنت';

  @override
  String get directLink => 'رابط مباشر';

  @override
  String get directLinkSub => 'مشاركة عبر المتصفح';

  @override
  String get qrTile => 'رمز QR';

  @override
  String get qrTileSub => 'اتصال سريع';

  @override
  String get historyClear => 'مسح';

  @override
  String get directionSent => 'أُرسل';

  @override
  String get directionReceived => 'استُلم';

  @override
  String get pickPhotos => 'اختيار صور';

  @override
  String get pickVideos => 'اختيار فيديو';

  @override
  String get appsLoading => 'جاري تحميل التطبيقات…';

  @override
  String get appsNone => 'لا توجد تطبيقات';

  @override
  String get appsUnsupported => 'اختيار التطبيقات متاح على أندرويد فقط';

  @override
  String selectedItems(int count) {
    return '$count عناصر محددة';
  }

  @override
  String readyToSendSize(String size) {
    return 'جاهز للإرسال • $size';
  }

  @override
  String get clearSelection => 'إلغاء التحديد';

  @override
  String get searchingNearby => 'البحث عن أجهزة مجاورة…';

  @override
  String foundCount(int count) {
    return 'تم العثور على $count';
  }

  @override
  String get discoveryTip =>
      'تأكد من فتح زاجل على الجهاز الآخر، أو أبقِ على هذه الشاشة للاتصال الفوري بدون إنترنت.';

  @override
  String get etaLabel => 'الوقت المتبقي';

  @override
  String get transferredSoFar => 'المنقول حتى الآن';

  @override
  String get overallProgress => 'التقدم الإجمالي';

  @override
  String fileListTitle(int count) {
    return 'قائمة الملفات ($count)';
  }

  @override
  String get fileDone => 'تم النقل بنجاح';

  @override
  String get fileWaiting => 'قيد الانتظار';

  @override
  String get fileSending => 'جاري الإرسال';

  @override
  String get fileReceiving => 'جاري الاستقبال';

  @override
  String etaSeconds(int s) {
    return '$s ث';
  }

  @override
  String etaMinutes(int m, int s) {
    return '$m د $s ث';
  }

  @override
  String etaHours(int h, int m) {
    return '$h س $m د';
  }

  @override
  String get connectedTo => 'متصل مع الجهاز';

  @override
  String get webShareTitle => 'المشاركة عبر المتصفح';

  @override
  String get webShareIntro =>
      'لجهاز ما عنده زاجل (كمبيوتر، آيفون، تلفاز…). متصفحه يحمّل الملفات مباشرة من هذا الهاتف عبر الواي فاي. لا يمرّ شيء عبر الإنترنت ولا يحتاج اتصالاً بالإنترنت. امسح الرمز أو افتح الرابط من متصفح ذلك الجهاز. ويستطيع أيضاً إرسال ملفات إلى هذا الهاتف.';

  @override
  String get webShareWarning =>
      'هذه الصفحة غير مشفّرة (HTTP). استخدمها فقط على شبكة تثق بها، ولا ترسل ملفات حساسة.';

  @override
  String get webShareStart => 'تشغيل المشاركة';

  @override
  String get webShareStop => 'إيقاف المشاركة';

  @override
  String get webShareRunning =>
      'المشاركة تعمل. أي شخص يملك هذا الرابط على الشبكة يستطيع فتح الصفحة.';

  @override
  String webShareFiles(int count) {
    return 'ملفات متاحة للتنزيل: $count';
  }

  @override
  String get webPageTitle => 'زاجل';

  @override
  String get webPageWarning =>
      'هذه الصفحة غير مشفّرة. استخدمها على شبكة تثق بها فقط.';

  @override
  String get webPageDownloads => 'تنزيل من هذا الجهاز';

  @override
  String get webPageUploads => 'إرسال إلى هذا الجهاز';

  @override
  String get webPageChoose => 'اختر ملفات';

  @override
  String get webPageSend => 'إرسال';

  @override
  String get webPageWaiting => 'بانتظار موافقة الجهاز الآخر…';

  @override
  String get webPageDone => 'تم الإرسال';

  @override
  String get webPageDeclined => 'رفض الجهاز الآخر الطلب';

  @override
  String get webPageBusy => 'الجهاز مشغول بنقل آخر، حاول بعد قليل';

  @override
  String get webPageFailed => 'فشل الإرسال';

  @override
  String get webPagePin => 'أدخل رمز PIN';

  @override
  String get webPageNoFiles => 'لا توجد ملفات للتنزيل';

  @override
  String get receivingTitle => 'جاري الاستقبال';

  @override
  String get receivedTitle => 'تم الاستقبال';

  @override
  String get receiveCancelled => 'أُلغي النقل';

  @override
  String get receivingFrom => 'من الجهاز';

  @override
  String get fileSaving => 'جاري الحفظ…';

  @override
  String get fileSaved => 'تم الحفظ';

  @override
  String get openFile => 'فتح';

  @override
  String get savedWhere =>
      'تُحفظ الصور في Pictures والفيديو في Movies والصوت في Music وباقي الملفات في Download، داخل مجلد Zajel.';

  @override
  String get savedInAppFolder =>
      'حُفظت الملفات في مجلد التطبيق (أندرويد 9 وما قبله).';

  @override
  String wifiLine(String info) {
    return 'الواي فاي: $info';
  }

  @override
  String get slowLinkHint =>
      'السرعة منخفضة لأن الراوتر يحدّ النقل بين الأجهزة. اطلب من الطرف الآخر أن يضغط «استقبال» ثم أرسل من جديد: ينتقل النقل تلقائياً إلى اتصال مباشر سريع.';

  @override
  String get deviceGone => 'هذا الجهاز لم يعد متاحاً. ابحث من جديد.';

  @override
  String get joinManually => 'الانضمام يدوياً';

  @override
  String get joinManuallyIntro =>
      'افتح إعدادات الواي فاي واتصل بهذه الشبكة، ثم ارجع واضغط «اتصلت».';

  @override
  String get joinPassword => 'كلمة السر';

  @override
  String get joinConnected => 'اتصلت';

  @override
  String get copy => 'نسخ';

  @override
  String get mediaDenied => 'نحتاج إذن الوصول إلى الصور والفيديو لعرضها هنا.';

  @override
  String get mediaAllow => 'السماح بالوصول';

  @override
  String get mediaOpenSettings => 'فتح الإعدادات';

  @override
  String get mediaLimited =>
      'سمحت بجزء من الصور فقط. يمكنك تغيير ذلك من الإعدادات.';

  @override
  String get mediaEmpty => 'لا توجد عناصر';

  @override
  String get mediaUnsupported =>
      'عرض الصور والفيديو متاح على أندرويد وآيفون فقط. استخدم تبويب الملفات.';

  @override
  String get mediaUnreadable => 'تعذّر قراءة هذا الملف';

  @override
  String get filesAndroidNote =>
      'لا يسمح أندرويد للتطبيقات بعرض كل الملفات تلقائياً. اختر الملفات من مدير الملفات.';

  @override
  String get reviewSelection => 'مراجعة المحدد';

  @override
  String get qrShowLanNote =>
      'جهاز على نفس الواي فاي؟ يكفي أن يضغط المرسل على اسم هذا الجهاز، وسينتقل تلقائياً إلى الاتصال المباشر السريع بدون مسح الرمز.';

  @override
  String get qrShowIntro =>
      'اطلب من الجهاز الآخر مسح هذا الرمز. سيتصل بهذا الجهاز مباشرة بدون إنترنت أو راوتر.';

  @override
  String get qrPinLabel => 'رمز PIN';

  @override
  String get qrNetworkLabel => 'الشبكة';

  @override
  String get qrStarting => 'جاري تجهيز الاتصال…';

  @override
  String get qrScanHint => 'وجّه الكاميرا نحو رمز QR المعروض على الجهاز الآخر';

  @override
  String get qrInvalid => 'هذا الرمز ليس رمز زاجل';

  @override
  String get qrConnecting => 'جاري الاتصال بالجهاز…';

  @override
  String get cameraDenied =>
      'تم رفض إذن الكاميرا. اسمح بالوصول إلى الكاميرا لمسح الرمز.';

  @override
  String get retry => 'إعادة المحاولة';

  @override
  String get tfPermission =>
      'اسمح بإذن «الأجهزة القريبة» (أو «الموقع» على أندرويد 12 وما قبله) ثم أعد المحاولة.';

  @override
  String get tfLocation =>
      'شغّل خدمة الموقع في الجهاز، فهي مطلوبة على أندرويد 12 وما قبله.';

  @override
  String get tfWifi => 'شغّل الواي فاي (لا يلزم الاتصال بشبكة).';

  @override
  String get tfUnsupported => 'هذا الجهاز لا يدعم هذه الميزة.';

  @override
  String get tfBusy =>
      'الواي فاي مشغول. أوقف نقطة الاتصال الخاصة بالجوال أو أي اتصال Wi-Fi Direct ثم حاول مجدداً.';

  @override
  String get tfTimeout =>
      'انتهت مهلة الاتصال. قرّب الجهازين من بعض وحاول مرة أخرى.';

  @override
  String get tfFailed => 'تعذّر إنشاء الاتصال.';

  @override
  String get tfHotspotStopped =>
      'توقفت الشبكة التي أنشأها هذا الجهاز للرمز، ربما لأن الواي فاي أُطفئ. اضغط إعادة المحاولة لإنشاء رمز جديد.';

  @override
  String get suggestQr => 'لم نجد أجهزة. جرّب رمز QR للاتصال بدون راوتر.';

  @override
  String get wifiDirect => 'Wi-Fi Direct';

  @override
  String get directSearch => 'البحث عبر Wi-Fi Direct';

  @override
  String get directVisible => 'إظهار هذا الجهاز عبر Wi-Fi Direct';

  @override
  String get directVisibleOn => 'هذا الجهاز ظاهر عبر Wi-Fi Direct';

  @override
  String get directStop => 'إيقاف الظهور';

  @override
  String get directBadge => 'مباشر';

  @override
  String get directNone => 'لم يُعثر على أجهزة عبر Wi-Fi Direct';

  @override
  String get exportLogs => 'تصدير السجل';

  @override
  String get exportLogsSub =>
      'ملف نصي محلي بدون أسماء ملفات أو رموز أو بيانات شخصية. يُحفظ حيث تختار.';

  @override
  String get clearLogs => 'مسح السجل';

  @override
  String get logsSaved => 'تم حفظ السجل';

  @override
  String get logsEmpty => 'السجل فارغ';

  @override
  String get logsExportFailed => 'تعذّر حفظ السجل';

  @override
  String get defaultValue => 'الافتراضي';

  @override
  String get editDeviceName => 'تعديل اسم الجهاز';

  @override
  String get save => 'حفظ';

  @override
  String get chooseFolder => 'اختيار مجلد';

  @override
  String get downloadFolderFixed =>
      'على أندرويد تُحفظ الملفات في مجلد التطبيق.';

  @override
  String get downloadFolderPublic =>
      'الصور / الفيديو / الصوت / التنزيلات ← Zajel';

  @override
  String get pinNotSet => 'بدون رمز';

  @override
  String get pinDialogHint =>
      'من 4 إلى 8 أرقام. يُطلب من الجهاز المرسل قبل إرسال أي ملف.';

  @override
  String get pinInvalid => 'يجب أن يكون الرمز من 4 إلى 8 أرقام';

  @override
  String get clearPin => 'إزالة الرمز';

  @override
  String get transferNotification => 'جاري نقل الملفات…';

  @override
  String get benchmarkTitle => 'اختبار السرعة';

  @override
  String get benchmarkIntro =>
      'يرسل بيانات تجريبية إلى جهاز زاجل آخر بدون حفظ أي ملف، ويقيس السرعة وزمن الاتصال واستهلاك المعالج. يعمل مع زاجل فقط.';

  @override
  String get benchmarkRun => 'ابدأ الاختبار';

  @override
  String get benchmarkSize => 'حجم البيانات';

  @override
  String get benchmarkConnect => 'زمن الاتصال';

  @override
  String get benchmarkCpu => 'المعالج';

  @override
  String get benchmarkNoPeer => 'اختر جهاز زاجل قريب لبدء الاختبار';

  @override
  String get benchmarkFailed =>
      'فشل الاختبار. تأكد أن الجهاز الآخر يشغّل زاجل وليس تطبيقاً آخر.';

  @override
  String get benchmarkRunning => 'جاري الاختبار…';

  @override
  String filesCount(int count) {
    return '$count ملف';
  }

  @override
  String get brandSignature => 'نواة · فريق فينكس';

  @override
  String brandVersion(String version) {
    return 'الإصدار $version';
  }
}
