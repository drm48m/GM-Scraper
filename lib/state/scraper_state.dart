import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/task_handler.dart';
import '../core/text_utils.dart';
import '../core/whatsapp_utils.dart';
import '../models/job_meta.dart';
import '../models/lead.dart';
import '../scraper/maps_client.dart';
import '../scraper/maps_webview_scanner.dart';
import '../scraper/site_scanner.dart';
import 'cache_repository.dart';
import 'job_repository.dart';
import 'estimate.dart';
import 'job_log.dart';
import '../export/auto_snapshot.dart';
import '../export/export_columns.dart';
import 'quota_auto_resume.dart';
import 'scrape_settings.dart';

export 'cache_repository.dart';
export 'estimate.dart';
export 'job_log.dart';
export 'job_repository.dart';
export 'scrape_settings.dart';

part 'state_unit.dart';
part 'job_manager.dart';
part 'quota_tracker.dart';
part 'notification_service.dart';
part 'search_coordinator.dart';
part 'details_processor.dart';
part 'site_scan_coordinator.dart';

/// إصدار التطبيق — يظهر بالتقرير والشاشة الرئيسية。
const String kAppVersion = '1.6.2';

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


/// حالة التطبيق: يشغّل المهمة ويحدّث التقدم والنتائج.
class ScraperState extends ChangeNotifier {
  final ScrapeSettings settings = ScrapeSettings();
  final CacheRepository _cacheRepo = CacheRepository();
  final JobRepository _jobsRepo = JobRepository();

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
  int jobKeywordIndex = 0;

  /// كل المهام المحفوظة + المهمة النشطة (بند 4).
  final List<JobMeta> jobs = [];
  String activeJobId = '';

  /// مجلد مؤقت للاختبارات بدل getApplicationDocumentsDirectory (بند 4).
  @visibleForTesting
  Directory? debugDocsDir;

  Future<Directory> _docsDir() =>
      _jobsRepo.docsDir(debugDocsDir: debugDocsDir);

  final Random _rng = Random();
  List<int> _detailTimes = [];
  int _googlePages = 0;
  int _blockStrikes = 0;
  int _probesLeft = 3;
  bool _halted = false;

  /// توقفت المهمة لبلوغ حصة التفاصيل (بند 2.3) — لا يُخلط مع الحظر.
  bool _quotaStopped = false;
  bool _serviceHeld = false;

  /// R4c: الاستئناف التلقائي بعد فتح الحصة — مؤقت واحد فقط.
  final QuotaAutoResume autoResume = QuotaAutoResume();

  /// 4د: الحفظ التلقائي — رقم الملف التالي + مفاتيح الشركات المصدَّرة.
  int autoExportIndex = 1;
  List<String> autoExportedIds = [];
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

