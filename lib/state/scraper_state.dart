import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/task_handler.dart';
import '../core/text_utils.dart';
import '../models/job_meta.dart';
import '../models/lead.dart';
import '../scraper/maps_client.dart';
import '../scraper/maps_webview_scanner.dart';
import '../scraper/site_scanner.dart';
import 'place_cache.dart';

/// إصدار التطبيق — يظهر بالتقرير والشاشة الرئيسية。
const String kAppVersion = '1.6.2';

/// ثوابت التقدير (بند 3.1) — مكان واحد.
const double kEstDetailSecs = 18;
const double kEstSiteSecs = 1.3;
const double kEstDeepSecs = 20;
const int kHourlyPages = 40;

/// نطاق تقدير الوقت (بند 3.2): low ≤ high دائماً.
class Estimate {
  final Duration low;
  final Duration high;
  const Estimate(this.low, this.high);
}

/// وقت جاهزية الاستئناف بعد حصة التفاصيل (بند 2.3).
/// [detailTimes] بالمللي ثانية — نفس وحدة _recordDetail.
DateTime resumeAtFrom(List<int> detailTimes) =>
    DateTime.fromMillisecondsSinceEpoch(
        (detailTimes.isEmpty ? 0 : detailTimes.reduce((a, b) => a > b ? a : b)) +
            60 * 60 * 1000);

/// تقدير الوقت المتبقي (بند 3.2) — دالة نقية قابلة للاختبار.
/// ترجع null قبل معرفة عدد الشركات ([leadsCount] ≤ 0).
/// القيم المعايَرة ([detailSecs] و[siteSecs] و[deepSecs]) تُمرَّر من
/// المتوسط المتحرك بعد 5 عينات، وإلا تُستخدم الثوابت.
Estimate? estimateRemaining({
  required int leadsCount,
  int detailRemaining = 0,
  int siteRemaining = 0,
  int deepRemaining = 0,
  double detailSecs = kEstDetailSecs,
  double siteSecs = kEstSiteSecs,
  double deepSecs = kEstDeepSecs,
  int hourlyPages = kHourlyPages,
}) {
  if (leadsCount <= 0) return null;
  final pages = hourlyPages <= 0 ? 1 : hourlyPages;
  // انتظار الحصة: كل 40 صفحة تفاصيل ≈ 60 دقيقة انتظار (بند 3.2).
  final totalSecs = detailRemaining * detailSecs +
      (detailRemaining / pages) * 60 * 60 +
      siteRemaining * siteSecs +
      deepRemaining * deepSecs;
  return Estimate(
    Duration(milliseconds: (totalSecs * 0.7 * 1000).round()),
    Duration(milliseconds: (totalSecs * 1.3 * 1000).round()),
  );
}

/// الحد الأقصى للمهام المحفوظة (المنتهية وغير المكتملة معاً) — كل مهمة
/// بتخزّن نتائجها كاملة بملف. لا يُحذف أي مهمة تلقائياً أبداً — المستخدم
/// يحذف يدوياً من البطاقات أو "النتائج المحفوظة".
const int kMaxSavedJobs = 20;

/// عدد عمال فحص المواقع المتوازيين (فحص HTTP فقط — الفحص العميق متسلسل).
const int kSiteScanWorkers = 8;

/// هل فشل تحديد المدينة فعلاً؟ (التحذير يظهر فقط عند الفشل الحقيقي،
/// فالحجم "صغير" يولّد نقطة واحدة دائماً حتى لو نجح التحديد).
bool cityNotFound(String city, List<double>? center) =>
    city.isNotEmpty && center == null;

/// اسم حالة الفحص بالعربي حسب النتيجة (الإيميل) — قابل للاختبار.
/// القيمة المحفوظة بـfetchStatus تبقى بالإنجليزي.
String scanStatusLabel(Lead lead) {
  switch (lead.fetchStatus) {
    case 'http':
      return lead.emails.isNotEmpty ? 'وُجد إيميل' : 'بلا إيميل بالموقع';
    case 'deep':
      return 'فحص عميق';
    case 'error':
      return 'تعذّر فتح الموقع';
    case 'no_website':
      return 'بدون موقع';
    case 'social_only':
      return 'سوشيال فقط';
    default:
      return lead.fetchStatus;
  }
}

/// حدث بالسجل المباشر: وقت + مرحلة + مستوى + رسالة + رموز نتيجة.
class LogEntry {
  final DateTime time;
  final String phase; // prep | search | details | scan | done | system
  final String level; // info | success | warn | error
  final String message;
  final List<String> chips;
  LogEntry(this.time, this.phase, this.level, this.message,
      [this.chips = const []]);

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'phase': phase,
        'level': level,
        'message': message,
        'chips': chips,
      };

  factory LogEntry.fromJson(Map<String, dynamic> j) => LogEntry(
        DateTime.tryParse((j['time'] ?? '').toString()) ?? DateTime.now(),
        (j['phase'] ?? 'system').toString(),
        (j['level'] ?? 'info').toString(),
        (j['message'] ?? '').toString(),
        [for (final c in ((j['chips'] ?? []) as List)) c.toString()],
      );
}

class ScrapeSettings {
  // الحماية من الحظر
  int delayMinMs = 2000;
  int delayMaxMs = 6000;
  int breakEvery = 15;
  int hourlyDetailLimit = 40;

  // الأساسي
  int maxSites = 200;
  bool scanSites = true;
  bool withSocials = true;

  // متقدم
  bool deepScan = true;
  bool debugMode = true;

  /// 'auto' | 'ar' | 'en' | '' — passed to Google as `hl`. Empty means the
  /// WebView and the IP decide, which is the safest fingerprint.
  String language = '';

  /// Grid order: 'snake' walks the areas row by row (spatially adjacent, like
  /// a person panning the map). 'random' keeps the old random order.
  String gridOrder = 'snake';

  /// What to do when the results list does not render for an area:
  /// 'once' = wait and retry the same area once (previous behaviour),
  /// 'twice' = two retries, 'skip' = move to the next area, 'stop' = halt.
  String noFeedAction = 'once';


  /// Adds an invisible right-to-left mark before phone numbers in the CSV so
  /// Excel/Sheets keep the "+" and leading zeros. Turn it off when the numbers
  /// are fed to another tool.
  bool csvPhoneMark = true;

  /// مفتاح الدولة للأرقام المحلية (مثل 966 أو 970) — يُستخدم لزر الواتساب.
  String phoneCountryCode = '';

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      delayMinMs = p.getInt('delayMinMs') ?? delayMinMs;
      delayMaxMs = p.getInt('delayMaxMs') ?? delayMaxMs;
      breakEvery = p.getInt('breakEvery') ?? breakEvery;
      hourlyDetailLimit = p.getInt('hourlyDetailLimit') ?? hourlyDetailLimit;
      maxSites = p.getInt('maxSites') ?? maxSites;
      scanSites = p.getBool('scanSites') ?? scanSites;
      withSocials = p.getBool('withSocials') ?? withSocials;
      deepScan = p.getBool('deepScan') ?? deepScan;
      debugMode = p.getBool('debugMode') ?? debugMode;
      language = p.getString('language') ?? language;
      gridOrder = p.getString('gridOrder') ?? gridOrder;
      noFeedAction = p.getString('noFeedAction') ?? noFeedAction;
      csvPhoneMark = p.getBool('csvPhoneMark') ?? csvPhoneMark;
      phoneCountryCode = p.getString('phoneCountryCode') ?? phoneCountryCode;
      if (delayMaxMs < delayMinMs) delayMaxMs = delayMinMs;
      // تحصين بيانات (بند 5.4): قيم محفوظة فاسدة لا تعطّل الإعدادات.
      maxSites = max(1, maxSites);
      if (!const ['', 'ar', 'en'].contains(language)) language = '';
      if (gridOrder != 'random') gridOrder = 'snake';
      if (!const ['once', 'twice', 'skip', 'stop'].contains(noFeedAction)) {
        noFeedAction = 'once';
      }
    } catch (_) {}
  }

  Future<void> save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt('delayMinMs', delayMinMs);
      await p.setInt('delayMaxMs', delayMaxMs);
      await p.setInt('breakEvery', breakEvery);
      await p.setInt('hourlyDetailLimit', hourlyDetailLimit);
      await p.setInt('maxSites', maxSites);
      await p.setBool('scanSites', scanSites);
      await p.setBool('withSocials', withSocials);
      await p.setBool('deepScan', deepScan);
      await p.setBool('debugMode', debugMode);
      await p.setString('language', language);
      await p.setString('gridOrder', gridOrder);
      await p.setString('noFeedAction', noFeedAction);
      await p.setBool('csvPhoneMark', csvPhoneMark);
      await p.setString('phoneCountryCode', phoneCountryCode);
    } catch (_) {}
  }
}

/// حالة التطبيق: يشغّل المهمة ويحدّث التقدم والنتائج.
class ScraperState extends ChangeNotifier {
  final ScrapeSettings settings = ScrapeSettings();
  final PlaceCache _cache = PlaceCache();

  final List<Lead> leads = [];
  bool running = false;
  bool cancelled = false;
  String status = 'جاهز للبدء';
  String phaseLabel = '';
  double progress = 0;
  String? lastError;
  String debugReport = '';
  String lastPageType = '';
  String jobQuery = '';
  String jobCity = '';
  int jobGrid = 1;
  String jobPhase = 'done';
  int jobIndex = 0;

  /// كل المهام المحفوظة + المهمة النشطة (بند 4).
  final List<JobMeta> jobs = [];
  String activeJobId = '';

  /// مجلد مؤقت للاختبارات بدل getApplicationDocumentsDirectory (بند 4).
  @visibleForTesting
  Directory? debugDocsDir;

  Future<Directory> _docsDir() async {
    final d = debugDocsDir;
    if (d != null) return d;
    return getApplicationDocumentsDirectory();
  }

  final Random _rng = Random();
  List<int> _detailTimes = [];
  int _googlePages = 0;
  int _blockStrikes = 0;
  int _probesLeft = 3;
  bool _halted = false;

  /// توقفت المهمة لبلوغ حصة التفاصيل (بند 2.3) — لا يُخلط مع الحظر.
  bool _quotaStopped = false;
  bool _serviceHeld = false;
  Future<void> _saveChain = Future.value();
  DateTime _lastSaveAt = DateTime.fromMillisecondsSinceEpoch(0);

  // --- سجل النشاط المحفوظ لكل مهمة (بند 4) ---
  bool _logDirty = false;
  DateTime _lastLogWriteAt = DateTime.fromMillisecondsSinceEpoch(0);

  // --- تشخيص الخلفية (بند 11) ---
  DateTime? _backgroundAt;
  int lifecycleGaps = 0;
  String lastAbnormalExit = 'none';
  String _abnormalPhase = '';
  Timer? _heartbeat;
  DateTime _lastBeatAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _beatTicks = 0;

  // --- إشعار الخدمة (بند 10) ---
  String _lastPushTitle = '';
  String _lastPushText = '';
  DateTime _lastPushAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// دفع مؤجَّل واحد للإشعار عند تجاوز حد ثانيتين (بند 3.1).
  Timer? _pushTimer;

  /// حالة الإشعار الأمامي (بند 1): unknown | ok | failed: <سبب> | denied.
  String notificationState = 'unknown';
  DateTime? notificationCheckedAt;

  /// سجّل فشل تحديث الإشعار مرة واحدة فقط حتى نجاح جديد (بند 1.4).
  bool _pushFailLogged = false;

  /// Consecutive search areas that showed no result list even after a retry.
  int _noFeedStrikes = 0;

  int get cacheSize => _cache.length;
  int get withPhone => leads.where((l) => l.phone.isNotEmpty).length;
  int get withEmail => leads.where((l) => l.emails.isNotEmpty).length;

  // ------------------------------------------------------------ lifecycle ----

