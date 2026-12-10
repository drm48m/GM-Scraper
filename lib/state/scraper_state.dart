import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/task_handler.dart';
import '../models/lead.dart';
import '../scraper/maps_client.dart';
import '../scraper/maps_webview_scanner.dart';
import '../scraper/site_scanner.dart';
import 'place_cache.dart';

/// إعدادات المهمة القابلة للتعديل من شاشة الإعدادات (تنحفظ على الجهاز).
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
  bool desktopBrowser = false; // الافتراضي: متصفح بشكل جوال (بصمة مطابقة للجهاز)
  bool debugMode = true;

  /// 'auto' | 'ar' | 'en' | '' — passed to Google as `hl`. Empty means the
  /// WebView and the IP decide, which is the safest fingerprint.
  String language = '';

  /// Switches to the desktop layout once when the mobile layout shows no
  /// result list, instead of asking the user to do it from settings.
  bool autoFallback = true;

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
      desktopBrowser = p.getBool('desktopBrowser') ?? desktopBrowser;
      debugMode = p.getBool('debugMode') ?? debugMode;
      language = p.getString('language') ?? language;
      autoFallback = p.getBool('autoFallback') ?? autoFallback;
      if (delayMaxMs < delayMinMs) delayMaxMs = delayMinMs;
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
      await p.setBool('desktopBrowser', desktopBrowser);
      await p.setBool('debugMode', debugMode);
      await p.setString('language', language);
      await p.setBool('autoFallback', autoFallback);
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

  final Random _rng = Random();
  List<int> _detailTimes = [];
  int _googlePages = 0;
  int _blockStrikes = 0;
  int _probesLeft = 3;
  bool _halted = false;
  bool _serviceHeld = false;
  String _lastPushed = '';
  Future<void> _saveChain = Future.value();
  DateTime _lastSaveAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Set when the mobile layout showed no result list and we switched to the
  /// desktop layout for the rest of this job.
  bool _desktopSwitched = false;
  int _noFeedStrikes = 0;

  int get cacheSize => _cache.length;
  int get withPhone => leads.where((l) => l.phone.isNotEmpty).length;
  int get withEmail => leads.where((l) => l.emails.isNotEmpty).length;

  // ------------------------------------------------------------ lifecycle ----

  Future<void> init() async {
    await settings.load();
    await _cache.load();
    await _loadDetailTimes();
    await loadJob();
    notifyListeners();
  }

  void refresh() => _notify();

  Future<void> saveSettings() => settings.save();

  void _notify() {
    notifyListeners();
    _pushNotification();
  }

  Future<void> _pushNotification() async {
    if (status == _lastPushed) return;
    _lastPushed = status;
    try {
      await FlutterForegroundTask.updateService(notificationText: status);
    } catch (_) {}
  }

  Future<void> _startForeground() async {
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(
            notificationText: 'جاري جمع البيانات...');
      } else {
        await FlutterForegroundTask.startService(
          notificationTitle: 'GM Scraper',
          callback: startCallback,
          notificationText: 'جاري جمع البيانات...',
        );
      }
      _serviceHeld = false;
    } catch (_) {
      lastError = 'تعذر تشغيل الخدمة الأمامية — قد تتوقف المهمة عند إغلاق التطبيق';
    }
  }

  /// لما المهمة تخلص والتطبيق بالخلفية نخلي الإشعار ظاهر بالنتيجة،
  /// وأول ما ترجع للتطبيق منسكّر الخدمة.
  Future<void> onAppResumed() async {
    if (_serviceHeld && !running) {
      _serviceHeld = false;
      try {
        await FlutterForegroundTask.stopService();
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------------ run ----

  Future<void> run(String query, String city,
      {int grid = 1, String startPhase = 'search', int startIndex = 0}) async {
    if (running || query.trim().isEmpty) return;
    running = true;
    cancelled = false;
    _halted = false;
    lastError = null;
    _googlePages = 0;
    _blockStrikes = 0;
    _probesLeft = 3;
    jobQuery = query.trim();
    jobCity = city.trim();
    jobGrid = grid;
    if (startPhase == 'search' && startIndex == 0) {
      debugReport = '';
      lastPageType = '';
      leads.clear();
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
    _desktopSwitched = false;
    _noFeedStrikes = 0;
    var browser = MapsBrowser(desktop: settings.desktopBrowser);
    final siteBrowser = MapsBrowser(desktop: false);

    try {
      final order =
          startPhase == 'search' ? 0 : (startPhase == 'enrich' ? 1 : 2);

      if (order == 0) {
        await _phaseSearch(maps, browser, startPhase == 'search' ? startIndex : 0);
        if (!cancelled && !_halted) await _saveJob('enrich', 0);
      }
      if (order <= 1 && !cancelled && !_halted && leads.isNotEmpty) {
        await _phaseEnrich(browser);
        if (!cancelled && !_halted) await _saveJob('scan', 0);
      }
      if (order <= 2 &&
          !cancelled &&
          !_halted &&
          settings.scanSites &&
          leads.isNotEmpty) {
        await _phaseScan(scanner, siteBrowser);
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
        status = 'تم بنجاح ✅ — ${leads.length} نتيجة';
        progress = 1;
        await _saveJob('done', 0);
      }
    } catch (e) {
      lastError = 'خطأ غير متوقع: $e';
      status = 'توقفت المهمة بسبب خطأ — النتائج محفوظة ويمكن الاستئناف';
      await _saveJob(jobPhase == 'done' ? 'search' : jobPhase, jobIndex);
    } finally {
      await browser.dispose();
      await siteBrowser.dispose();
      await _cacheLeads();
      try {
        await WakelockPlus.disable();
      } catch (_) {}
      final st = WidgetsBinding.instance.lifecycleState;
      final inBackground = st != null && st != AppLifecycleState.resumed;
      if (inBackground) {
        _serviceHeld = true;
      } else {
        try {
          await FlutterForegroundTask.stopService();
        } catch (_) {}
      }
      running = false;
      _notify();
    }
  }

  // -------------------------------------------------------------- phase 1 ----

  Future<void> _phaseSearch(
      MapsClient maps, MapsBrowser browser, int startPoint) async {
    phaseLabel = 'البحث';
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
    }

    final searchQuery = jobCity.isEmpty ? jobQuery : '$jobQuery in $jobCity';
    final seen = <String>{for (final l in leads) l.placeId};
    var active = browser;

    for (var p = startPoint; p < points.length; p++) {
      if (cancelled || _halted) break;
      status = 'البحث في خرائط جوجل (منطقة ${p + 1} من ${points.length})...';
      progress = 0.05 + 0.35 * p / points.length;
      _notify();

      final pt = points[p];
      final url = MapsClient.buildSearchUrl(searchQuery,
          lat: pt?[0], lng: pt?[1], hl: settings.language);
      var page = await _searchWithRetry(active, url);
      if (page == null) break;

      // Mobile layout sometimes has no result list at all. Instead of telling
      // the user to change a setting, switch once to the desktop layout on a
      // fresh session and retry this same area.
      if (page.status == 'no-feed' && !active.desktop && settings.autoFallback) {
        _noFeedStrikes++;
        if (settings.debugMode) {
          _debug('no-feed (محاولة $_noFeedStrikes) — التحويل لوضع سطح المكتب\n');
        }
        status = 'ما ظهرت القائمة — إعادة المحاولة بوضع سطح المكتب...';
        _notify();
        final switched = MapsBrowser(desktop: true);
        final ok = await switched.restart();
        if (ok) {
          await active.dispose();
          active = switched;
          browser = switched;
          _desktopSwitched = true;
          // A new session means a new fingerprint; pace it like a new visit.
          if (!await _sleep(Duration(seconds: 8 + _rng.nextInt(10)))) break;
          page = await _searchWithRetry(active, url);
          if (page == null) break;
        } else {
          await switched.dispose();
        }
      }

      lastPageType = page.status;
      if ((page.status == 'no-feed' || page.status == 'no-data') &&
          settings.debugMode &&
          _probesLeft > 0) {
        _probesLeft--;
        _debug('probe(search): ${await active.probe()}\n');
      }
      if (page.status == 'no-feed') {
        lastError = _desktopSwitched
            ? 'ما ظهرت قائمة النتائج حتى بوضع سطح المكتب — جرّب صياغة بحث مختلفة أو مدينة قريبة'
            : 'ما ظهرت قائمة النتائج — لو تكرر، جرّب وضع سطح المكتب من الإعدادات (متقدم)';
      }
      if (page.status == 'consent') {
        lastError =
            'جوجل عرضت صفحة موافقة ولم أقدر أتجاوزها — جرّب شبكة ثانية أو افتح خرائط جوجل مرة بالمتصفح';
        status = 'توقف: صفحة موافقة من جوجل';
        _halted = true;
        break;
      }
      if (page.status == 'load-error') {
        lastError = 'تعذر تحميل صفحة البحث — تأكد من الإنترنت';
      }

      var found = maps.parseLinks(page.linksJson);
      if (found.isEmpty && page.status != 'load-error') {
        found = maps.parseHtmlLinks(await active.currentHtml());
      }
      if (settings.debugMode) {
        _debug(
            '--- منطقة ${p + 1} ---\nstatus=${page.status} | links=${page.count} | leads=${found.length}\n');
      }
      for (final l in found) {
        if (seen.add(l.placeId)) {
          _applyCache(l);
          leads.add(l);
        }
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

  Future<SearchPage?> _searchWithRetry(MapsBrowser b, String url) async {
    // Bounded: a browser that keeps returning the block page must not loop
    // forever (each `_handleBlock` already waits 10-30 minutes).
    for (var attempt = 0; attempt < 3 && !cancelled; attempt++) {
      final page = await b.searchPage(url, isCancelled: () => cancelled);
      if (page.status == 'blocked') {
        if (!await _handleBlock(b)) {
          _halted = true;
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
    }
    return null;
  }

  // -------------------------------------------------------------- phase 2 ----

  Future<void> _phaseEnrich(MapsBrowser browser) async {
    phaseLabel = 'جمع التفاصيل';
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
        break;
      }
      final l = leads[i];
      status = 'جمع تفاصيل الشركات (${k + 1} من ${pending.length})...';
      _notify();

      PlaceDetails? d;
      var attempts = 0;
      while (!cancelled && attempts < 3) {
        attempts++;
        d = await browser.placeDetails(l.mapsUrl);
        if (d.blocked) {
          if (!await _handleBlock(browser)) {
            _halted = true;
            d = null;
            break;
          }
          continue;
        }
        break;
      }
      if (attempts >= 3 && d != null && d.blocked) {
        _halted = true;
        lastError = 'جوجل رفضت صفحات التفاصيل أكثر من 3 مرات — أوقفت المهمة';
        status = 'توقف: حظر من جوجل';
      }
      if (_halted || cancelled || d == null) break;

      _recordDetail();
      if (!d.ok && settings.debugMode && _probesLeft > 0) {
        _probesLeft--;
        _debug('probe(details): ${await browser.probe()}\n');
      }
      if (d.ok) {
        _blockStrikes = 0;
        _applyDetails(l, d);
        l.detailsDone = true;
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
    if (d.phone.isNotEmpty) l.phone = _cleanPhone(d.phone);
    if (d.web.isNotEmpty) l.website = _cleanWeb(d.web);
    if (d.addr.isNotEmpty) l.address = _cleanAddr(d.addr);
    // The details page is authoritative: a place without a rating (new place)
    // must not keep a rating that was read from a neighbouring card.
    final r = RegExp(r'([0-5][.,]\d)').firstMatch(d.rating);
    l.rating = r == null ? '' : r.group(1)!.replaceAll(',', '.');
    final rv = RegExp(r'[\d,.]+').firstMatch(d.reviews);
    l.reviewCount =
        rv == null ? '' : rv.group(0)!.replaceAll(RegExp(r'[,.]'), '');
    if (l.category.isEmpty && d.category.isNotEmpty) {
      l.category = d.category.trim();
    }
  }

  // -------------------------------------------------------------- phase 3 ----

  Future<void> _phaseScan(SiteScanner scanner, MapsBrowser siteBrowser) async {
    phaseLabel = 'فحص المواقع';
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
          await scanner.scan(l, withSocials: settings.withSocials);
        } catch (_) {
          l.fetchStatus = 'error';
        }
        l.updateScore();
        done++;
        progress = 0.7 + 0.2 * done / todo.length;
        status = 'فحص مواقع الشركات ($done من ${todo.length})...';
        if (done % 5 == 0) _saveJobThrottled('scan', done);
        _notify();
      }
    }

    if (todo.isNotEmpty) {
      await Future.wait(List.generate(4, (_) => worker()));
    }
    await _saveJob('scan', done);

    if (settings.deepScan && !cancelled) {
      phaseLabel = 'فحص عميق';
      final deep = <int>[
        for (var i = 0; i < limit; i++)
          if (leads[i].emails.isEmpty &&
              leads[i].website.isNotEmpty &&
              (leads[i].fetchStatus == 'http' || leads[i].fetchStatus == 'error'))
            i
      ];
      var di = 0;
      for (final i in deep) {
        if (cancelled) break;
        final l = leads[i];
        status = 'فحص عميق للمواقع (${di + 1} من ${deep.length})...';
        _notify();
        var site = l.website.trim();
        if (!site.startsWith('http')) site = 'https://$site';
        final html = await siteBrowser.renderSite(site);
        if (html != null) {
          scanner.collectFromHtml(html, l, withSocials: settings.withSocials);
          l.fetchStatus = 'deep';
          l.updateScore();
        }
        di++;
        progress = 0.9 + 0.1 * di / deep.length;
        if (di % 5 == 0) await _saveJobThrottled('scan', done + di);
        _notify();
      }
      await _saveJob('scan', done + di);
    }
  }

  // ------------------------------------------------ pacing & ban protection ----

  Future<bool> _sleep(Duration d, {String? label}) async {
    final end = DateTime.now().add(d);
    var lastSec = -1;
    while (true) {
      if (cancelled) return false;
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero) return true;
      // Update the label once per second: 500ms tick with a 30-minute wait
      // used to rebuild the UI 3600 times.
      if (label != null && left.inSeconds != lastSec) {
        lastSec = left.inSeconds;
        status = '$label ${_fmt(left)}';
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

  Future<void> _loadDetailTimes() async {
    try {
      final p = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      _detailTimes = (p.getStringList('detail_times') ?? [])
          .map((e) => int.tryParse(e) ?? 0)
          .where((t) => now - t <= 3600000)
          .toList();
    } catch (_) {}
  }

  // ---------------------------------------------------------------- cache ----

  void _applyCache(Lead l) {
    final c = _cache.get(l.placeId);
    if (c != null) l.copyFrom(c);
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

  Future<void> clearResults() async {
    leads.clear();
    jobPhase = 'done';
    jobIndex = 0;
    await _saveJob('done', 0);
    status = 'تم مسح النتائج المحفوظة';
    notifyListeners();
  }

  bool get canResume => jobPhase != 'done' && jobQuery.isNotEmpty && !running;

  Future<void> resumeJob() async {
    if (running) return;
    await run(jobQuery, jobCity,
        grid: jobGrid, startPhase: jobPhase, startIndex: jobIndex);
  }

  String get jobDetails {
    final phaseName = jobPhase == 'search'
        ? 'البحث في الخرائط'
        : (jobPhase == 'enrich'
            ? 'جمع تفاصيل الشركات'
            : (jobPhase == 'scan' ? 'فحص مواقع الشركات' : 'منتهية'));
    return 'المهمة: $jobQuery${jobCity.isEmpty ? '' : ' — $jobCity'}'
        '\nالمرحلة: $phaseName ($jobIndex خطوة منجزة)'
        '\nالنتائج المحفوظة: ${leads.length}';
  }

  Future<void> cancelJob() async {
    jobPhase = 'done';
    jobIndex = 0;
    await _saveJob('done', 0);
    status = 'تم إلغاء المهمة غير المكتملة';
    _notify();
  }

  void cancel() {
    cancelled = true;
    status = 'جاري الإلغاء...';
    _notify();
  }

  /// يحفظ حالة المهمة (النسخة تُبنى فوراً والكتابة تتسلسل لتفادي التداخل).
  Future<void> _saveJob(String phase, int index) {
    jobPhase = phase;
    jobIndex = index;
    final snapshot = jsonEncode({
      'query': jobQuery,
      'city': jobCity,
      'grid': jobGrid,
      'phase': phase,
      'index': index,
      'leads': leads.map((l) => l.toJson()).toList(),
    });
    _saveChain = _saveChain.then((_) async {
      try {
        final dir = await getApplicationDocumentsDirectory();
        final file = File('${dir.path}/job_state.json');
        // Write to a temp file then rename: a kill mid-write cannot corrupt
        // the saved job.
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(snapshot, flush: true);
        await tmp.rename(file.path);
      } catch (_) {}
    });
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

  Future<void> loadJob() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/job_state.json');
      if (await file.exists()) {
        final data =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        jobQuery = (data['query'] ?? '').toString();
        jobCity = (data['city'] ?? '').toString();
        jobGrid = (data['grid'] is int) ? data['grid'] as int : 1;
        jobPhase = (data['phase'] ?? 'done').toString();
        jobIndex = (data['index'] is int) ? data['index'] as int : 0;
        leads.clear();
        final list = (data['leads'] ?? []) as List<dynamic>;
        for (final item in list) {
          leads.add(Lead.fromJson(Map<String, dynamic>.from(item as Map)));
        }
        status = canResume
            ? 'مهمة غير مكتملة (${leads.length} نتيجة) — اضغط استئناف'
            : 'تم استرجاع ${leads.length} نتيجة محفوظة';
        _notify();
      }
    } catch (_) {}
  }

  /// Keeps the diagnostics report readable: HTML dumps from `probe()` are
  /// large, and a 500-place job would otherwise grow it without limit.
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
  String _cleanPhone(String s) {
    var v = s
        .replaceAll(RegExp(r'[\uE000-\uF8FF]'), '')
        .replaceAll(RegExp(r'[\u2190-\u21FF\u2300-\u23FF]'), '')
        .replaceAll(RegExp(r'[\u2460-\u24FF\u25A0-\u27BF]'), '')
        .replaceAll(RegExp(r'[\u2B00-\u2BFF\uFE0F\u200D]'), '')
        .replaceAll(RegExp(r'[\u{1F000}-\u{1FAFF}]', unicode: true), '')
        .trim();
    if (v.toLowerCase().startsWith('phone:')) v = v.substring(6).trim();
    // Keep digits, spaces and the leading + only.
    v = v.replaceAll(RegExp(r'[^\d+ ()-]'), '').trim();
    return v;
  }

  /// Stores the website as a full `https://host` URL so it is clickable in
  /// the CSV (Excel/Sheets) and directly usable by the site scanner.
  String _cleanWeb(String s) {
    var v = s.trim();
    var scheme = 'https://';
    if (v.startsWith('https://')) {
      v = v.substring(8);
    } else if (v.startsWith('http://')) {
      scheme = 'http://';
      v = v.substring(7);
    }
    v = v.split('/').first.split('?').first.split('#').first;
    if (v.isEmpty) return '';
    return '$scheme$v';
  }

  String _cleanAddr(String s) {
    var v = s.replaceAll(RegExp(r'[\uE000-\uF8FF]'), '').trim();
    if (v.toLowerCase().startsWith('address:')) v = v.substring(8).trim();
    return v;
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