  int get cacheSize => _cacheRepo.size;
  int get cacheBytes => _cacheRepo.approxBytes;
  List<String> get cacheTitles => _cacheRepo.cachedTitles();
  Future<void> clearCacheTitles(Set<String> titles) async {
    _cacheRepo.removeByTitles(titles);
    await _cacheRepo.save();
    notifyListeners();
  }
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
    autoResume.cancel();
    super.dispose();
  }

  /// نبضة القلب (بند 11) — تبدأ عند التشغيل وتُلغى في [dispose] (B5).
  void _startHeartbeat() {
    _lastBeatAt = DateTime.now();
    _beatTicks = 0;
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) => _beat());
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
    await _cacheRepo.load();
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





  /// تحويل نتيجة طلب الخدمة إلى نص — قابلة للاختبار بدون جهاز (معايير القبول).
  @visibleForTesting
  static String describeServiceResult(Object? r) {
    if (r is ServiceRequestFailure) return 'failed: ' + r.error.toString();
    return 'ok';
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
      {int grid = 1,
      String startPhase = 'search',
      int startIndex = 0,
      bool startNewInstead = false}) async {
    if (running || query.trim().isEmpty) return;
    final q = stripInvisible(query);
    final c = stripInvisible(city);
    // سلامة: مهمة غير مكتملة بنفس البحث والمدينة تُكمَّل — لا بطاقة مكررة.
    var isResume = !(startPhase == 'search' && startIndex == 0);
    final existing = findIncompleteJob(q, c);
    if (!isResume && existing != null) {
      if (startNewInstead) {
        // M7/الخطأ 15: المستخدم اختار مهمة جديدة — القديمة تُلغى (نتائجها
        // محفوظة بالنتائج المحفوظة) حتى لا تلتبس المهمتان.
        await cancelJob(existing.id);
      } else {
        await openJob(existing.id);
        startPhase = jobPhase;
        startIndex = jobIndex;
        isResume = true;
      }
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
        // M7/الخطأ 1: الفحص المبكر لا يغيّر مرحلة الاستئناف إطلاقاً.
        await runEarlyScanPreservingPhase(() => _phaseScan(scanner, siteBrowser));
        status = savedStatus;
        lastError = savedError;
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
        // M7/الخطأ 3: بقيت شركات بلا تفاصيل (حد maxSites) — لا تُعلَّم مكتملة.
        final missing = pendingDetailsCount;
        if (missing > 0) {
          status =
              'ناقص تفاصيل ' + missing.toString() + ' شركة (حد "أقصى عدد شركات": ' + settings.maxSites.toString() + ') — ارفع الحد واستأنف';
          progress = 0.9;
          await _saveJob('enrich', jobIndex);
        } else {
          status = 'تم بنجاح ✅ — ${leads.length} نتيجة';
          progress = 1;
          await _saveJob('done', 0);
        }
      }
    } catch (e) {
      lastError = 'خطأ غير متوقع: $e';
      status = 'توقفت المهمة بسبب خطأ — النتائج محفوظة ويمكن الاستئناف';
      // Point the resume at a phase that still has work. If this run was a
      // resume and it crashed again, resuming at the same phase would restart
      // the same step forever, so an enrich/scan crash falls back to 'search'.
      // M7/الخطأ 1: أثناء الفحص المبكر نعود للمرحلة المحفوظة قبله.
      final ph = _earlyScanActive
          ? _earlyKeepPhase
          : switch (jobPhase) {
              'search' => 'search',
              'enrich' => startPhase == 'enrich' ? 'search' : 'enrich',
              _ => leads.isEmpty ? 'search' : 'scan',
            };
      await _saveJob(ph,
          _earlyScanActive ? _earlyKeepIndex : (ph == 'search' ? 0 : jobIndex));
    } finally {
      _heartbeat?.cancel();
      _heartbeat = null;
      await browser.dispose();
      await siteBrowser.dispose();
      await _cacheLeads();
      // 4د: الحفظ التلقائي بالدفعة (مجلد بتاريخ البحث) + الملف المدموج عند الاكتمال.
      if (settings.autoSnapshot && leads.isNotEmpty) {
        await _autoSnapshotNow(merged: jobPhase == 'done');
      }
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
      // R4c: الاستئناف التلقائي بعد فتح الحصة — يُلغى بأي تشغيل جديد.
      if (_quotaStopped && !cancelled && settings.autoResumeQuota) {
        final at = quotaResumeAt;
        _log('⏰ سيتم الاستئناف التلقائي عند فتح الحصة', phase: 'system');
        autoResume.schedule(at,
            onResume: () => resumeJob(),
            guard: () => !running && !cancelled && jobPhase != 'done');
      } else {
        autoResume.cancel();
      }
      _notify();
      await _pushNotification();
    }
  }

  // -------------------------------------------------------------- phase 1 ----




  // -------------------------------------------------------------- phase 2 ----




  // -------------------------------------------------------------- phase 3 ----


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
        status = label.replaceAll(RegExp(r'\s*—$'), '').trim();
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





  // --- معايرة التقدير (بند 3.3) — بالذاكرة فقط ---
  final List<double> _detailSecSamples = <double>[];
  final List<double> _siteSecSamples = <double>[];
  final List<double> _deepSecSamples = <double>[];







  // ---------------------------------------------------------------- cache ----

  String _identityFor(Lead lead) => _cacheRepo.identityFor(lead);

  bool _applyCache(Lead l) => _cacheRepo.applyCache(l);

  Future<void> _cacheLeads() =>
      _cacheRepo.cacheLeads(leads, scanSites: settings.scanSites);

  /// 4د: يصدّر الدفعة الجديدة (الشركات غير المصدَّرة) كملف مرقّم،
  /// وعند [merged] يكتب الملف النهائي المدموج — بلا حذف للملفات المرقّمة.
  Future<void> _autoSnapshotNow({required bool merged}) async {
    try {
      final folder = AutoSnapshot.folderLabel(
          jobQuery, jobById(activeJobId)?.createdAt ?? DateTime.now());
      final hidden = await ExportColumns.loadHidden();
      final batch = [
        for (final l in leads)
          if (!autoExportedIds.contains(AutoSnapshot.keyOf(l))) l
      ];
      if (batch.isNotEmpty) {
        final path = await AutoSnapshot.exportBatch(batch,
            folder: folder, fileNo: autoExportIndex, hidden: hidden);
        if (path.isNotEmpty) {
          for (final l in batch) {
            autoExportedIds.add(AutoSnapshot.keyOf(l));
          }
          _log('📁 الحفظ التلقائي — ملف ' +
              autoExportIndex.toString() +
              ': ' +
              path.split('/').last +
              ' (' +
              batch.length.toString() +
              ' نتيجة)',
              phase: 'system');
          autoExportIndex++;
        }
      }
      if (merged && leads.isNotEmpty) {
        final p = await AutoSnapshot.exportMerged(leads,
            folder: folder, hidden: hidden);
        if (p.isNotEmpty) {
          _log('📁 الملف النهائي المدموج: ' + p.split('/').last,
              phase: 'system', level: 'success');
        }
      }
    } catch (e) {
      _log('تحذير: فشل الحفظ التلقائي: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  Future<void> clearCache() async {
    await _cacheRepo.clear();
    notifyListeners();
  }

  // ---------------------------------------------------------- job control ----

  Future<Directory> _jobsDir() =>
      _jobsRepo.jobsDir(debugDocsDir: debugDocsDir);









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
          Directory dir, String id, String snapshot) =>
      JobRepository.writeJobFile(dir, id, snapshot);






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
  // ------------------------ الوحدات المستقلة (M5b) ------------------------
  /// وحدة المهام — كلاس حقيقي مستقل (يُختبر مباشرة: JobManager(state)).
  late final JobManager jobManager = JobManager(this);

  /// وحدة الحصة والقياس.
  late final QuotaTracker quotaTracker = QuotaTracker(this);

  // —— مندوبات وحدة المهام (الواجهة العامة كما هي تماماً) ——
  Future<bool> createJob(String query, String city, int grid) =>
      jobManager.createJob(query, city, grid);
  Future<void> deleteJob(String id) => jobManager.deleteJob(id);
  Future<bool> openJob(String id) => jobManager.openJob(id);
  Future<void> loadJob({bool logForDoneJob = false}) =>
      jobManager.loadJob(logForDoneJob: logForDoneJob);
  Future<void> _loadJobs() => jobManager._loadJobs();
  Future<void> _saveJob(String phase, int index) =>
      jobManager._saveJob(phase, index);
  /// للاختبار فقط (M6): استدعاء الحفظ المخفّف مباشرة.
  @visibleForTesting
  Future<void> debugSaveThrottled(String phase, int index) =>
      jobManager._saveJobThrottled(phase, index, minGap: Duration.zero);

  Future<void> _saveJobThrottled(String phase, int index,
          {Duration minGap = const Duration(seconds: 5)}) =>
      jobManager._saveJobThrottled(phase, index, minGap: minGap);
  Future<void> _migrateLegacyJob() => jobManager._migrateLegacyJob();
  Future<void> _loadJobLog() => jobManager._loadJobLog();
  Future<void> _flushLog({bool force = false}) =>
      jobManager._flushLog(force: force);
  JobMeta? findIncompleteJob(String query, String city) =>
      jobManager.findIncompleteJob(query, city);
  JobMeta? jobById(String id) => jobManager.jobById(id);
  List<JobMeta> get sortedJobs => jobManager.sortedJobs;
  List<JobMeta> get incompleteJobs => jobManager.incompleteJobs;
  List<JobMeta> get savedResultsJobs => jobManager.savedResultsJobs;

  // —— مندوبات وحدة الحصة ——
  bool _detailQuotaOk() => quotaTracker._detailQuotaOk();
  void _recordDetail() => quotaTracker._recordDetail();
  Future<void> _loadDetailTimes() => quotaTracker._loadDetailTimes();
  void _sampleTime(List<double> bucket, double secs) =>
      quotaTracker._sampleTime(bucket, secs);
  bool get calibrated => quotaTracker.calibrated;
  Estimate? get estimateNow => quotaTracker.estimateNow;
  DateTime get quotaResumeAt => quotaTracker.quotaResumeAt;

  /// وحدة الإشعارات.
  late final NotificationService notifications = NotificationService(this);
  /// وحدة تنسيق البحث.
  late final SearchCoordinator searchCoordinator = SearchCoordinator(this);
  /// وحدة التفاصيل.
  late final DetailsProcessor detailsProcessor = DetailsProcessor(this);
  /// وحدة فحص المواقع.
  late final SiteScanCoordinator siteScanCoordinator = SiteScanCoordinator(this);

  // —— مندوبات الوحدات الأربع (الواجهة العامة كما هي تماماً) ——
  Future<void> _pushNotification({String extra = ''}) => notifications._pushNotification(extra: extra);
  Future<void> _startForeground() => notifications._startForeground();
  Future<String> testNotification() => notifications.testNotification();
  void _schedulePush(Duration delay) => notifications._schedulePush(delay);
  String _pushTitle() => notifications._pushTitle();
  String _pushBody({String extra = ''}) => notifications._pushBody(extra: extra);
  Future<void> _phaseSearch( MapsClient maps, MapsBrowser browser, int startPoint) => searchCoordinator._phaseSearch(maps, browser, startPoint);
  String _noFeedMessage() => searchCoordinator._noFeedMessage();
  Future<SearchPage?> _searchWithRetry(MapsBrowser b, String url, {String liteQuery = ''}) => searchCoordinator._searchWithRetry(b, url, liteQuery: liteQuery);
  Future<bool> _afterGooglePage() => searchCoordinator._afterGooglePage();
  Future<bool> _handleBlock(MapsBrowser b) => searchCoordinator._handleBlock(b);
  SearchPage? _usable(SearchPage? p) => searchCoordinator._usable(p);
  String _pageStatusMessage(String st) => searchCoordinator._pageStatusMessage(st);
  Future<void> _phaseEnrich(MapsBrowser browser) => detailsProcessor._phaseEnrich(browser);
  void _applyDetails(Lead l, PlaceDetails d) => detailsProcessor._applyDetails(l, d);
  bool _applySocialWebsite(Lead l, String raw) => detailsProcessor._applySocialWebsite(l, raw);
  Future<void> _phaseScan(SiteScanner scanner, MapsBrowser siteBrowser) => siteScanCoordinator._phaseScan(scanner, siteBrowser);
  void _memLog(String phase) => siteScanCoordinator._memLog(phase);
  String _scanStatusDebug(List<Lead> leads) => siteScanCoordinator._scanStatusDebug(leads);
  String _scanErrorsDebug(List<Lead> leads) => siteScanCoordinator._scanErrorsDebug(leads);


  // ------------------------ M7 — إصلاحات المراجعة (الدفعة 1) ------------------------

  /// عدد الشركات التي تبقّت بلا تفاصيل (لم تُجمع أو فشلت).
  int get pendingDetailsCount =>
      leads.where((l) => !l.detailsDone && l.mapsUrl.isNotEmpty).length;

  /// M7/الخطأ 7: إحداثيات المدينة المحفوظة (lat,lng) — للاستئناف.
  String cityCenter = '';

  /// M7/الخطأ 5: مناطق البحث التي فشلت (تُعاد بالاستئناف).
  List<int> failedAreas = [];

  bool _earlyScanActive = false;
  String _earlyKeepPhase = 'done';
  int _earlyKeepIndex = 0;

  /// ينفّذ فحصاً مبكراً للمواقع دون تغيير مرحلة الاستئناف إطلاقاً (الخطأ 1).
  Future<void> runEarlyScanPreservingPhase(Future<void> Function() scan) async {
    final keepPhase = jobPhase;
    final keepIndex = jobIndex;
    _earlyScanActive = true;
    _earlyKeepPhase = keepPhase;
    _earlyKeepIndex = keepIndex;
    try {
      await scan();
    } finally {
      _earlyScanActive = false;
      jobPhase = keepPhase;
      jobIndex = keepIndex;
    }
    await _saveJob(keepPhase, keepIndex);
  }

  /// زر "أكمل النواقص" (الخطأ 2 + استرجاع المهام القديمة): يُفرّغ no_website
  /// للشركات التي لم تُجمع تفاصيلها بعد ويعيد المهمة لمرحلة التفاصيل.
  Future<void> repairIncompleteDetails() async {
    var fixed = 0;
    for (final l in leads) {
      if (!l.detailsDone && l.fetchStatus == 'no_website') {
        l.fetchStatus = '';
        fixed++;
      }
    }
    if (jobPhase == 'scan' || jobPhase == 'done') {
      jobPhase = 'enrich';
      jobIndex = 0;
    }
    _log('🔧 أكمل النواقص: ' + fixed.toString() + ' شركة تُعاد لجمع التفاصيل',
        phase: 'system', level: fixed > 0 ? 'success' : 'info');
    await _saveJob(jobPhase, jobIndex);
    _notify();
  }

}