  /// إغلاق آمن (B5): إيقاف كل المؤقتات عند إغلاق الشاشة حتى لا يستمر
  /// `notifyListeners`/دفع الإشعارات بعد dispose. مهمة جارية تُوقف بـ
  /// `stop()` وليس من هنا.
  @override
  void dispose() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _pushTimer?.cancel();
    _pushTimer = null;
    super.dispose();
  }

  /// نبضة القلب (بند 11) — تبدأ عند التشغيل وتُلغى في [dispose] (B5).
  void _startHeartbeat() {
    _lastBeatAt = DateTime.now();
    _beatTicks = 0;
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) => _beat());
  }

  /// دفع مؤجَّل واحد للإشعار بعد [delay] (بند 3.1) — يُستبدل بآخر دائماً
  /// ويُلغى كلياً في [dispose] (B5).
  void _schedulePush(Duration delay) {
    _pushTimer?.cancel();
    _pushTimer = Timer(delay, () {
      _pushTimer = null;
      _pushNotification();
    });
  }

  /// للاختبار فقط (B5): تشغيل المؤقتات كما في التشغيل الحقيقي.
  @visibleForTesting
  void debugStartTimers() {
    _startHeartbeat();
    _schedulePush(const Duration(milliseconds: 1500));
  }

  /// للاختبار فقط (B5): هل ما زال هناك مؤقت نشط؟
  @visibleForTesting
  bool get debugTimersActive =>
      (_heartbeat?.isActive ?? false) || (_pushTimer?.isActive ?? false);

  Future<void> init() async {
    await settings.load();
    await _cache.load();
    await _loadDetailTimes();
    await _migrateLegacyJob();
    await _loadJobs();
    await _checkAbnormalExit();
    await loadJob();
    // تحذيرات ملفات المهام التالفة تُسجَّل بعد تحميل السجل حتى لا تُمسح (بند 1.7).
    for (final w in _jobFileWarnings) {
      _log(w, phase: 'system', level: 'warn');
    }
    _jobFileWarnings.clear();
    // علامة الإغلاق غير الطبيعي (بند 11).
    if (lastAbnormalExit != 'none') {
      _log('⚠️ التطبيق أُغلق بشكل غير طبيعي أثناء ' +
          _phaseName(_abnormalPhase) +
          ' (آخر نشاط: ' +
          lastAbnormalExit +
          ')',
          level: 'warn');
    }
    notifyListeners();
  }

  String _phaseName(String p) {
    switch (p) {
      case 'search':
        return 'البحث';
      case 'enrich':
        return 'جمع التفاصيل';
      case 'scan':
        return 'فحص المواقع';
      case 'done':
        return 'الختام';
      default:
        return p.isEmpty ? 'المهمة' : p;
    }
  }

  void refresh() => _notify();

  Future<void> saveSettings() => settings.save();

  DateTime _lastUiNotify = DateTime.fromMillisecondsSinceEpoch(0);

  void _notify() {
    _pushNotification();
    // بالخلفية: حدّث الواجهة مرة كل 5 ثوانٍ كحد أقصى (بند 5) — الإشعار
    // يبقى محدّثاً دائماً. null (قبل أول إطار) يُعامل كأن التطبيق ظاهر.
    final lc = WidgetsBinding.instance.lifecycleState;
    final background = lc != null && lc != AppLifecycleState.resumed;
    if (background) {
      final now = DateTime.now();
      if (now.difference(_lastUiNotify).inSeconds < 5) return;
      _lastUiNotify = now;
    }
    notifyListeners();
  }

  /// عنوان الإشعار — ثابتة قابلة للاختبار (بند 3.3). حالة الإلغاء تظهر
  /// "أُلغيت" لا "اكتملت ✅" (بند 3.2).
  @visibleForTesting
  static String pushTitleFor({
    required bool running,
    required bool cancelled,
    required bool halted,
    String? lastError,
    double progress = 0,
  }) {
    if (!running) {
      if (cancelled) return 'GM Scraper — أُلغيت';
      if (lastError != null || halted) return 'GM Scraper — متوقفة';
      return 'GM Scraper — اكتملت ✅';
    }
    return 'GM Scraper — ' + (progress * 100).round().toString() + '%';
  }

  /// نص الإشعار — ثابتة قابلة للاختبار (بند 3.3).
  @visibleForTesting
  static String pushBodyFor({
    required bool running,
    required bool cancelled,
    required bool halted,
    String? lastError,
    String status = '',
    int leadsCount = 0,
    int withEmail = 0,
    String extra = '',
  }) {
    final suffix = extra.isEmpty ? '' : ' · ' + extra;
    if (!running) {
      if (cancelled) {
        return 'تم إلغاء المهمة · ' +
            leadsCount.toString() +
            ' نتيجة محفوظة' +
            suffix;
      }
      if (lastError != null || halted) return (lastError ?? status) + suffix;
      return leadsCount.toString() +
          ' نتيجة · ' +
          withEmail.toString() +
          ' إيميل' +
          suffix;
    }
    return status + ' · ' + withEmail.toString() + ' إيميل' + suffix;
  }

  String _pushTitle() => pushTitleFor(
      running: running,
      cancelled: cancelled,
      halted: _halted,
      lastError: lastError,
      progress: progress);

  /// نص الإشعار — [extra] جزء اختياري للوقت المتبقي (بند 6 بمرحلة C2).
  String _pushBody({String extra = ''}) => pushBodyFor(
      running: running,
      cancelled: cancelled,
      halted: _halted,
      lastError: lastError,
      status: status,
      leadsCount: leads.length,
      withEmail: withEmail,
      extra: extra);

  /// إشعار الخدمة الأمامية (بند 10): العنوان نسبة والنص حالة + عدّاد إيميلات.
  /// التحديث فقط عند التغيّر وبحد أقصى كل ثانيتين — الحالة النهائية دائماً.
  Future<void> _pushNotification({String extra = ''}) async {
    // بند 3.4: "باقي ≈ N د" بالإشعار — بعد المعايرة فقط.
    if (extra.isEmpty && calibrated) {
      final est = estimateNow;
      final mins = est == null ? 0 : est.low.inMinutes;
      if (mins > 0) extra = 'باقي ≈ ' + mins.toString() + ' د';
    }
    final title = _pushTitle();
    final text = _pushBody(extra: extra);
    final isFinal = !running;
    final now = DateTime.now();
    if (!isFinal) {
      if (title == _lastPushTitle && text == _lastPushText) return;
      final since = now.difference(_lastPushAt);
      if (since.inMilliseconds < 2000) {
        // لا يُفقد التحديث: مؤقت واحد يدفع القيمة الأحدث بعد انتهاء
        // الثانيتين (بند 3.1) — الحالة النهائية تُلغيه وتُدفع فوراً.
        _schedulePush(Duration(milliseconds: 2000 - since.inMilliseconds));
        return;
      }
    }
    _pushTimer?.cancel();
    _pushTimer = null;
    _lastPushTitle = title;
    _lastPushText = text;
    _lastPushAt = now;
    try {
      final r = await FlutterForegroundTask.updateService(
          notificationTitle: title, notificationText: text);
      notificationCheckedAt = DateTime.now();
      if (r is ServiceRequestFailure) {
        // بند 1.4: سطر واحد عند أول فشل فقط، ولا يتكرر قبل نجاح جديد.
        if (!_pushFailLogged) {
          _pushFailLogged = true;
          // تنظيف السجل: الخدمة تبدأ لاحقاً بشكل طبيعي — ServiceNotStarted
          // يُسجَّل info لا warn، ولا يُسجَّل إطلاقاً قبل بدء المهمة.
          final err = r.error.toString();
          final serviceNotStarted = err.contains('ServiceNotStarted');
          if (running || !serviceNotStarted) {
            _log('🔔 تعذّر تحديث الإشعار: ' + err,
                level: serviceNotStarted ? 'info' : 'warn',
                phase: 'system');
          }
        }
        if (notificationState != 'denied') {
          notificationState = 'failed: ' + r.error.toString();
        }
      } else {
        _pushFailLogged = false;
        if (notificationState != 'denied') notificationState = 'ok';
      }
    } catch (_) {}
  }

  Future<void> _startForeground() async {
    try {
      // بند 2: صلاحية الإشعارات قبل التشغيل — رفضها لا يوقف المهمة.
      var perm = await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted) {
        perm = await FlutterForegroundTask.requestNotificationPermission();
      }
      notificationCheckedAt = DateTime.now();
      if (perm != NotificationPermission.granted) {
        notificationState = 'denied';
        _log('🔔 صلاحية الإشعارات غير ممنوحة — مسموح للتطبيق يشتغل بدون إشعار لكن بدون عدّاد',
            level: 'warn', phase: 'system');
      }
      Object? r;
      if (await FlutterForegroundTask.isRunningService) {
        r = await FlutterForegroundTask.updateService(
            notificationTitle: 'GM Scraper — 0%',
            notificationText: 'جاري جمع البيانات...');
      } else {
        // بند 3.1: serviceTypes غير متوفرة بمكتبة 8.17.0 (مسجّلة بالانحرافات).
        r = await FlutterForegroundTask.startService(
          notificationTitle: 'GM Scraper — 0%',
          callback: startCallback,
          notificationText: 'جاري جمع البيانات...',
        );
      }
      // بند 1: النتيجة تُخزَّن وتُسجَّل بدل تجاهلها بصمت.
      if (r is ServiceRequestFailure) {
        _log('🔔 تعذّر تشغيل الإشعار: ' + r.error.toString(),
            level: 'warn', phase: 'system');
        if (notificationState != 'denied') {
          notificationState = 'failed: ' + r.error.toString();
        }
      } else if (notificationState == 'denied') {
        _log('🔔 الخدمة تعمل بدون إذن إشعار (بلا عدّاد)',
            level: 'warn', phase: 'system');
      } else {
        notificationState = 'ok';
        _log('🔔 الخدمة الأمامية بدأت (الإشعار فعّال)', level: 'info', phase: 'system');
      }
      _serviceHeld = false;
      // بند 1.2: تأكيد أن الخدمة تعمل فعلاً بعد إدعاء النجاح.
      final running = await FlutterForegroundTask.isRunningService;
      _log('🔔 isRunningService=' + running.toString(),
          level: running ? 'info' : 'warn', phase: 'system');
      if (!running && notificationState == 'ok') {
        notificationState = 'failed: isRunningService=false';
        _log('⚠️ الخدمة تقول نجحت لكنها لا تعمل فعلاً', level: 'warn', phase: 'system');
      }
    } catch (e) {
      // بند 1.3: رسالة الفشل تحوي السبب لا نصاً ثابتاً فقط.
      notificationCheckedAt = DateTime.now();
      notificationState = 'failed: ' + e.toString();
      lastError = 'تعذر تشغيل الخدمة الأمامية (' +
          e.toString() +
          ') — قد تتوقف المهمة عند إغلاق التطبيق';
    }
  }

  /// تحويل نتيجة طلب الخدمة إلى نص — قابلة للاختبار بدون جهاز (معايير القبول).
  @visibleForTesting
  static String describeServiceResult(Object? r) {
    if (r is ServiceRequestFailure) return 'failed: ' + r.error.toString();
    return 'ok';
  }

  /// اختبار الإشعار (بند 4): إشعار تجريبي ثم إيقافه — لا يمسّ المهام ولا
  /// يغيّر running.
  Future<String> testNotification() async {
    try {
      var perm = await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted) {
        perm = await FlutterForegroundTask.requestNotificationPermission();
      }
      notificationCheckedAt = DateTime.now();
      if (perm != NotificationPermission.granted) {
        notificationState = 'denied';
        _log('🔔 اختبار الإشعار: الصلاحية مرفوضة', level: 'warn', phase: 'system');
        return '⚠️ الصلاحية مرفوضة';
      }
      Object? r;
      if (await FlutterForegroundTask.isRunningService) {
        r = await FlutterForegroundTask.updateService(
          notificationTitle: 'GM Scraper — اختبار',
          notificationText: 'هذا إشعار تجريبي',
        );
      } else {
        r = await FlutterForegroundTask.startService(
          notificationTitle: 'GM Scraper — اختبار',
          notificationText: 'هذا إشعار تجريبي',
          callback: startCallback,
        );
      }
      await Future.delayed(const Duration(seconds: 8));
      final running = await FlutterForegroundTask.isRunningService;
      String out;
      if (r is ServiceRequestFailure) {
        notificationState = 'failed: ' + r.error.toString();
        out = '❌ فشل: ' + r.error.toString();
      } else if (!running) {
        notificationState = 'failed: isRunningService=false';
        out = '❌ فشل: الخدمة لم تعمل رغم النجاح';
      } else {
        notificationState = 'ok';
        out = '✅ الإشعار اشتغل';
      }
      try {
        final s = await FlutterForegroundTask.stopService();
        if (s is ServiceRequestFailure) {
          _log('🔔 تعذّر إيقاف الخدمة بعد الاختبار: ' + s.error.toString(),
              level: 'warn', phase: 'system');
        }
      } catch (_) {}
      _log('🔔 اختبار الإشعار: ' + out,
          level: out.startsWith('✅') ? 'success' : 'warn', phase: 'system');
      return out;
    } catch (e) {
      notificationCheckedAt = DateTime.now();
      notificationState = 'failed: ' + e.toString();
      final out = '❌ فشل: ' + e.toString();
      _log('🔔 اختبار الإشعار: ' + out, level: 'warn', phase: 'system');
      return out;
    }
  }

  /// لما المهمة تخلص والتطبيق بالخلفية نخلي الإشعار ظاهر بالنتيجة،
  /// وأول ما ترجع للتطبيق منسكّر الخدمة.
  Future<void> onAppResumed() async {
    final bg = _backgroundAt;
    _backgroundAt = null;
    if (bg != null && running) {
      // تنظيف السجل: حدث دورة الحياة العادي لا يُسجَّل إلا أثناء مهمة جارية.
      _log('📱 رجع للمقدمة بعد ' + _fmtDur(DateTime.now().difference(bg)));
    }
    // عند العودة من الخلفية: تحديث فوري واحد للواجهة (بند 5).
    notifyListeners();
    if (_serviceHeld && !running) {
      _serviceHeld = false;
      try {
        final r = await FlutterForegroundTask.stopService();
        if (r is ServiceRequestFailure) {
          _log('🔔 تعذّر إيقاف الخدمة: ' + r.error.toString(),
              level: 'warn', phase: 'system');
        }
      } catch (_) {}
    }
  }

  /// بند 11: سطر دورة الحياة عند الذهاب للخلفية.
  void onAppPaused() {
    _backgroundAt = DateTime.now();
    if (!running) return; // تنظيف السجل: لا ضجيج خارج المهمة
    _log('📱 التطبيق راح للخلفية — المرحلة: ' +
        (phaseLabel.isEmpty ? '—' : phaseLabel));
  }

  String _fmtDur(Duration d) {
    if (d.inHours > 0) {
      return d.inHours.toString() + ' س ' + (d.inMinutes % 60).toString() + ' د';
    }
    if (d.inMinutes > 0) {
      return d.inMinutes.toString() + ' د ' + (d.inSeconds % 60).toString() + ' ث';
    }
    return d.inSeconds.toString() + ' ث';
  }

  /// نبضة القلب (بند 11): كشف تجميد النظام + سطر دوري كل 5 دقائق.
  void _beat() {
    if (!running) return;
    final now = DateTime.now();
    final gap = now.difference(_lastBeatAt);
    _lastBeatAt = now;
    _beatTicks++;
    if (gap.inSeconds > 45) {
      lifecycleGaps++;
      _log('⚠️ تأخر التطبيق ' +
          gap.inSeconds.toString() +
          ' ث — احتمال أن النظام جمّد التطبيق بالخلفية',
          level: 'warn');
    }
    if (_beatTicks % 10 == 0) {
      final mb = (ProcessInfo.currentRss / 1048576).round();
      final lc = WidgetsBinding.instance.lifecycleState;
      final bg = lc != null && lc != AppLifecycleState.resumed;
      _log('💓 يعمل — ' +
          (phaseLabel.isEmpty ? '—' : phaseLabel) +
          ' — ' +
          mb.toString() +
          ' MB — ' +
          (bg ? 'خلفية' : 'مقدمة'));
    }
  }

  // ------------------------------------------------------------------ run ----

  Future<void> run(String query, String city,
      {int grid = 1, String startPhase = 'search', int startIndex = 0}) async {
    if (running || query.trim().isEmpty) return;
    final q = stripInvisible(query);
    final c = stripInvisible(city);
    // سلامة: مهمة غير مكتملة بنفس البحث والمدينة تُكمَّل — لا بطاقة مكررة.
    var isResume = !(startPhase == 'search' && startIndex == 0);
    final existing = findIncompleteJob(q, c);
    if (!isResume && existing != null) {
      await openJob(existing.id);
      startPhase = jobPhase;
      startIndex = jobIndex;
      isResume = true;
    }
    if (!isResume) {
      final created = await createJob(q, c, grid);
      if (!created) {
        status =
            'المهام المحفوظة وصلت الحد ($kMaxSavedJobs) — احذف مهمة من قائمة النتائج المحفوظة أو من البطاقات';
        limitReached = true;
        _notify();
        return;
      }
    } else {
      jobQuery = q;
      jobCity = c;
      jobGrid = grid;
    }
    running = true;
    cancelled = false;
    _halted = false;
    _quotaStopped = false;
    lastError = null;
    _googlePages = 0;
    _blockStrikes = 0;
    _probesLeft = 3;
    // علامة الجريان للإغلاق غير الطبيعي (بند 11).
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('run_active', true);
      await prefs.setString('run_phase', startPhase);
      await prefs.setString('run_at', DateTime.now().toIso8601String());
    } catch (_) {}
    // نبضة القلب (بند 11).
    _startHeartbeat();
    _log('🚀 ' +
        jobQuery +
        (jobCity.isEmpty ? '' : ' — ' + jobCity) +
        ' (شبكة ' + grid.toString() + '×' + grid.toString() + ')', phase: 'prep');
    if (!isResume) {
      debugReport = '';
      lastPageType = '';
    }
    if (settings.debugMode) {
      _debug('GM Scraper v' +
          kAppVersion +
          ' | ' +
          DateTime.now().toString() +
          '\n');
    }
    progress = 0.02;
    phaseLabel = 'تحضير';
    status = 'تحديد موقع المدينة...';
    _notify();
    await _saveJob(startPhase, startIndex);
    await _startForeground();
    try {
      await WakelockPlus.enable();
    } catch (_) {}

    final maps = MapsClient();
    final scanner = SiteScanner();
    _noFeedStrikes = 0;
    _haltedByGoogle = false;
    final browser = MapsBrowser(desktop: true);
    final siteBrowser = MapsBrowser(desktop: false);

    try {
      final order =
          startPhase == 'search' ? 0 : (startPhase == 'enrich' ? 1 : 2);

      if (order == 0) {
        await _phaseSearch(maps, browser, startPhase == 'search' ? startIndex : 0);
        if (!cancelled && !_halted) await _saveJob('enrich', 0);
        _log('انتهى البحث: ' + leads.length.toString() + ' شركة، ابتدأ جمع التفاصيل',
            phase: 'search', level: 'success');
      }
      if (order <= 1 && !cancelled && !_halted && leads.isNotEmpty) {
        await _phaseEnrich(browser);
        if (!cancelled && !_halted) await _saveJob('scan', 0);
        _log('انتهى جمع التفاصيل — ابتدأ فحص المواقع',
            phase: 'details', level: 'success');
      }
      if (order <= 2 &&
          !cancelled &&
          !_halted &&
          settings.scanSites &&
          leads.isNotEmpty) {
        // تحرير متصفح الخرائط الثقيل قبل فحص مواقع الشركات (بند 2).
        await browser.dispose();
        await _phaseScan(scanner, siteBrowser);
      }

      // فحص المواقع لا يخضع لقيود جوجل — يشتغل حتى لو توقفت مرحلة جوجل
      // (حصة/حظر/فشل قائمة)، ويُستثنى إلغاء المستخدم والأخطاء غير المتوقعة.
      if (order <= 2 &&
          _haltedByGoogle &&
          !cancelled &&
          settings.scanSites &&
          leads.isNotEmpty) {
        final savedStatus = status;
        final savedError = lastError;
        _log('🔎 فحص مبكر للمواقع — التفاصيل متوقفة مؤقتاً',
            phase: 'scan', level: 'warn');
        // تحرير متصفح الخرائط الثقيل قبل فحص مواقع الشركات (بند 2).
        await browser.dispose();
        await _phaseScan(scanner, siteBrowser);
        status = savedStatus;
        lastError = savedError;
        await _saveJob(jobPhase, jobIndex);
        _log('انتهى الفحص المبكر — أُعيدت رسالة التوقف الأصلية', phase: 'scan');
      }

      for (final l in leads) {
        l.updateScore();
      }
    if (!cancelled && !_halted) {
      leads.sort((a, b) {
        final c = b.score.compareTo(a.score);
        if (c != 0) return c;
        return _ratingNum(b).compareTo(_ratingNum(a));
      });
    }

    if (cancelled) {
      status = 'أُلغيت المهمة — يمكنك استئنافها لاحقاً';
      await _saveJob(jobPhase, jobIndex);
    } else if (_halted) {
        // Always tell the user why the job stopped; a silent halt looks like
        // a crash.
        if (status.isEmpty || !status.startsWith('توقف')) {
          status = 'توقفت المهمة مؤقتاً — ${lastError ?? 'راجع الإعدادات'}';
        }
        if (lastError == null || lastError!.isEmpty) {
          lastError = 'توقفت المهمة قبل إكمال كل المراحل. اضغط استئناف للمتابعة.';
        }
        await _saveJob(jobPhase, jobIndex);
      } else if (leads.isEmpty) {
        status = 'صفر نتائج — نوع الصفحة: $lastPageType — شارك تقرير التشخيص';
        await _saveJob('done', 0);
      } else {
        _log('✅ ملخص: ' +
            leads.length.toString() +
            ' شركة، ' +
            withPhone.toString() +
            ' هاتف، ' +
            withEmail.toString() +
            ' إيميل — ' +
            freshCount.toString() +
            ' جديدة، ' +
            cachedCount.toString() +
            ' من الكاش',
            phase: 'done', level: 'success');
        if (settings.debugMode) {
          _debug('fresh_total=$freshCount | cached_total=$cachedCount\n');
          _debug(_scanStatusDebug(leads) + '\n');
          _debug('deep_scan: ' +
              deepWithMail.toString() +
              '/' +
              deepTotal.toString() +
              '\n');
          _debug('scan_errors: ' + _scanErrorsDebug(leads) + '\n');
          _debug('peak_rss_mb=' +
              peakRssMb.toString() +
              ' | deep_max_html_kb=' +
              deepMaxHtmlKb.toString() +
              ' | deep_max_secs=' +
              deepMaxSecs.toStringAsFixed(1) +
              '\n');
          _debug('last_abnormal_exit=' +
              lastAbnormalExit +
              ' | lifecycle_gaps=' +
              lifecycleGaps.toString() +
              '\n');
        }
        status = 'تم بنجاح ✅ — ${leads.length} نتيجة';
        progress = 1;
        await _saveJob('done', 0);
      }
    } catch (e) {
      lastError = 'خطأ غير متوقع: $e';
      status = 'توقفت المهمة بسبب خطأ — النتائج محفوظة ويمكن الاستئناف';
      // Point the resume at a phase that still has work. If this run was a
      // resume and it crashed again, resuming at the same phase would restart
      // the same step forever, so an enrich/scan crash falls back to 'search'.
      final ph = switch (jobPhase) {
        'search' => 'search',
        'enrich' => startPhase == 'enrich' ? 'search' : 'enrich',
        _ => leads.isEmpty ? 'search' : 'scan',
      };
      await _saveJob(ph, ph == 'search' ? 0 : jobIndex);
    } finally {
      _heartbeat?.cancel();
      _heartbeat = null;
      await browser.dispose();
      await siteBrowser.dispose();
      await _cacheLeads();
      try {
        await WakelockPlus.disable();
      } catch (_) {}
      // الإغلاق طبيعي — أغلق علامة الجريان واكتب السجل فوراً (بند 11).
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('run_active', false);
      } catch (_) {}
      await _flushLog(force: true);
      final st = WidgetsBinding.instance.lifecycleState;
      final inBackground = st != null && st != AppLifecycleState.resumed;
      if (inBackground) {
        _serviceHeld = true;
      } else {
        try {
          final r = await FlutterForegroundTask.stopService();
          if (r is ServiceRequestFailure) {
            _log('🔔 تعذّر إيقاف الخدمة: ' + r.error.toString(),
                level: 'warn', phase: 'system');
          }
        } catch (_) {}
      }
      running = false;
      _notify();
      await _pushNotification();
    }
  }

  // -------------------------------------------------------------- phase 1 ----

  Future<void> _phaseSearch(
      MapsClient maps, MapsBrowser browser, int startPoint) async {
    phaseLabel = 'البحث';
    _memLog('search');
    List<double>? center;
    if (jobCity.isNotEmpty) {
      try {
        center = await maps.geocode(jobCity);
      } catch (_) {
        center = null;
      }
      if (center == null) {
        lastError =
            'ما لقيت إحداثيات "$jobCity" — رح أبحث بمنطقة وحدة (نطاق البحث ما رح يتطبق)';
        status = 'تحذير: ما لقيت المدينة — البحث بمنطقة وحدة';
        _notify();
      }
    }

    final points = <List<double>?>[];
    if (center == null) {
      points.add(null);
    } else {
      const step = 0.05;
      final n = jobGrid < 1 ? 1 : jobGrid;
      for (var i = 0; i < n; i++) {
        for (var j = 0; j < n; j++) {
          points.add([
            center[0] + (i - (n - 1) / 2) * step,
            center[1] + (j - (n - 1) / 2) * step,
          ]);
        }
      }
      // Snake order: area 1 -> 2 -> 3 in a row, then back, instead of a random
      // jump across the city. Google sees the same number of requests either
      // way, but the movement looks like a person panning the map.
      if (settings.gridOrder != 'random') {
        for (var i = 0; i < n; i++) {
          final row = points.sublist(i * n, i * n + n);
          if (i.isOdd) {
            final rev = row.reversed.toList();
            points.setRange(i * n, i * n + n, rev);
          }
        }
      }
    }

    // الإحداثيات تثبت المنطقة بدقة؛ صيغة "in المدينة" تدفع جوجل
    // لإعادة صياغة الاستعلام وتبديل المنطقة — تُستخدم فقط بدون إحداثيات.
    final searchQuery = (center != null || jobCity.isEmpty)
        ? jobQuery
        : jobQuery + ' in ' + jobCity;
    // Older saved jobs sometimes used the full Maps URL as placeId. Normalize
    // those identities before comparing new results, otherwise resuming a job
    // can add the same business a second time under its newer feature id.
    final seen = <String>{};
    for (final lead in leads) {
      final key = _identityFor(lead);
      if (key.isNotEmpty) {
        lead.placeId = key;
        seen.add(key);
      }
    }

    final cityMissing = cityNotFound(jobCity, center);
    _log(
        cityMissing
            ? '⚠️ ما ا��لقت المدينة — بحث بمنطقة وحدة'
            : 'المدينة: ' +
                (jobCity.isEmpty ? 'منطقة وحدة' : jobCity) +
                ' — ' +
                points.length.toString() +
                ' منطقة بحث',
        phase: 'prep',
        level: cityMissing ? 'warn' : 'info');

    for (var p = startPoint; p < points.length; p++) {
      if (cancelled || _halted) break;
      status = 'البحث في خرائط جوجل (منطقة ${p + 1} من ${points.length})...';
      progress = 0.05 + 0.35 * p / points.length;
      _notify();

      final pt = points[p];
      final url = MapsClient.buildSearchUrl(searchQuery,
          lat: pt?[0], lng: pt?[1], hl: settings.language);
      if (settings.debugMode) _debug('url: ' + url + '\n');
      var page = _usable(await _searchWithRetry(browser, url,
          liteQuery: jobQuery + (jobCity.isEmpty ? '' : ' in ' + jobCity)));
      if (page == null) break;

      // The result list sometimes does not render (slow page, layout change).
      // Wait and retry the same area on the SAME browser session — we never
      // switch the device User-Agent. How many retries happen, and whether an
      // empty area is skipped, is controlled from the settings.
      final maxNoFeedRetries = settings.noFeedAction == 'once' ? 1 : 2;
      for (var r = 0;
          page != null &&
              page.status == 'no-feed' &&
              r < maxNoFeedRetries &&
              settings.noFeedAction != 'skip' &&
              settings.noFeedAction != 'stop';
          r++) {
        if (settings.debugMode) {
          _debug('no-feed — إعادة المحاولة ${r + 1} من $maxNoFeedRetries بعد انتظار\n');
        }
        // The failure is deterministic (same page, same layout), so a long
        // wait does not help: a short pause, then a fresh load of the page.
        final waited = await _sleep(Duration(seconds: 4 + _rng.nextInt(5)),
            label: 'ما ظهرت قائمة النتائج — إعادة تحميل الصفحة بعد');
        _log('🔄 إعادة محاولة — انتظار ثم إعادة الجلب', phase: 'search', level: 'warn');
        if (!waited) break;
        page = _usable(await _searchWithRetry(browser, url,
            liteQuery: jobQuery + (jobCity.isEmpty ? '' : ' in ' + jobCity)));
      }
      if (page == null) break;

      // بند 1.3: "جوجل فهمتها كـ" — أول منطقة ناجحة فقط.
      final meta = jobById(activeJobId);
      if (meta != null && meta.googleInterpretedAs.isEmpty && page.count > 0) {
        final t = await browser.currentTitle();
        meta.googleInterpretedAs = extractInterpretedAs(t);
      }

      lastPageType = page.status;
      if ((page.status == 'no-feed' || page.status == 'no-data') &&
          settings.debugMode &&
          _probesLeft > 0) {
        _probesLeft--;
        _debug('trace: ${browser.searchTrace}\n');
        _debug('probe(search): ${browser.lastProbe.isNotEmpty ? browser.lastProbe : await browser.probe()}\n');
      }
      if (page.status == 'no-feed') {
        _noFeedStrikes++;
        // One empty area can be normal (sea, desert). Stop when nothing was
        // found yet, or when it happens twice in a row.
        final giveUp = leads.isEmpty || _noFeedStrikes >= 2;
        if (settings.noFeedAction == 'stop' && giveUp) {
          lastError = _noFeedMessage();
          status = 'توقف: ما ظهرت قائمة النتائج';
          _halted = true;
      _haltedByGoogle = true;
          break;
        }
        if (giveUp && settings.noFeedAction == 'skip') {
          // Skip only this area; the job keeps going and is not marked as
          // halted. The report still shows how many areas were empty.
          _debug('منطقة ${p + 1}: تخطّي (ما ظهرت القائمة)\n');
          _noFeedStrikes = 0;
          await _saveJobThrottled('search', p + 1);
          _notify();
          if (!await _afterGooglePage()) break;
          continue;
        }
        if (giveUp) {
          lastError = _noFeedMessage();
          status = 'توقف: ما ظهرت قائمة النتائج';
          _halted = true;
      _haltedByGoogle = true;
          break;
        }
      }
      if (page.status == 'consent') {
        lastError =
            'جوجل عرضت صفحة موافقة ولم أقدر أتجاوزها — جرّب شبكة ثانية أو افتح خرائط جوجل مرة بالمتصفح';
        status = 'توقف: صفحة موافقة من جوجل';
        _halted = true;
      _haltedByGoogle = true;
        break;
      }
      // إلغاء المستخدم ليس خطأ — لا نُظهر "تعذر تحميل الصفحة" (بند 6.2).
      if (!cancelled &&
          (page.status == 'load-error' ||
              page.status == 'timeout' ||
              page.status == 'nav-error' ||
              page.status == 'page-error' ||
              page.status == 'init-error')) {
        lastError = _pageStatusMessage(page.status) +
            (browser.lastErrorDetail.isEmpty
                ? ''
                : ' [${browser.lastErrorDetail}]');
      }

      var found = maps.parseLinks(page.linksJson);
      if (found.isEmpty && page.status != 'load-error') {
        found = maps.parseHtmlLinks(await browser.currentHtml());
      }
      var fresh = 0;
      var cached = 0;
      var dupSkipped = 0;
      for (final l in found) {
        final key = _identityFor(l);
        if (key.isEmpty || !seen.add(key)) {
          dupSkipped++;
          continue;
        }
        l.placeId = key;
        if (_applyCache(l)) {
          cached++;
        } else {
          fresh++;
        }
        leads.add(l);
      }
      freshCount += fresh;
      cachedCount += cached;
      _log('📋 منطقة ' +
          (p + 1).toString() +
          '/' +
          points.length.toString() +
          ': ' +
          found.length.toString() +
          ' منشأة — ' +
          fresh.toString() +
          ' جديدة، ' +
          cached.toString() +
          ' من الكاش (بدون فتح صفحاتها)' +
          (fresh == 0 && cached > 0 ? ' — جوجل رجّعت أماكن معروفة فقط' : ''),
          phase: 'search',
          level: fresh > 0 ? 'success' : 'info');
      _log('روابط خام ' +
          page.count.toString() +
          ' ← فريدة ' +
          (found.length - dupSkipped).toString() +
          ' — وقف التمرير: ' +
          MapsClient.stopReasonText(page.stopReason) +
          (page.articles >= 0
              ? ' — بطاقات بالصفحة: ' + page.articles.toString()
              : ''),
          phase: 'search');
      final uniqueCount = found.length - dupSkipped;
      if (page.articles >= 0 && page.articles - uniqueCount >= 3) {
        _log('⚠️ بالصفحة ' +
            page.articles.toString() +
            ' بطاقة بس انقرا ' +
            uniqueCount.toString() +
            ' مكان',
            phase: 'search',
            level: 'warn');
      }
      if (settings.debugMode) {
        _debug('--- منطقة ${p + 1} ---\nstatus=${page.status} | raw=${page.count} | unique=' +
            uniqueCount.toString() +
            ' | dup=$dupSkipped | fresh=$fresh | cached=$cached | stop=${page.stopReason} | articles=${page.articles}\n');
      }
      if (page.status == 'ok') {
        _blockStrikes = 0;
        _noFeedStrikes = 0;
      }

      await _saveJobThrottled('search', p + 1);
      _notify();
      if (!await _afterGooglePage()) break;
    }
  }

  /// رسالة "ما ظهرت قائمة النتائج" — تخطيط سطح المكتب دائماً.
  String _noFeedMessage() {
    return 'ما ظهرت قائمة النتائج (سطح المكتب) — ابعت تقرير التشخيص من الإعدادات > متقدم';
  }

  Future<SearchPage?> _searchWithRetry(MapsBrowser b, String url,
      {String liteQuery = ''}) async {
    // Bounded: a browser that keeps returning the block page must not loop
    // forever (each `_handleBlock` already waits 10-30 minutes).
    for (var attempt = 0; attempt < 3 && !cancelled; attempt++) {
      final page = await b.searchPage(url,
          isCancelled: () => cancelled, liteQuery: liteQuery);
      if (page.status == 'blocked') {
        if (!await _handleBlock(b)) {
          _halted = true;
      _haltedByGoogle = true;
          return null;
        }
        continue;
      }
      return page;
    }
    if (!cancelled) {
      lastError = 'جوجل رفضت الصفحة أكثر من 3 مرات — أوقفت المحاولة';
      status = 'توقف: حظر من جوجل';
      _halted = true;
      _haltedByGoogle = true;
    }
    return null;
  }

  // -------------------------------------------------------------- phase 2 ----

  Future<void> _phaseEnrich(MapsBrowser browser) async {
    phaseLabel = 'جمع التفاصيل';
    _memLog('details');
    final limit = min(leads.length, settings.maxSites);
    final pending = <int>[
      for (var i = 0; i < limit; i++)
        if (!leads[i].detailsDone && leads[i].mapsUrl.isNotEmpty) i
    ];
    pending.shuffle(_rng);

    var k = 0;
    for (final i in pending) {
      if (cancelled || _halted) break;
      if (!_detailQuotaOk()) {
        _halted = true;
      _haltedByGoogle = true;
        _quotaStopped = true; // بند 2.3: توقف لحد الحصة — قابل للاستئناف
        break;
      }
      final l = leads[i];
      _log('🏢 ' + (k + 1).toString() + '/' + pending.length.toString() + ': ' + _iso(l.title),
          phase: 'details');
      status = 'جمع تفاصيل الشركات (${k + 1} من ${pending.length})...';
      _notify();

      PlaceDetails? d;
      var attempts = 0;
      while (!cancelled && attempts < 3) {
        attempts++;
        final sw = Stopwatch()..start();
        d = await browser.placeDetails(l.mapsUrl);
        sw.stop();
        // بند 3.3: معايرة زمن التفاصيل (عينة لكل شركة).
        _sampleTime(_detailSecSamples, sw.elapsedMilliseconds / 1000.0);
        // كل صفحة تفاصيل حُمّلت تُحسب بالحصة حتى لو تعذّر قراءتها —
        // كانت طلباً فعلياً لجوجل، وهذا ما تحميه الحصة (بند 6.3).
        _recordDetail();
        if (d.blocked) {
          if (!await _handleBlock(browser)) {
            _halted = true;
      _haltedByGoogle = true;
            d = null;
            break;
          }
          continue;
        }
        break;
      }
      if (attempts >= 3 && d != null && d.blocked) {
        _halted = true;
      _haltedByGoogle = true;
        lastError = 'جوجل رفضت صفحات التفاصيل أكثر من 3 مرات — أوقفت المهمة';
        status = 'توقف: حظر من جوجل';
      }
      if (_halted || cancelled || d == null) break;

      if (!d.ok && settings.debugMode && _probesLeft > 0) {
        _probesLeft--;
        _debug('probe(details): ${await browser.probe()}\n');
      }
      if (d.ok) {
        _blockStrikes = 0;
        _applyDetails(l, d);
        _log('   ' + _iso(l.title),
            phase: 'details',
            chips: [
              l.phone.isEmpty ? '📞 ✗' : '📞 ✓',
              l.website.isEmpty ? '🌐 ✗' : '🌐 ✓',
            ]);
        // صفحة فاضية (بطيئة أو غير مكتملة) لا تُعلّم "تم": ستُعاد لاحقاً.
        final anyField = l.phone.isNotEmpty ||
            l.website.isNotEmpty ||
            l.address.isNotEmpty ||
            l.rating.isNotEmpty ||
            l.category.isNotEmpty;
        l.detailsDone = anyField;
        l.updateScore();
      }
      k++;
      progress = 0.4 + 0.3 * k / pending.length;
      if (k % 5 == 0) await _saveJobThrottled('enrich', k);
      _notify();
      if (!await _afterGooglePage()) break;
    }
    await _saveJob('enrich', k);
  }

  void _applyDetails(Lead l, PlaceDetails d) {
    final phone = cleanPhone(d.phone);
    if (phone.isNotEmpty) l.phone = phone;
    if (d.web.isNotEmpty && !_applySocialWebsite(l, d.web)) {
      final web = _cleanWeb(d.web);
      if (web.isNotEmpty) l.website = web;
    }
    final addr = _cleanAddr(d.addr);
    if (addr.isNotEmpty) l.address = addr;
    final r = RegExp(r'([0-5][.,]\d)').firstMatch(normalizeDigits(d.rating));
    if (r != null) l.rating = r.group(1)!.replaceAll(',', '.');
    final rv = RegExp(r'\d[\d,.\s]*').firstMatch(normalizeDigits(d.reviews));
    if (rv != null) {
      final digits = rv.group(0)!.replaceAll(RegExp(r'[^\d]'), '');
      if (digits.isNotEmpty) l.reviewCount = digits;
    }
    if (l.category.isEmpty && d.category.trim().isNotEmpty) {
      l.category = d.category.trim();
    }
  }

  /// A "website" that is really a Facebook / Instagram / ... page goes to the
  /// matching social column and is not scanned as a website (scanning the
  /// home page of facebook.com would only collect junk).
  bool _applySocialWebsite(Lead l, String raw) {
    final m = classifySocialUrl(raw);
    if (m == null) return false;
    if (m.url.isNotEmpty) {
      switch (m.field) {
      case 'phone':
        if (l.phone.isEmpty) l.phone = m.url;
        return true;
        case 'facebook':
          if (l.facebook.isEmpty) l.facebook = m.url;
          break;
        case 'instagram':
          if (l.instagram.isEmpty) l.instagram = m.url;
          break;
        case 'tiktok':
          if (l.tiktok.isEmpty) l.tiktok = m.url;
          break;
        case 'linkedin':
          if (l.linkedin.isEmpty) l.linkedin = m.url;
          break;
        case 'youtube':
          if (l.youtube.isEmpty) l.youtube = m.url;
          break;
        case 'x':
          if (l.x.isEmpty) l.x = m.url;
          break;
      }
    }
    l.website = '';
    l.fetchStatus = 'social_only';
    return true;
  }

  // -------------------------------------------------------------- phase 3 ----

  Future<void> _phaseScan(SiteScanner scanner, MapsBrowser siteBrowser) async {
    phaseLabel = 'فحص المواقع';
    _memLog('scan');
    final limit = min(leads.length, settings.maxSites);
    final todo = <int>[
      for (var i = 0; i < limit; i++)
        if (leads[i].fetchStatus.isEmpty) i
    ];
    var next = 0;
    var done = 0;

    Future<void> worker() async {
      while (!cancelled) {
        if (next >= todo.length) return;
        final l = leads[todo[next++]];
        try {
          final sw = Stopwatch()..start();
          await scanner.scan(l, withSocials: settings.withSocials);
          sw.stop();
          // بند 3.3: معايرة زمن فحص المواقع.
          _sampleTime(_siteSecSamples, sw.elapsedMilliseconds / 1000.0);
        } catch (_) {
          l.fetchStatus = 'error';
        }
        l.updateScore();
        _log('🌐 ' + _iso(l.title) + ' — ' + scanStatusLabel(l) +
            (l.scanNote.isEmpty ? '' : ' — ' + l.scanNote),
            phase: 'scan',
            chips: [l.emails.isEmpty ? '✉ ✗' : '✉ ✓']);
        done++;
        progress = 0.7 + 0.2 * done / todo.length;
        status = 'فحص مواقع الشركات ($done من ${todo.length})...';
        if (done % 5 == 0) await _saveJobThrottled('scan', done);
        _notify();
      }
    }

    if (todo.isNotEmpty) {
      await Future.wait(List.generate(kSiteScanWorkers, (_) => worker()));
    }
    await _saveJob('scan', done);

    if (settings.deepScan && !cancelled) {
      phaseLabel = 'فحص عميق';
      _memLog('scan');
      final deep = <int>[
        for (var i = 0; i < limit; i++)
          if (leads[i].emails.isEmpty &&
              leads[i].website.isNotEmpty &&
              (leads[i].fetchStatus == 'http' || leads[i].fetchStatus == 'error'))
            i
      ];
      var di = 0;
      deepWithMail = 0;
      deepTotal = deep.length;
      if (deep.isNotEmpty) {
        _log('🔬 فحص عميق: ' +
            deep.length.toString() +
            ' موقع بلا إيميل',
            phase: 'scan');
      }
      for (final i in deep) {
        if (cancelled) break;
        final l = leads[i];
        status = 'فحص عميق للمواقع (${di + 1} من ${deep.length})...';
        _notify();
        var site = l.website.trim();
        if (!site.startsWith('http')) site = 'https://$site';
        final hadMail = l.emails.isNotEmpty;
        final sw = Stopwatch()..start();
        String? html;
        var timedOut = false;
        try {
          // مهلة كلية لكل موقع (بند 3): 40 ثانية.
          html = await siteBrowser
              .renderSite(site)
              .timeout(const Duration(seconds: 40));
        } on TimeoutException {
          timedOut = true;
          // أعد إنشاء المتصفح بعد المهلة (بند 3).
          await siteBrowser.dispose();
        } catch (_) {}
        sw.stop();
        final secs = sw.elapsedMilliseconds / 1000.0;
        // بند 3.3: معايرة زمن الفحص العميق.
        _sampleTime(_deepSecSamples, secs);
        if (secs > deepMaxSecs) deepMaxSecs = secs;
        final kb = html == null ? 0 : html.length ~/ 1024;
        if (kb > deepMaxHtmlKb) deepMaxHtmlKb = kb;
        final mb = (ProcessInfo.currentRss / 1048576).round();
        if (mb > peakRssMb) peakRssMb = mb;
        final metrics = '⏱ ' +
            secs.toStringAsFixed(1) +
            ' ث، ' +
            kb.toString() +
            ' KB، ' +
            mb.toString() +
            ' MB';
        if (html == null) {
          _log('🔬 ' +
              _iso(l.title) +
              ' — ' +
              (timedOut ? 'تعذّر فتح الموقع (مهلة)' : 'ما انفتح الموقع') +
              ' — ' +
              metrics,
              phase: 'scan',
              level: 'warn');
        } else {
          scanner.collectFromHtml(html, l, withSocials: settings.withSocials);
          l.fetchStatus = 'deep';
          l.updateScore();
          if (l.emails.isNotEmpty) {
            // قارن قبل وبعد collectFromHtml: الزيادة تعني إن الفحص العميق
            // هو الذي وجد الإيميل.
            if (!hadMail) deepWithMail++;
            _log('🔬 ' +
                _iso(l.title) +
                ' — ✉ ✓ (فحص عميق) — ' +
                metrics,
                phase: 'scan',
                level: 'success');
          } else {
            _log('🔬 ' +
                _iso(l.title) +
                ' — ✉ ✗ (فحص عميق: ما ظهر إيميل) — ' +
                metrics,
                phase: 'scan');
          }
        }
        // تفريغ الصفحة من الذاكرة بعد كل موقع (بند 3).
        await siteBrowser.clearPage();
        di++;
        // إعادة إنشاء المتصفح كل 5 مواقع (بند 3).
        if (di % 5 == 0) await siteBrowser.dispose();
        progress = 0.9 + 0.1 * di / deep.length;
        if (di % 5 == 0) await _saveJobThrottled('scan', done + di);
        _notify();
      }
      if (deep.isNotEmpty && !cancelled) {
        _log('🔬 الفحص العميق: ' +
            deepWithMail.toString() +
            ' من ' +
            deep.length.toString() +
            ' طلع منها إيميل',
            phase: 'scan',
            level: deepWithMail > 0 ? 'success' : 'info');
      }
      await _saveJob('scan', done + di);
    }
  }

  // ------------------------------------------------ pacing & ban protection ----

  Future<bool> _sleep(Duration d, {String? label}) async {
    final end = DateTime.now().add(d);
    waitLabel = label ?? 'انتظار';
    waitEndsAt = end;
    var lastSec = -1;
    while (true) {
      if (cancelled) {
        waitLabel = '';
        waitEndsAt = null;
        return false;
      }
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero) {
        waitLabel = '';
        waitEndsAt = null;
        return true;
      }
      // The label updates every 30 seconds: updating every second with a
      // 30-minute wait used to rebuild the UI 3600 times.
      if (label != null && (lastSec < 0 || (lastSec - left.inSeconds) >= 30)) {
        lastSec = left.inSeconds;
        // العدّاد (mm:ss) يُعرض بزاوية البطاقة فقط — الحالة: النص بلا عدّاد.
        status = label.replaceAll(RegExp(r'\s*—
      }
      final ms = left.inMilliseconds < 1000 ? left.inMilliseconds + 1 : 1000;
      await Future.delayed(Duration(milliseconds: ms));
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  /// تأخير عشوائي بعد كل صفحة جوجل + استراحة كل N صفحة.
  Future<bool> _afterGooglePage() async {
    _googlePages++;
    final span = max(1, settings.delayMaxMs - settings.delayMinMs + 1);
    final ms = settings.delayMinMs + _rng.nextInt(span);
    if (!await _sleep(Duration(milliseconds: ms))) return false;
    if (settings.breakEvery > 0 && _googlePages % settings.breakEvery == 0) {
      final secs = 60 + _rng.nextInt(121);
      return _sleep(Duration(seconds: secs),
          label: 'استراحة قصيرة لتجنب الحظر —');
    }
    return true;
  }

  /// جوجل طلبت تهدئة: ننتظر 10 دقايق ثم 30، وبعدها نوقف المهمة.
  /// true = نكمل (بعد الانتظار)، false = نوقف.
  Future<bool> _handleBlock(MapsBrowser b) async {
    _blockStrikes++;
    if (settings.debugMode) {
      _debug('حظر مؤقت رقم $_blockStrikes\n');
    }
    if (_blockStrikes > 2) {
      lastError =
          'جوجل ما زالت تحظر الطلبات — توقفت المهمة. بدّل الشبكة (واي فاي/بيانات) ثم اضغط استئناف';
      status = 'توقف: حظر مؤقت من جوجل';
      return false;
    }
    final minutes = _blockStrikes == 1 ? 10 : 30;
    lastError = 'جوجل طلبت تهدئة — الانتظار $minutes دقيقة ثم إعادة المحاولة تلقائياً';
    final ok = await _sleep(Duration(minutes: minutes),
        label: 'جوجل طلبت تهدئة — انتظار');
    if (!ok) return false;
    // A fresh session also resets the fingerprint; if the new browser cannot
    // be created, stop instead of continuing on a dead one.
    final restarted = await b.restart();
    if (!restarted) {
      lastError = 'تعذر إنشاء جلسة متصفح جديدة — توقفت المهمة. أعد تشغيل التطبيق.';
      status = 'توقف: تعذر إنشاء الجلسة';
      return false;
    }
    if (!await _sleep(Duration(seconds: 5 + _rng.nextInt(8)))) return false;
    return true;
  }

  bool _detailQuotaOk() {
    final limit = settings.hourlyDetailLimit;
    if (limit <= 0) return true;
    final now = DateTime.now().millisecondsSinceEpoch;
    _detailTimes.removeWhere((t) => now - t > 3600000);
    if (_detailTimes.length < limit) return true;
    final waitMin = ((_detailTimes.first + 3600000 - now) / 60000).ceil();
    status =
        'وصلنا حد $limit صفحة تفاصيل بالساعة — استأنف المهمة بعد $waitMin دقيقة تقريباً';
    lastError =
        'وصلنا حد $limit صفحة تفاصيل بالساعة (حماية من الحظر). النتائج محفوظة — اضغط استئناف بعد $waitMin دقيقة.';
    return false;
  }

  void _recordDetail() {
    _detailTimes.add(DateTime.now().millisecondsSinceEpoch);
    SharedPreferences.getInstance().then((p) {
      p.setStringList('detail_times', _detailTimes.map((e) => '$e').toList());
    }).catchError((_) {});
  }

  // --- معايرة التقدير (بند 3.3) — بالذاكرة فقط ---
  final List<double> _detailSecSamples = <double>[];
  final List<double> _siteSecSamples = <double>[];
  final List<double> _deepSecSamples = <double>[];

  void _sampleTime(List<double> bucket, double secs) {
    if (secs <= 0) return;
    bucket.add(secs);
    if (bucket.length > 20) bucket.removeAt(0);
  }

  static double _avg(List<double> s) =>
      s.isEmpty ? 0 : s.reduce((a, b) => a + b) / s.length;

  /// "بعد المعايرة فقط" (بند 3.4): 5 عينات على الأقل في أي قناعة.
  bool get calibrated =>
      _detailSecSamples.length >= 5 ||
      _siteSecSamples.length >= 5 ||
      _deepSecSamples.length >= 5;

  /// تقدير الوقت المتبقي للواجهة (بند 3.4) — null قبل معرفة الشركات.
  Estimate? get estimateNow {
    final detailRemaining = leads
        .where((l) => !l.detailsDone && l.mapsUrl.isNotEmpty)
        .length;
    final siteRemaining =
        leads.where((l) => l.website.isNotEmpty && l.fetchStatus.isEmpty).length;
    final deepRemaining =
        leads.where((l) => l.emails.isEmpty && l.website.isNotEmpty).length;
    return estimateRemaining(
      leadsCount: leads.length,
      detailRemaining: detailRemaining,
      siteRemaining: siteRemaining,
      deepRemaining: deepRemaining,
      detailSecs: _detailSecSamples.length >= 5 ? _avg(_detailSecSamples) : kEstDetailSecs,
      siteSecs: _siteSecSamples.length >= 5 ? _avg(_siteSecSamples) : kEstSiteSecs,
      deepSecs: _deepSecSamples.length >= 5 ? _avg(_deepSecSamples) : kEstDeepSecs,
    );
  }

  /// وقت جاهزية الاستئناف بعد الحصة — للواجهة (بند 2.3).
  DateTime get quotaResumeAt => resumeAtFrom(_detailTimes);

  Future<void> _loadDetailTimes() async {
    try {
      final p = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      _detailTimes = (p.getStringList('detail_times') ?? [])
          .map((e) => int.tryParse(e) ?? 0)
          .where((t) => now - t <= 3600000)
          .toList();
    } catch (e) {
      // CR-6: فشل قراءة سجل الحصص يُسجَّل ولا يُبتلع.
      _log('تحذير: فشل قراءة سجل الحصص: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  // ---------------------------------------------------------------- cache ----

  String _identityFor(Lead lead) {
    final savedId = lead.placeId.trim();
    if (savedId.startsWith('http://') || savedId.startsWith('https://')) {
      return MapsClient.placeKey(savedId, lead.title);
    }
    if (savedId.isNotEmpty) return savedId.toLowerCase();
    return MapsClient.placeKey(lead.mapsUrl, lead.title);
  }

  bool _applyCache(Lead l) {
    final c = _cache.get(l.placeId);
    if (c != null) {
      l.copyFrom(c);
      return true;
    }
    return false;
  }

  Future<void> _cacheLeads() async {
    for (final l in leads) {
      // Only cache a place when the site scan actually ran (or was skipped),
      // otherwise the next run would skip its website check.
      if (l.detailsDone && (l.fetchStatus.isNotEmpty || !settings.scanSites)) {
        _cache.put(l);
      }
    }
    await _cache.save();
  }

  Future<void> clearCache() async {
    await _cache.clear();
    notifyListeners();
  }

  // ---------------------------------------------------------- job control ----

  Future<Directory> _jobsDir() async {
    final dir = await _docsDir();
    final jobsDir = Directory('${dir.path}/jobs');
    if (!await jobsDir.exists()) await jobsDir.create(recursive: true);
    return jobsDir;
  }

  JobMeta? jobById(String id) {
    for (final j in jobs) {
      if (j.id == id) return j;
    }
    return null;
  }

  /// البطاقات: الجارية أولاً، ثم الأحدث نشاطاً (updatedAt تنازلياً).
  List<JobMeta> get sortedJobs {
    final list = List<JobMeta>.from(jobs);
    list.sort((a, b) {
      final ra = (running && a.id == activeJobId) ? 0 : 1;
      final rb = (running && b.id == activeJobId) ? 0 : 1;
      if (ra != rb) return ra.compareTo(rb);
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  /// المهام غير المكتملة (تظهر ببطاقات الاستئناف).
  List<JobMeta> get incompleteJobs =>
      sortedJobs.where((j) => j.phase != 'done').toList();

  /// "النتائج المحفوظة": كل المهام المنتهية — حتى بلا نتائج (تظهر بـ"بدون
  /// نتائج" ويمكن حذفها، فلا تستهلك الحد بلا مرئية) (بند 2.1).
  List<JobMeta> get savedResultsJobs =>
      sortedJobs.where((j) => j.phase == 'done').toList();

  /// قاعدة السلامة: مهمة غير مكتملة بنفس البحث والمدينة تُكمَّل —
  /// لا تُنشأ بطاقة مكررة أبداً. عامة للاختبار (بند 4.4).
  @visibleForTesting
  JobMeta? findIncompleteJob(String query, String city) {
    for (final j in jobs) {
      if (j.phase != 'done' && j.query == query && j.city == city) return j;
    }
    return null;
  }

  /// مهمة جديدة تُنشأ وتضاف للقائمة. false = بلغنا الحد الأقصى.
  /// عامة للاختبار (بند 2.5).
  @visibleForTesting
  Future<bool> createJob(String query, String city, int grid) async {
    if (jobs.length >= kMaxSavedJobs) return false;
    final id = 'job_' + DateTime.now().millisecondsSinceEpoch.toString();
    activeJobId = id;
    jobQuery = query;
    jobCity = city;
    jobGrid = grid;
    jobPhase = 'search';
    jobIndex = 0;
    freshCount = 0;
    cachedCount = 0;
    leads.clear();
    activityLog.clear();
    lastError = null;
    lastPageType = '';
    jobs.insert(
        0,
        JobMeta(
            id: id,
            query: query,
            city: city,
            grid: grid,
            areasTotal: grid < 1 ? 1 : grid * grid));
    await _saveJob('search', 0);
    return true;
  }

  /// فتح مهمة محفوظة (نتائجها وسجلها) — تُرفض لو في مهمة جارية غيرها.
  Future<bool> openJob(String id) async {
    if (running && id != activeJobId) return false;
    if (id == activeJobId && leads.isNotEmpty) return true;
    activeJobId = id;
    await loadJob(logForDoneJob: true);
    _notify();
    return true;
  }

  /// حذف مهمة وملف سجلها — يدوياً فقط (لا حذف تلقائي أبداً).
  Future<void> deleteJob(String id) async {
    if (running && id == activeJobId) return;
    // اصرف الكتابات المعلّقة أولاً حتى لا تصل كتابة بعد الحذف (بند 1.6).
    await _saveChain;
    try {
      final dir = await _jobsDir();
      for (final name in ['$id.json', '$id.json.tmp', '$id.log.json', '$id.log.json.tmp']) {
        final f = File('${dir.path}/$name');
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
    jobs.removeWhere((j) => j.id == id);
    if (id == activeJobId) {
      activeJobId = '';
      leads.clear();
      activityLog.clear();
      jobQuery = '';
      jobCity = '';
      jobGrid = 1;
      jobPhase = 'done';
      jobIndex = 0;
    }
    status = 'تم حذف المهمة';
    _notify();
  }

  Future<void> clearResults() async {
    leads.clear();
    freshCount = 0;
    cachedCount = 0;
    lastError = null;
    lastPageType = '';
    await _saveJob('done', 0);
    status = 'تم مسح النتائج المحفوظة';
    _notify();
  }

  bool get canResume => jobPhase != 'done' && jobQuery.isNotEmpty && !running;

  /// وصلنا حد المهام المحفوظة — تقرأه الواجهة ثم تصفّره (بند 6.5).
  bool limitReached = false;

  bool consumeLimitReached() {
    final v = limitReached;
    limitReached = false;
    return v;
  }

  /// ترحيل: ملف job_state.json القديم يصير مهمة أولى ثم يُحذف القديم.
  /// المهمة المنقولة تبدأ بسجل فارغ (لا سجل قديم لنرحّله).
  Future<void> _migrateLegacyJob() async {
    try {
      final dir = await _docsDir();
      final legacy = File('${dir.path}/job_state.json');
      if (!await legacy.exists()) return;
      final data =
          jsonDecode(await legacy.readAsString()) as Map<String, dynamic>;
      final id = 'job_' + DateTime.now().millisecondsSinceEpoch.toString();
      final now = DateTime.now().toIso8601String();
      data['id'] = id;
      data['createdAt'] = now;
      data['updatedAt'] = now;
      data['cancelled'] = false;
      final jobsDir = await _jobsDir();
      final tmp = File('${jobsDir.path}/$id.json.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename('${jobsDir.path}/$id.json');
      await legacy.delete();
    } catch (_) {}
  }

  Future<void> _loadJobs() async {
    jobs.clear();
    try {
      final dir = await _jobsDir();
      await for (final f in dir.list()) {
        if (f is! File) continue;
        final name = f.path.split('/').last;
        if (!name.endsWith('.json') || name.endsWith('.log.json')) continue;
        final id = name.substring(0, name.length - 5);
        try {
          final data =
              jsonDecode(await f.readAsString()) as Map<String, dynamic>;
          // اسم الملف هو المعرّف الصحيح (بند 1.7): إن اختلف الحقل الداخلي
          // فالملف تالف (بقايا سباق قديم) — يُتجاهل بسطر تحذير ولا يُحذف.
          final innerId = (data['id'] ?? '').toString();
          if (innerId.isNotEmpty && innerId != id) {
            _jobFileWarnings.add('⚠️ ملف مهمة تالف تم تجاهله: $name');
            continue;
          }
          final leadsList = ((data['leads'] ?? []) as List);
          var wp = 0, we = 0;
          for (final item in leadsList) {
            final m = Map<String, dynamic>.from(item as Map);
            if ((m['phone'] ?? '').toString().isNotEmpty) wp++;
            if ((m['emails'] ?? '').toString().isNotEmpty) we++;
          }
          jobs.add(JobMeta.fromJson({
            ...data,
            'id': id,
            'totalLeads': leadsList.length,
            'withPhone': wp,
            'withEmail': we,
          }));
        } catch (_) {}
      }
    } catch (_) {}
    // النشطة: أول مهمة غير مكتملة (الأحدث نشاطاً)، وإلا الأحدث.
    if (jobs.isNotEmpty) {
      final sorted = List<JobMeta>.from(jobs)
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      JobMeta? pick;
      for (final j in sorted) {
        if (j.phase != 'done') {
          pick = j;
          break;
        }
      }
      pick ??= sorted.first;
      activeJobId = pick.id;
    }
  }

  /// علامة run_active بقيت true = التطبيق انقتل أثناء مهمة (بند 11).
  Future<void> _checkAbnormalExit() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('run_active') ?? false) {
        _abnormalPhase = prefs.getString('run_phase') ?? '';
        final at = prefs.getString('run_at') ?? '';
        lastAbnormalExit = at.isEmpty ? 'none' : at;
      }
      await prefs.setBool('run_active', false);
    } catch (e) {
      // CR-6: فشل قراءة/كتابة علامة run_active يُسجَّل.
      _log('تحذير: فشل علامة الإغلاق غير الطبيعي: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  Future<void> resumeJob([String? id]) async {
    if (running) return;
    if (id != null && id != activeJobId) {
      final ok = await openJob(id);
      if (!ok) return;
    }
    await run(jobQuery, jobCity,
        grid: jobGrid, startPhase: jobPhase, startIndex: jobIndex);
  }

  String get jobDetails {
    final phaseName = _phaseName(jobPhase);
    return 'المهمة: $jobQuery${jobCity.isEmpty ? '' : ' — $jobCity'}'
        '\nالمرحلة: $phaseName ($jobIndex خطوة منجزة)'
        '\nالنتائج المحفوظة: ${leads.length}';
  }

  Future<void> cancelJob([String? id]) async {
    if (id != null && id != activeJobId) {
      final ok = await openJob(id);
      if (!ok) return;
    }
    jobPhase = 'done';
    jobIndex = 0;
    final meta = jobById(activeJobId);
    if (meta != null) meta.cancelled = true;
    await _saveJob('done', 0);
    status = 'تم إلغاء المهمة غير المكتملة';
    _notify();
  }

  void cancel() {
    cancelled = true;
    status = 'جاري الإلغاء...';
    _notify();
  }

  /// كتابة ملف مهمة بشكل ذرّي: ملف مؤقت ثم rename (بند 1.8 — قابلة للاختبار).
  @visibleForTesting
  static Future<void> writeJobFile(
      Directory dir, String id, String snapshot) async {
    final file = File('${dir.path}/$id.json');
    // Write to a temp file then rename: a kill mid-write cannot corrupt
    // the saved job.
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(snapshot, flush: true);
    await tmp.rename(file.path);
  }

  /// يحفظ حالة المهمة (النسخة تُبنى فوراً والكتابة تتسلسل لتفادي التداخل).
  /// كل مهمة بملف خاص: jobs/<id>.json (بند 4).
  Future<void> _saveJob(String phase, int index) {
    final prevPhase = jobPhase;
    jobPhase = phase;
    jobIndex = index;
    final now = DateTime.now();
    final meta = jobById(activeJobId);
    if (meta != null) {
      meta.phase = phase;
      meta.index = index;
      meta.totalLeads = leads.length;
      meta.withPhone = withPhone;
      meta.withEmail = withEmail;
      meta.freshCount = freshCount;
      meta.cachedCount = cachedCount;
      meta.updatedAt = now;
      // بند 1.2: حقول البطاقة — النطاق والتقدم وسبب التوقف.
      meta.areasTotal = jobGrid < 1 ? 1 : jobGrid * jobGrid;
      meta.areasDone = phase == 'search' ? index : meta.areasTotal;
      meta.stopReason = cancelled
          ? 'cancelled'
          : (_quotaStopped
              ? 'quota'
              : (_haltedByGoogle
                  ? 'blocked'
                  : (lastError != null ? 'error' : '')));
    }
    // التقاط المعرّف قبل أي await — الكتابة للمعرّف الملتقَط لا لحقل
    // activeJobId الذي قد يتغير بين البناء والكتابة (بند 1.1).
    final jobId = activeJobId;
    final snapshot = jsonEncode({
      'id': jobId,
      'query': jobQuery,
      'city': jobCity,
      'grid': jobGrid,
      'phase': phase,
      'index': index,
      'freshCount': freshCount,
      'cachedCount': cachedCount,
      'createdAt': meta?.createdAt.toIso8601String() ?? now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
      'cancelled': meta?.cancelled ?? false,
      'googleInterpretedAs': meta?.googleInterpretedAs ?? '',
      'stopReason': meta?.stopReason ?? '',
      'areasDone': meta?.areasDone ?? 0,
      'areasTotal': meta?.areasTotal ?? (jobGrid < 1 ? 1 : jobGrid * jobGrid),
      'leads': leads.map((l) => l.toJson()).toList(),
    });
    _saveChain = _saveChain.then((_) async {
      // منع إحياء مهمة محذوفة: اكتب فقط إن كان المعرّف ما زال بالقائمة (بند 1.5).
      if (jobId.isEmpty || !jobs.any((j) => j.id == jobId)) return;
      try {
        final dir = await _jobsDir();
        await writeJobFile(dir, jobId, snapshot);
      } catch (e) {
        // CR-6: فشل حفظ المهمة يُسجَّل ولا يُبتلع.
        _log('تحذير: فشل حفظ المهمة ' + jobId + ': ' + e.toString(),
            level: 'warn', phase: 'system');
      }
      // علامة الجريان + المرحلة للإغلاق غير الطبيعي (بند 11).
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('run_phase', phase);
        await prefs.setString('run_at', DateTime.now().toIso8601String());
      } catch (e) {
        // CR-6: فشل كتابة علامة الإغلاق غير الطبيعي يُسجَّل.
        _log('تحذير: فشل حفظ علامة الجريان: ' + e.toString(),
            level: 'warn', phase: 'system');
      }
    });
    if (prevPhase != phase) {
      _flushLog(force: true);
    }
    return _saveChain;
  }

  /// Same as [_saveJob] but skipped when the last write was less than
  /// [minGap] ago, so a 500-lead job does not rewrite ~200 KB per lead.
  Future<void> _saveJobThrottled(String phase, int index,
      {Duration minGap = const Duration(seconds: 5)}) {
    jobPhase = phase;
    jobIndex = index;
    final now = DateTime.now();
    if (now.difference(_lastSaveAt) < minGap) return Future.value();
    _lastSaveAt = now;
    return _saveJob(phase, index);
  }

  Future<void> loadJob({bool logForDoneJob = false}) async {
    try {
      final id = activeJobId; // التقاط قبل أي await (بند 1.3)
      if (id.isEmpty) {
        leads.clear();
        activityLog.clear();
        return;
      }
      final dir = await _jobsDir();
      final file = File('${dir.path}/$id.json');
      if (await file.exists()) {
        final data =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        // إن تغيّرت المهمة أثناء القراءة لا تُطبَّق النتيجة على الحالة (بند 1.3).
        if (id != activeJobId) return;
        jobQuery = (data['query'] ?? '').toString();
        jobCity = (data['city'] ?? '').toString();
        jobGrid = (data['grid'] is int) ? data['grid'] as int : 1;
        jobPhase = (data['phase'] ?? 'done').toString();
        jobIndex = (data['index'] is int) ? data['index'] as int : 0;
        freshCount = (data['freshCount'] is int) ? data['freshCount'] as int : 0;
        cachedCount = (data['cachedCount'] is int) ? data['cachedCount'] as int : 0;
        // بند 1.2: حقول البطاقة — الملفات القديمة بدونها = افتراضي.
        final meta = jobById(id);
        if (meta != null) {
          meta.googleInterpretedAs =
              (data['googleInterpretedAs'] ?? '').toString();
          meta.stopReason = (data['stopReason'] ?? '').toString();
          meta.areasDone = (data['areasDone'] is int) ? data['areasDone'] as int : 0;
          meta.areasTotal = (data['areasTotal'] is int)
              ? data['areasTotal'] as int
              : (jobGrid < 1 ? 1 : jobGrid * jobGrid);
        }
        leads.clear();
        final list = (data['leads'] ?? []) as List<dynamic>;
        for (final item in list) {
          leads.add(Lead.fromJson(Map<String, dynamic>.from(item as Map)));
        }
        // تنظيف السجل: السجل يبدأ فاضياً — لا يُحمَّل سجل جلسة سابقة
        // لمهمة منتهية إلا بفتح صريح من المستخدم (سجل المهمة).
        if (jobPhase == 'done' && !logForDoneJob) {
          activityLog.clear();
          _logDirty = false;
        } else {
          await _loadJobLog();
        }
        status = canResume
            ? 'مهمة غير مكتملة (${leads.length} نتيجة) — اضغط استئناف'
            : 'تم استرجاع ${leads.length} نتيجة محفوظة';
        _notify();
      }
    } catch (_) {}
  }

  /// سجل النشاط المحفوظ لكل مهمة (بند 4): jobs/<id>.log.json.
  Future<void> _loadJobLog() async {
    final id = activeJobId; // التقاط قبل أي await (بند 1.3)
    activityLog.clear();
    _logDirty = false;
    try {
      if (id.isEmpty) return;
      final dir = await _jobsDir();
      final f = File('${dir.path}/$id.log.json');
      if (!await f.exists()) return;
      final list = jsonDecode(await f.readAsString()) as List<dynamic>;
      // إن تغيّرت المهمة أثناء القراءة لا تُطبَّق الأسطر على الحالة (بند 1.3).
      if (id != activeJobId) return;
      for (final item in list) {
        activityLog
            .add(LogEntry.fromJson(Map<String, dynamic>.from(item as Map)));
      }
      if (activityLog.length > 300) {
        activityLog.removeRange(0, activityLog.length - 300);
      }
      // سطر فاصل عند إعادة التشغيل: آخر سطر محفوظ قديم = إغلاق غير طبيعي.
      if (activityLog.isNotEmpty && jobPhase != 'done') {
        final last = activityLog.last.time;
        if (DateTime.now().difference(last).inMinutes >= 2) {
          activityLog.add(LogEntry(DateTime.now(), 'system', 'info',
              '— أُعيد تشغيل التطبيق، استئناف المهمة —'));
        }
      }
    } catch (_) {}
  }

  /// كتابة مخففة للسجل: كل 5 ثوانٍ كحد أقصى، أو فوراً عند force.
  Future<void> _flushLog({bool force = false}) async {
    try {
      if (!_logDirty && !force) return;
      if (!force &&
          DateTime.now().difference(_lastLogWriteAt).inSeconds < 5) {
        return;
      }
      // التقاط المعرّف قبل أي await + منع إعادة إنشاء سجل مهمة محذوفة (بند 1.2).
      final id = activeJobId;
      if (id.isEmpty || !jobs.any((j) => j.id == id)) return;
      _logDirty = false;
      _lastLogWriteAt = DateTime.now();
      final dir = await _jobsDir();
      final f = File('${dir.path}/$id.log.json');
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
          jsonEncode(activityLog.map((e) => e.toJson()).toList()),
          flush: true);
      await tmp.rename(f.path);
    } catch (e) {
      // CR-6: لا ابتلاع صامت — تحذير واحد بالسجل (المهلة 5 ثوانٍ تقطع
      // أي تسلسل متكرر لأن _lastLogWriteAt يُحدَّث قبل الكتابة).
      _log('تحذير: فشل حفظ السجل: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  /// Keeps the diagnostics report readable: HTML dumps from `probe()` are
  /// large, and a 500-place job would otherwise grow it without limit.
  /// سجل حي للأحداث يظهر بالشاشة الرئيسية أثناء التشغيل.
  final List<LogEntry> activityLog = [];

  /// تحذيرات ملفات المهام التالفة أثناء _loadJobs — تُسجَّل بعد تحميل السجل
  /// حتى لا تُمسح بتحميل سجل المهمة النشطة (بند 1.7).
  final List<String> _jobFileWarnings = [];

  /// حالة الانتظار الحالية للعرض بالواجهة (سطر "الآن" + عدّاد).
  String waitLabel = '';
  DateTime? waitEndsAt;

  /// توقف المهمة بسبب من قيود جوجل (حصة/حظر/فشل قائمة) — لا إلغاء ولا خطأ.
  bool _haltedByGoogle = false;

  /// مجاميع الكاش للمهمة (بند 7.1).
  int freshCount = 0;
  int cachedCount = 0;

  /// يعزل النص الديناميكي (أسماء الشركات) بأقواس Unicode ليبقى ترتيب
  /// السطر العربي-الإنجليزي سليماً على الشاشة.
  String _iso(String s) => '\u2068' + s + '\u2069';

  /// تشخيص فقط: نتائج الفحص العميق والتقرير — لا تُحفظ بملف المهمة.
  int deepWithMail = 0;
  int deepTotal = 0;
  int peakRssMb = 0;
  int deepMaxHtmlKb = 0;
  double deepMaxSecs = 0;

  /// سطر تشخيصي: استهلاك الذاكرة اللحظي (بند 1).
  void _memLog(String phase) {
    final mb = (ProcessInfo.currentRss / 1048576).round();
    if (mb > peakRssMb) peakRssMb = mb;
    _log('🧠 الذاكرة: ' + mb.toString() + ' MB', phase: phase);
  }

  /// تقرير تشخيصي: توزيع حالات الفحص.
  String _scanStatusDebug(List<Lead> leads) {
    var http = 0, deep = 0, err = 0, noSite = 0, social = 0;
    for (final l in leads) {
      switch (l.fetchStatus) {
        case 'http':
          http++;
          break;
        case 'deep':
          deep++;
          break;
        case 'error':
          err++;
          break;
        case 'no_website':
          noSite++;
          break;
        case 'social_only':
          social++;
          break;
      }
    }
    return 'scan_status: http=' +
        http.toString() +
        ' | deep=' +
        deep.toString() +
        ' | error=' +
        err.toString() +
        ' | no_website=' +
        noSite.toString() +
        ' | social_only=' +
        social.toString();
  }

  /// تقرير تشخيصي: أسباب فشل فتح المواقع (scanNote لشركات error).
  String _scanErrorsDebug(List<Lead> leads) {
    final counts = <String, int>{};
    for (final l in leads) {
      if (l.fetchStatus != 'error') continue;
      final k = l.scanNote.isEmpty ? 'غير محدد' : l.scanNote;
      counts[k] = (counts[k] ?? 0) + 1;
    }
    if (counts.isEmpty) return '(لا يوجد)';
    return counts.entries
        .map((e) => e.key + '=' + e.value.toString())
        .join(', ');
  }

  void _log(String msg,
      {String phase = 'system',
      String level = 'info',
      List<String> chips = const []}) {
    activityLog.add(LogEntry(DateTime.now(), phase, level, msg, chips));
    if (activityLog.length > 300) {
      activityLog.removeRange(0, activityLog.length - 300);
    }
    _logDirty = true;
    _flushLog();
    // تخميد التحديثات بالخلفية عبر _notify — لا إعادة بناء بكل سطر (بند 6.1).
    _notify();
  }

  /// صفحة فيها روابط = صفحة ناجحة مهما كان شكل الخريطة.
  SearchPage? _usable(SearchPage? p) {
    if (p != null && p.status == 'no-feed' && p.count > 0) {
      // CR-5: الحفاظ على stopReason وarticles عند الترقية إلى ok —
      // سبب وقف التمرير محسوب ولا يُفقد من السجل.
      return SearchPage('ok', p.linksJson, p.url, p.count,
          stopReason: p.stopReason, articles: p.articles);
    }
    return p;
  }

  void _debug(String line) {
    debugReport += line;
    if (debugReport.length > 20000) {
      debugReport = '... (تم قص أول جزء من التقرير)\n'
          '${debugReport.substring(debugReport.length - 16000)}';
    }
  }

  // -------------------------------------------------------------- helpers ----

  double _ratingNum(Lead l) =>
      double.tryParse(l.rating.replaceAll(',', '.')) ?? 0;

  /// Text shown to the user for each page status.
  String _pageStatusMessage(String st) {
    switch (st) {
      case 'init-error':
        return 'تعذر تشغيل المتصفح المخفي — حدّث Android System WebView من متجر Play ثم أعد المحاولة';
      case 'timeout':
        return 'الشبكة بطيئة — صفحة البحث تجاوزت المهلة. جرّب اتصالاً أسرع أو أعد المحاولة';
      case 'nav-error':
        return 'فشل تحميل الصفحة (خطأ تنقل) — أعد المحاولة، وحدّث Android System WebView';
      case 'page-error':
        return 'جوجل/المتصفح أعادا خطأ تحميل للصفحة';
      case 'load-error':
      default:
        return 'تعذر تحميل صفحة البحث — تأكد من الإنترنت';
    }
  }

  /// Strips icons, emoji and the "Phone:" label Google puts in aria-labels.
  ///
  /// Google's aria-label for a phone is often `📞 +970 59 ...`. The private-use
  /// block covers its icon font, and the symbol/pictograph blocks cover real
  /// emoji, so both are removed before the number is kept.
  String cleanPhone(String s) {
    // Google's aria-label is "Phone: +966 ..." in English, but in Arabic it
    // is "الهاتف: +966 ..." / "هاتف: ..." / "رقم الهاتف: ...", and the label
    // is followed by the number with no space: the ":" test in stripLabel
    // needs the space, so the Arabic label is removed first.
    var v = normalizeDigits(s)
        .replaceAll(RegExp(r'[\uE000-\uF8FF]'), '')
        .replaceFirst(
            RegExp(r'^\s*(?:رقم\s+)?(?:الهاتف|هاتف|الجوال|جوال|التليفون|تليفون)\s*[:：]\s*'),
            '')
        .trim();
    v = stripLabel(v);
    // امتداد الهاتف (مثل "ext 123") ليس جزءاً من الرقم (بند 6.4).
    v = v.replaceFirst(
        RegExp(r'\s*(?:ext|extension|تحويلة)\.?\s*\d+\s*$',
            caseSensitive: false),
        '');
    return v.replaceAll(RegExp(r'[^\d+ ()-]'), '').trim();
  }

  String _cleanWeb(String s) {
    var v = s.trim();
    var scheme = 'https://';
    if (v.startsWith('https://')) {
      v = v.substring(8);
    } else if (v.startsWith('http://')) {
      scheme = 'http://';
      v = v.substring(7);
    }
    v = v.split('?').first.split('#').first;
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    if (v.isEmpty) return '';
    return '$scheme$v';
  }

  String _cleanAddr(String s) {
    final v = s
        .replaceAll(RegExp(r'[\uE000-\uF8FF]'), '')
        .replaceFirst(RegExp(r'^\s*(?:العنوان|عنوان)\s*[:：]\s*'), '')
        .trim();
    return stripLabel(v);
  }

  List<Lead> filter(String q) {
    if (q.trim().isEmpty) return leads;
    final k = q.trim().toLowerCase();
    return leads
        .where((l) =>
            l.title.toLowerCase().contains(k) ||
            l.emails.toLowerCase().contains(k) ||
            l.category.toLowerCase().contains(k) ||
            l.phone.toLowerCase().contains(k) ||
            l.website.toLowerCase().contains(k) ||
            l.address.toLowerCase().contains(k))
        .toList();
  }
}
), '').trim();
        _notify();
      }
      final ms = left.inMilliseconds < 1000 ? left.inMilliseconds + 1 : 1000;
      await Future.delayed(Duration(milliseconds: ms));
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  /// تأخير عشوائي بعد كل صفحة جوجل + استراحة كل N صفحة.
  Future<bool> _afterGooglePage() async {
    _googlePages++;
    final span = max(1, settings.delayMaxMs - settings.delayMinMs + 1);
    final ms = settings.delayMinMs + _rng.nextInt(span);
    if (!await _sleep(Duration(milliseconds: ms))) return false;
    if (settings.breakEvery > 0 && _googlePages % settings.breakEvery == 0) {
      final secs = 60 + _rng.nextInt(121);
      return _sleep(Duration(seconds: secs),
          label: 'استراحة قصيرة لتجنب الحظر —');
    }
    return true;
  }

  /// جوجل طلبت تهدئة: ننتظر 10 دقايق ثم 30، وبعدها نوقف المهمة.
  /// true = نكمل (بعد الانتظار)، false = نوقف.
  Future<bool> _handleBlock(MapsBrowser b) async {
    _blockStrikes++;
    if (settings.debugMode) {
      _debug('حظر مؤقت رقم $_blockStrikes\n');
    }
    if (_blockStrikes > 2) {
      lastError =
          'جوجل ما زالت تحظر الطلبات — توقفت المهمة. بدّل الشبكة (واي فاي/بيانات) ثم اضغط استئناف';
      status = 'توقف: حظر مؤقت من جوجل';
      return false;
    }
    final minutes = _blockStrikes == 1 ? 10 : 30;
    lastError = 'جوجل طلبت تهدئة — الانتظار $minutes دقيقة ثم إعادة المحاولة تلقائياً';
    final ok = await _sleep(Duration(minutes: minutes),
        label: 'جوجل طلبت تهدئة — انتظار');
    if (!ok) return false;
    // A fresh session also resets the fingerprint; if the new browser cannot
    // be created, stop instead of continuing on a dead one.
    final restarted = await b.restart();
    if (!restarted) {
      lastError = 'تعذر إنشاء جلسة متصفح جديدة — توقفت المهمة. أعد تشغيل التطبيق.';
      status = 'توقف: تعذر إنشاء الجلسة';
      return false;
    }
    if (!await _sleep(Duration(seconds: 5 + _rng.nextInt(8)))) return false;
    return true;
  }

  bool _detailQuotaOk() {
    final limit = settings.hourlyDetailLimit;
    if (limit <= 0) return true;
    final now = DateTime.now().millisecondsSinceEpoch;
    _detailTimes.removeWhere((t) => now - t > 3600000);
    if (_detailTimes.length < limit) return true;
    final waitMin = ((_detailTimes.first + 3600000 - now) / 60000).ceil();
    status =
        'وصلنا حد $limit صفحة تفاصيل بالساعة — استأنف المهمة بعد $waitMin دقيقة تقريباً';
    lastError =
        'وصلنا حد $limit صفحة تفاصيل بالساعة (حماية من الحظر). النتائج محفوظة — اضغط استئناف بعد $waitMin دقيقة.';
    return false;
  }

  void _recordDetail() {
    _detailTimes.add(DateTime.now().millisecondsSinceEpoch);
    SharedPreferences.getInstance().then((p) {
      p.setStringList('detail_times', _detailTimes.map((e) => '$e').toList());
    }).catchError((_) {});
  }

  // --- معايرة التقدير (بند 3.3) — بالذاكرة فقط ---
  final List<double> _detailSecSamples = <double>[];
  final List<double> _siteSecSamples = <double>[];
  final List<double> _deepSecSamples = <double>[];

  void _sampleTime(List<double> bucket, double secs) {
    if (secs <= 0) return;
    bucket.add(secs);
    if (bucket.length > 20) bucket.removeAt(0);
  }

  static double _avg(List<double> s) =>
      s.isEmpty ? 0 : s.reduce((a, b) => a + b) / s.length;

  /// "بعد المعايرة فقط" (بند 3.4): 5 عينات على الأقل في أي قناعة.
  bool get calibrated =>
      _detailSecSamples.length >= 5 ||
      _siteSecSamples.length >= 5 ||
      _deepSecSamples.length >= 5;

  /// تقدير الوقت المتبقي للواجهة (بند 3.4) — null قبل معرفة الشركات.
  Estimate? get estimateNow {
    final detailRemaining = leads
        .where((l) => !l.detailsDone && l.mapsUrl.isNotEmpty)
        .length;
    final siteRemaining =
        leads.where((l) => l.website.isNotEmpty && l.fetchStatus.isEmpty).length;
    final deepRemaining =
        leads.where((l) => l.emails.isEmpty && l.website.isNotEmpty).length;
    return estimateRemaining(
      leadsCount: leads.length,
      detailRemaining: detailRemaining,
      siteRemaining: siteRemaining,
      deepRemaining: deepRemaining,
      detailSecs: _detailSecSamples.length >= 5 ? _avg(_detailSecSamples) : kEstDetailSecs,
      siteSecs: _siteSecSamples.length >= 5 ? _avg(_siteSecSamples) : kEstSiteSecs,
      deepSecs: _deepSecSamples.length >= 5 ? _avg(_deepSecSamples) : kEstDeepSecs,
    );
  }

  /// وقت جاهزية الاستئناف بعد الحصة — للواجهة (بند 2.3).
  DateTime get quotaResumeAt => resumeAtFrom(_detailTimes);

  Future<void> _loadDetailTimes() async {
    try {
      final p = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      _detailTimes = (p.getStringList('detail_times') ?? [])
          .map((e) => int.tryParse(e) ?? 0)
          .where((t) => now - t <= 3600000)
          .toList();
    } catch (e) {
      // CR-6: فشل قراءة سجل الحصص يُسجَّل ولا يُبتلع.
      _log('تحذير: فشل قراءة سجل الحصص: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  // ---------------------------------------------------------------- cache ----

  String _identityFor(Lead lead) {
    final savedId = lead.placeId.trim();
    if (savedId.startsWith('http://') || savedId.startsWith('https://')) {
      return MapsClient.placeKey(savedId, lead.title);
    }
    if (savedId.isNotEmpty) return savedId.toLowerCase();
    return MapsClient.placeKey(lead.mapsUrl, lead.title);
  }

  bool _applyCache(Lead l) {
    final c = _cache.get(l.placeId);
    if (c != null) {
      l.copyFrom(c);
      return true;
    }
    return false;
  }

  Future<void> _cacheLeads() async {
    for (final l in leads) {
      // Only cache a place when the site scan actually ran (or was skipped),
      // otherwise the next run would skip its website check.
      if (l.detailsDone && (l.fetchStatus.isNotEmpty || !settings.scanSites)) {
        _cache.put(l);
      }
    }
    await _cache.save();
  }

  Future<void> clearCache() async {
    await _cache.clear();
    notifyListeners();
  }

  // ---------------------------------------------------------- job control ----

  Future<Directory> _jobsDir() async {
    final dir = await _docsDir();
    final jobsDir = Directory('${dir.path}/jobs');
    if (!await jobsDir.exists()) await jobsDir.create(recursive: true);
    return jobsDir;
  }

  JobMeta? jobById(String id) {
    for (final j in jobs) {
      if (j.id == id) return j;
    }
    return null;
  }

  /// البطاقات: الجارية أولاً، ثم الأحدث نشاطاً (updatedAt تنازلياً).
  List<JobMeta> get sortedJobs {
    final list = List<JobMeta>.from(jobs);
    list.sort((a, b) {
      final ra = (running && a.id == activeJobId) ? 0 : 1;
      final rb = (running && b.id == activeJobId) ? 0 : 1;
      if (ra != rb) return ra.compareTo(rb);
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  /// المهام غير المكتملة (تظهر ببطاقات الاستئناف).
  List<JobMeta> get incompleteJobs =>
      sortedJobs.where((j) => j.phase != 'done').toList();

  /// "النتائج المحفوظة": كل المهام المنتهية — حتى بلا نتائج (تظهر بـ"بدون
  /// نتائج" ويمكن حذفها، فلا تستهلك الحد بلا مرئية) (بند 2.1).
  List<JobMeta> get savedResultsJobs =>
      sortedJobs.where((j) => j.phase == 'done').toList();

  /// قاعدة السلامة: مهمة غير مكتملة بنفس البحث والمدينة تُكمَّل —
  /// لا تُنشأ بطاقة مكررة أبداً. عامة للاختبار (بند 4.4).
  @visibleForTesting
  JobMeta? findIncompleteJob(String query, String city) {
    for (final j in jobs) {
      if (j.phase != 'done' && j.query == query && j.city == city) return j;
    }
    return null;
  }

  /// مهمة جديدة تُنشأ وتضاف للقائمة. false = بلغنا الحد الأقصى.
  /// عامة للاختبار (بند 2.5).
  @visibleForTesting
  Future<bool> createJob(String query, String city, int grid) async {
    if (jobs.length >= kMaxSavedJobs) return false;
    final id = 'job_' + DateTime.now().millisecondsSinceEpoch.toString();
    activeJobId = id;
    jobQuery = query;
    jobCity = city;
    jobGrid = grid;
    jobPhase = 'search';
    jobIndex = 0;
    freshCount = 0;
    cachedCount = 0;
    leads.clear();
    activityLog.clear();
    lastError = null;
    lastPageType = '';
    jobs.insert(
        0,
        JobMeta(
            id: id,
            query: query,
            city: city,
            grid: grid,
            areasTotal: grid < 1 ? 1 : grid * grid));
    await _saveJob('search', 0);
    return true;
  }

  /// فتح مهمة محفوظة (نتائجها وسجلها) — تُرفض لو في مهمة جارية غيرها.
  Future<bool> openJob(String id) async {
    if (running && id != activeJobId) return false;
    if (id == activeJobId && leads.isNotEmpty) return true;
    activeJobId = id;
    await loadJob(logForDoneJob: true);
    _notify();
    return true;
  }

  /// حذف مهمة وملف سجلها — يدوياً فقط (لا حذف تلقائي أبداً).
  Future<void> deleteJob(String id) async {
    if (running && id == activeJobId) return;
    // اصرف الكتابات المعلّقة أولاً حتى لا تصل كتابة بعد الحذف (بند 1.6).
    await _saveChain;
    try {
      final dir = await _jobsDir();
      for (final name in ['$id.json', '$id.json.tmp', '$id.log.json', '$id.log.json.tmp']) {
        final f = File('${dir.path}/$name');
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
    jobs.removeWhere((j) => j.id == id);
    if (id == activeJobId) {
      activeJobId = '';
      leads.clear();
      activityLog.clear();
      jobQuery = '';
      jobCity = '';
      jobGrid = 1;
      jobPhase = 'done';
      jobIndex = 0;
    }
    status = 'تم حذف المهمة';
    _notify();
  }

  Future<void> clearResults() async {
    leads.clear();
    freshCount = 0;
    cachedCount = 0;
    lastError = null;
    lastPageType = '';
    await _saveJob('done', 0);
    status = 'تم مسح النتائج المحفوظة';
    _notify();
  }

  bool get canResume => jobPhase != 'done' && jobQuery.isNotEmpty && !running;

  /// وصلنا حد المهام المحفوظة — تقرأه الواجهة ثم تصفّره (بند 6.5).
  bool limitReached = false;

  bool consumeLimitReached() {
    final v = limitReached;
    limitReached = false;
    return v;
  }

  /// ترحيل: ملف job_state.json القديم يصير مهمة أولى ثم يُحذف القديم.
  /// المهمة المنقولة تبدأ بسجل فارغ (لا سجل قديم لنرحّله).
  Future<void> _migrateLegacyJob() async {
    try {
      final dir = await _docsDir();
      final legacy = File('${dir.path}/job_state.json');
      if (!await legacy.exists()) return;
      final data =
          jsonDecode(await legacy.readAsString()) as Map<String, dynamic>;
      final id = 'job_' + DateTime.now().millisecondsSinceEpoch.toString();
      final now = DateTime.now().toIso8601String();
      data['id'] = id;
      data['createdAt'] = now;
      data['updatedAt'] = now;
      data['cancelled'] = false;
      final jobsDir = await _jobsDir();
      final tmp = File('${jobsDir.path}/$id.json.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename('${jobsDir.path}/$id.json');
      await legacy.delete();
    } catch (_) {}
  }

  Future<void> _loadJobs() async {
    jobs.clear();
    try {
      final dir = await _jobsDir();
      await for (final f in dir.list()) {
        if (f is! File) continue;
        final name = f.path.split('/').last;
        if (!name.endsWith('.json') || name.endsWith('.log.json')) continue;
        final id = name.substring(0, name.length - 5);
        try {
          final data =
              jsonDecode(await f.readAsString()) as Map<String, dynamic>;
          // اسم الملف هو المعرّف الصحيح (بند 1.7): إن اختلف الحقل الداخلي
          // فالملف تالف (بقايا سباق قديم) — يُتجاهل بسطر تحذير ولا يُحذف.
          final innerId = (data['id'] ?? '').toString();
          if (innerId.isNotEmpty && innerId != id) {
            _jobFileWarnings.add('⚠️ ملف مهمة تالف تم تجاهله: $name');
            continue;
          }
          final leadsList = ((data['leads'] ?? []) as List);
          var wp = 0, we = 0;
          for (final item in leadsList) {
            final m = Map<String, dynamic>.from(item as Map);
            if ((m['phone'] ?? '').toString().isNotEmpty) wp++;
            if ((m['emails'] ?? '').toString().isNotEmpty) we++;
          }
          jobs.add(JobMeta.fromJson({
            ...data,
            'id': id,
            'totalLeads': leadsList.length,
            'withPhone': wp,
            'withEmail': we,
          }));
        } catch (_) {}
      }
    } catch (_) {}
    // النشطة: أول مهمة غير مكتملة (الأحدث نشاطاً)، وإلا الأحدث.
    if (jobs.isNotEmpty) {
      final sorted = List<JobMeta>.from(jobs)
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      JobMeta? pick;
      for (final j in sorted) {
        if (j.phase != 'done') {
          pick = j;
          break;
        }
      }
      pick ??= sorted.first;
      activeJobId = pick.id;
    }
  }

  /// علامة run_active بقيت true = التطبيق انقتل أثناء مهمة (بند 11).
  Future<void> _checkAbnormalExit() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('run_active') ?? false) {
        _abnormalPhase = prefs.getString('run_phase') ?? '';
        final at = prefs.getString('run_at') ?? '';
        lastAbnormalExit = at.isEmpty ? 'none' : at;
      }
      await prefs.setBool('run_active', false);
    } catch (e) {
      // CR-6: فشل قراءة/كتابة علامة run_active يُسجَّل.
      _log('تحذير: فشل علامة الإغلاق غير الطبيعي: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  Future<void> resumeJob([String? id]) async {
    if (running) return;
    if (id != null && id != activeJobId) {
      final ok = await openJob(id);
      if (!ok) return;
    }
    await run(jobQuery, jobCity,
        grid: jobGrid, startPhase: jobPhase, startIndex: jobIndex);
  }

  String get jobDetails {
    final phaseName = _phaseName(jobPhase);
    return 'المهمة: $jobQuery${jobCity.isEmpty ? '' : ' — $jobCity'}'
        '\nالمرحلة: $phaseName ($jobIndex خطوة منجزة)'
        '\nالنتائج المحفوظة: ${leads.length}';
  }

  Future<void> cancelJob([String? id]) async {
    if (id != null && id != activeJobId) {
      final ok = await openJob(id);
      if (!ok) return;
    }
    jobPhase = 'done';
    jobIndex = 0;
    final meta = jobById(activeJobId);
    if (meta != null) meta.cancelled = true;
    await _saveJob('done', 0);
    status = 'تم إلغاء المهمة غير المكتملة';
    _notify();
  }

  void cancel() {
    cancelled = true;
    status = 'جاري الإلغاء...';
    _notify();
  }

  /// كتابة ملف مهمة بشكل ذرّي: ملف مؤقت ثم rename (بند 1.8 — قابلة للاختبار).
  @visibleForTesting
  static Future<void> writeJobFile(
      Directory dir, String id, String snapshot) async {
    final file = File('${dir.path}/$id.json');
    // Write to a temp file then rename: a kill mid-write cannot corrupt
    // the saved job.
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(snapshot, flush: true);
    await tmp.rename(file.path);
  }

  /// يحفظ حالة المهمة (النسخة تُبنى فوراً والكتابة تتسلسل لتفادي التداخل).
  /// كل مهمة بملف خاص: jobs/<id>.json (بند 4).
  Future<void> _saveJob(String phase, int index) {
    final prevPhase = jobPhase;
    jobPhase = phase;
    jobIndex = index;
    final now = DateTime.now();
    final meta = jobById(activeJobId);
    if (meta != null) {
      meta.phase = phase;
      meta.index = index;
      meta.totalLeads = leads.length;
      meta.withPhone = withPhone;
      meta.withEmail = withEmail;
      meta.freshCount = freshCount;
      meta.cachedCount = cachedCount;
      meta.updatedAt = now;
      // بند 1.2: حقول البطاقة — النطاق والتقدم وسبب التوقف.
      meta.areasTotal = jobGrid < 1 ? 1 : jobGrid * jobGrid;
      meta.areasDone = phase == 'search' ? index : meta.areasTotal;
      meta.stopReason = cancelled
          ? 'cancelled'
          : (_quotaStopped
              ? 'quota'
              : (_haltedByGoogle
                  ? 'blocked'
                  : (lastError != null ? 'error' : '')));
    }
    // التقاط المعرّف قبل أي await — الكتابة للمعرّف الملتقَط لا لحقل
    // activeJobId الذي قد يتغير بين البناء والكتابة (بند 1.1).
    final jobId = activeJobId;
    final snapshot = jsonEncode({
      'id': jobId,
      'query': jobQuery,
      'city': jobCity,
      'grid': jobGrid,
      'phase': phase,
      'index': index,
      'freshCount': freshCount,
      'cachedCount': cachedCount,
      'createdAt': meta?.createdAt.toIso8601String() ?? now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
      'cancelled': meta?.cancelled ?? false,
      'googleInterpretedAs': meta?.googleInterpretedAs ?? '',
      'stopReason': meta?.stopReason ?? '',
      'areasDone': meta?.areasDone ?? 0,
      'areasTotal': meta?.areasTotal ?? (jobGrid < 1 ? 1 : jobGrid * jobGrid),
      'leads': leads.map((l) => l.toJson()).toList(),
    });
    _saveChain = _saveChain.then((_) async {
      // منع إحياء مهمة محذوفة: اكتب فقط إن كان المعرّف ما زال بالقائمة (بند 1.5).
      if (jobId.isEmpty || !jobs.any((j) => j.id == jobId)) return;
      try {
        final dir = await _jobsDir();
        await writeJobFile(dir, jobId, snapshot);
      } catch (e) {
        // CR-6: فشل حفظ المهمة يُسجَّل ولا يُبتلع.
        _log('تحذير: فشل حفظ المهمة ' + jobId + ': ' + e.toString(),
            level: 'warn', phase: 'system');
      }
      // علامة الجريان + المرحلة للإغلاق غير الطبيعي (بند 11).
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('run_phase', phase);
        await prefs.setString('run_at', DateTime.now().toIso8601String());
      } catch (e) {
        // CR-6: فشل كتابة علامة الإغلاق غير الطبيعي يُسجَّل.
        _log('تحذير: فشل حفظ علامة الجريان: ' + e.toString(),
            level: 'warn', phase: 'system');
      }
    });
    if (prevPhase != phase) {
      _flushLog(force: true);
    }
    return _saveChain;
  }

  /// Same as [_saveJob] but skipped when the last write was less than
  /// [minGap] ago, so a 500-lead job does not rewrite ~200 KB per lead.
  Future<void> _saveJobThrottled(String phase, int index,
      {Duration minGap = const Duration(seconds: 5)}) {
    jobPhase = phase;
    jobIndex = index;
    final now = DateTime.now();
    if (now.difference(_lastSaveAt) < minGap) return Future.value();
    _lastSaveAt = now;
    return _saveJob(phase, index);
  }

  Future<void> loadJob({bool logForDoneJob = false}) async {
    try {
      final id = activeJobId; // التقاط قبل أي await (بند 1.3)
      if (id.isEmpty) {
        leads.clear();
        activityLog.clear();
        return;
      }
      final dir = await _jobsDir();
      final file = File('${dir.path}/$id.json');
      if (await file.exists()) {
        final data =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        // إن تغيّرت المهمة أثناء القراءة لا تُطبَّق النتيجة على الحالة (بند 1.3).
        if (id != activeJobId) return;
        jobQuery = (data['query'] ?? '').toString();
        jobCity = (data['city'] ?? '').toString();
        jobGrid = (data['grid'] is int) ? data['grid'] as int : 1;
        jobPhase = (data['phase'] ?? 'done').toString();
        jobIndex = (data['index'] is int) ? data['index'] as int : 0;
        freshCount = (data['freshCount'] is int) ? data['freshCount'] as int : 0;
        cachedCount = (data['cachedCount'] is int) ? data['cachedCount'] as int : 0;
        // بند 1.2: حقول البطاقة — الملفات القديمة بدونها = افتراضي.
        final meta = jobById(id);
        if (meta != null) {
          meta.googleInterpretedAs =
              (data['googleInterpretedAs'] ?? '').toString();
          meta.stopReason = (data['stopReason'] ?? '').toString();
          meta.areasDone = (data['areasDone'] is int) ? data['areasDone'] as int : 0;
          meta.areasTotal = (data['areasTotal'] is int)
              ? data['areasTotal'] as int
              : (jobGrid < 1 ? 1 : jobGrid * jobGrid);
        }
        leads.clear();
        final list = (data['leads'] ?? []) as List<dynamic>;
        for (final item in list) {
          leads.add(Lead.fromJson(Map<String, dynamic>.from(item as Map)));
        }
        // تنظيف السجل: السجل يبدأ فاضياً — لا يُحمَّل سجل جلسة سابقة
        // لمهمة منتهية إلا بفتح صريح من المستخدم (سجل المهمة).
        if (jobPhase == 'done' && !logForDoneJob) {
          activityLog.clear();
          _logDirty = false;
        } else {
          await _loadJobLog();
        }
        status = canResume
            ? 'مهمة غير مكتملة (${leads.length} نتيجة) — اضغط استئناف'
            : 'تم استرجاع ${leads.length} نتيجة محفوظة';
        _notify();
      }
    } catch (_) {}
  }

  /// سجل النشاط المحفوظ لكل مهمة (بند 4): jobs/<id>.log.json.
  Future<void> _loadJobLog() async {
    final id = activeJobId; // التقاط قبل أي await (بند 1.3)
    activityLog.clear();
    _logDirty = false;
    try {
      if (id.isEmpty) return;
      final dir = await _jobsDir();
      final f = File('${dir.path}/$id.log.json');
      if (!await f.exists()) return;
      final list = jsonDecode(await f.readAsString()) as List<dynamic>;
      // إن تغيّرت المهمة أثناء القراءة لا تُطبَّق الأسطر على الحالة (بند 1.3).
      if (id != activeJobId) return;
      for (final item in list) {
        activityLog
            .add(LogEntry.fromJson(Map<String, dynamic>.from(item as Map)));
      }
      if (activityLog.length > 300) {
        activityLog.removeRange(0, activityLog.length - 300);
      }
      // سطر فاصل عند إعادة التشغيل: آخر سطر محفوظ قديم = إغلاق غير طبيعي.
      if (activityLog.isNotEmpty && jobPhase != 'done') {
        final last = activityLog.last.time;
        if (DateTime.now().difference(last).inMinutes >= 2) {
          activityLog.add(LogEntry(DateTime.now(), 'system', 'info',
              '— أُعيد تشغيل التطبيق، استئناف المهمة —'));
        }
      }
    } catch (_) {}
  }

  /// كتابة مخففة للسجل: كل 5 ثوانٍ كحد أقصى، أو فوراً عند force.
  Future<void> _flushLog({bool force = false}) async {
    try {
      if (!_logDirty && !force) return;
      if (!force &&
          DateTime.now().difference(_lastLogWriteAt).inSeconds < 5) {
        return;
      }
      // التقاط المعرّف قبل أي await + منع إعادة إنشاء سجل مهمة محذوفة (بند 1.2).
      final id = activeJobId;
      if (id.isEmpty || !jobs.any((j) => j.id == id)) return;
      _logDirty = false;
      _lastLogWriteAt = DateTime.now();
      final dir = await _jobsDir();
      final f = File('${dir.path}/$id.log.json');
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
          jsonEncode(activityLog.map((e) => e.toJson()).toList()),
          flush: true);
      await tmp.rename(f.path);
    } catch (e) {
      // CR-6: لا ابتلاع صامت — تحذير واحد بالسجل (المهلة 5 ثوانٍ تقطع
      // أي تسلسل متكرر لأن _lastLogWriteAt يُحدَّث قبل الكتابة).
      _log('تحذير: فشل حفظ السجل: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  /// Keeps the diagnostics report readable: HTML dumps from `probe()` are
  /// large, and a 500-place job would otherwise grow it without limit.
  /// سجل حي للأحداث يظهر بالشاشة الرئيسية أثناء التشغيل.
  final List<LogEntry> activityLog = [];

  /// تحذيرات ملفات المهام التالفة أثناء _loadJobs — تُسجَّل بعد تحميل السجل
  /// حتى لا تُمسح بتحميل سجل المهمة النشطة (بند 1.7).
  final List<String> _jobFileWarnings = [];

  /// حالة الانتظار الحالية للعرض بالواجهة (سطر "الآن" + عدّاد).
  String waitLabel = '';
  DateTime? waitEndsAt;

  /// توقف المهمة بسبب من قيود جوجل (حصة/حظر/فشل قائمة) — لا إلغاء ولا خطأ.
  bool _haltedByGoogle = false;

  /// مجاميع الكاش للمهمة (بند 7.1).
  int freshCount = 0;
  int cachedCount = 0;

  /// يعزل النص الديناميكي (أسماء الشركات) بأقواس Unicode ليبقى ترتيب
  /// السطر العربي-الإنجليزي سليماً على الشاشة.
  String _iso(String s) => '\u2068' + s + '\u2069';

  /// تشخيص فقط: نتائج الفحص العميق والتقرير — لا تُحفظ بملف المهمة.
  int deepWithMail = 0;
  int deepTotal = 0;
  int peakRssMb = 0;
  int deepMaxHtmlKb = 0;
  double deepMaxSecs = 0;

  /// سطر تشخيصي: استهلاك الذاكرة اللحظي (بند 1).
  void _memLog(String phase) {
    final mb = (ProcessInfo.currentRss / 1048576).round();
    if (mb > peakRssMb) peakRssMb = mb;
    _log('🧠 الذاكرة: ' + mb.toString() + ' MB', phase: phase);
  }

  /// تقرير تشخيصي: توزيع حالات الفحص.
  String _scanStatusDebug(List<Lead> leads) {
    var http = 0, deep = 0, err = 0, noSite = 0, social = 0;
    for (final l in leads) {
      switch (l.fetchStatus) {
        case 'http':
          http++;
          break;
        case 'deep':
          deep++;
          break;
        case 'error':
          err++;
          break;
        case 'no_website':
          noSite++;
          break;
        case 'social_only':
          social++;
          break;
      }
    }
    return 'scan_status: http=' +
        http.toString() +
        ' | deep=' +
        deep.toString() +
        ' | error=' +
        err.toString() +
        ' | no_website=' +
        noSite.toString() +
        ' | social_only=' +
        social.toString();
  }

  /// تقرير تشخيصي: أسباب فشل فتح المواقع (scanNote لشركات error).
  String _scanErrorsDebug(List<Lead> leads) {
    final counts = <String, int>{};
    for (final l in leads) {
      if (l.fetchStatus != 'error') continue;
      final k = l.scanNote.isEmpty ? 'غير محدد' : l.scanNote;
      counts[k] = (counts[k] ?? 0) + 1;
    }
    if (counts.isEmpty) return '(لا يوجد)';
    return counts.entries
        .map((e) => e.key + '=' + e.value.toString())
        .join(', ');
  }

  void _log(String msg,
      {String phase = 'system',
      String level = 'info',
      List<String> chips = const []}) {
    activityLog.add(LogEntry(DateTime.now(), phase, level, msg, chips));
    if (activityLog.length > 300) {
      activityLog.removeRange(0, activityLog.length - 300);
    }
    _logDirty = true;
    _flushLog();
    // تخميد التحديثات بالخلفية عبر _notify — لا إعادة بناء بكل سطر (بند 6.1).
    _notify();
  }

  /// صفحة فيها روابط = صفحة ناجحة مهما كان شكل الخريطة.
  SearchPage? _usable(SearchPage? p) {
    if (p != null && p.status == 'no-feed' && p.count > 0) {
      // CR-5: الحفاظ على stopReason وarticles عند الترقية إلى ok —
      // سبب وقف التمرير محسوب ولا يُفقد من السجل.
      return SearchPage('ok', p.linksJson, p.url, p.count,
          stopReason: p.stopReason, articles: p.articles);
    }
    return p;
  }

  void _debug(String line) {
    debugReport += line;
    if (debugReport.length > 20000) {
      debugReport = '... (تم قص أول جزء من التقرير)\n'
          '${debugReport.substring(debugReport.length - 16000)}';
    }
  }

  // -------------------------------------------------------------- helpers ----

  double _ratingNum(Lead l) =>
      double.tryParse(l.rating.replaceAll(',', '.')) ?? 0;

  /// Text shown to the user for each page status.
  String _pageStatusMessage(String st) {
    switch (st) {
      case 'init-error':
        return 'تعذر تشغيل المتصفح المخفي — حدّث Android System WebView من متجر Play ثم أعد المحاولة';
      case 'timeout':
        return 'الشبكة بطيئة — صفحة البحث تجاوزت المهلة. جرّب اتصالاً أسرع أو أعد المحاولة';
      case 'nav-error':
        return 'فشل تحميل الصفحة (خطأ تنقل) — أعد المحاولة، وحدّث Android System WebView';
      case 'page-error':
        return 'جوجل/المتصفح أعادا خطأ تحميل للصفحة';
      case 'load-error':
      default:
        return 'تعذر تحميل صفحة البحث — تأكد من الإنترنت';
    }
  }

  /// Strips icons, emoji and the "Phone:" label Google puts in aria-labels.
  ///
  /// Google's aria-label for a phone is often `📞 +970 59 ...`. The private-use
  /// block covers its icon font, and the symbol/pictograph blocks cover real
  /// emoji, so both are removed before the number is kept.
  String cleanPhone(String s) {
    // Google's aria-label is "Phone: +966 ..." in English, but in Arabic it
    // is "الهاتف: +966 ..." / "هاتف: ..." / "رقم الهاتف: ...", and the label
    // is followed by the number with no space: the ":" test in stripLabel
    // needs the space, so the Arabic label is removed first.
    var v = normalizeDigits(s)
        .replaceAll(RegExp(r'[\uE000-\uF8FF]'), '')
        .replaceFirst(
            RegExp(r'^\s*(?:رقم\s+)?(?:الهاتف|هاتف|الجوال|جوال|التليفون|تليفون)\s*[:：]\s*'),
            '')
        .trim();
    v = stripLabel(v);
    // امتداد الهاتف (مثل "ext 123") ليس جزءاً من الرقم (بند 6.4).
    v = v.replaceFirst(
        RegExp(r'\s*(?:ext|extension|تحويلة)\.?\s*\d+\s*$',
            caseSensitive: false),
        '');
    return v.replaceAll(RegExp(r'[^\d+ ()-]'), '').trim();
  }

  String _cleanWeb(String s) {
    var v = s.trim();
    var scheme = 'https://';
    if (v.startsWith('https://')) {
      v = v.substring(8);
    } else if (v.startsWith('http://')) {
      scheme = 'http://';
      v = v.substring(7);
    }
    v = v.split('?').first.split('#').first;
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    if (v.isEmpty) return '';
    return '$scheme$v';
  }

  String _cleanAddr(String s) {
    final v = s
        .replaceAll(RegExp(r'[\uE000-\uF8FF]'), '')
        .replaceFirst(RegExp(r'^\s*(?:العنوان|عنوان)\s*[:：]\s*'), '')
        .trim();
    return stripLabel(v);
  }

  List<Lead> filter(String q) {
    if (q.trim().isEmpty) return leads;
    final k = q.trim().toLowerCase();
    return leads
        .where((l) =>
            l.title.toLowerCase().contains(k) ||
            l.emails.toLowerCase().contains(k) ||
            l.category.toLowerCase().contains(k) ||
            l.phone.toLowerCase().contains(k) ||
            l.website.toLowerCase().contains(k) ||
            l.address.toLowerCase().contains(k))
        .toList();
  }
}
