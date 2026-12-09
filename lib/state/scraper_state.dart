import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import '../core/task_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/lead.dart';
import '../scraper/maps_client.dart';
import '../scraper/maps_webview_scanner.dart';
import '../scraper/site_scanner.dart';

/// إعدادات المهمة القابلة للتعديل من شاشة الإعدادات.
class ScrapeSettings {
  int delayMs = 900;
  bool scanSites = true;
  bool withSocials = true;
  bool withTech = true;
  int maxSites = 200;
  bool useWebViewFallback = true;
  bool debugMode = true;
  bool enrichDetails = true;
}

/// حالة التطبيق: يشغّل المهمة ويحدّث التقدم والنتائج.
class ScraperState extends ChangeNotifier {
  final ScrapeSettings settings = ScrapeSettings();

  final List<Lead> leads = [];
  bool running = false;
  bool cancelled = false;
  String status = 'جاهز للبدء';
  double progress = 0;
  String? lastError;
  String debugReport = '';
  String lastPageType = '';
  String jobQuery = '';
  String jobCity = '';
  int jobGrid = 1;
  String jobPhase = 'done';
  int jobIndex = 0;

  void refresh() { // v1.0.1
    _notify();
  }

  void _notify() {
    notifyListeners();
    try {
      FlutterForegroundTask.updateService(notificationText: status);
    } catch (_) {}
  }

  Future<void> run(String query, String city,
      {int grid = 1, String startPhase = 'search', int startIndex = 0}) async {
    if (running || query.trim().isEmpty) return;
    running = true;
    cancelled = false;
    lastError = null;
    jobQuery = query.trim();
    jobCity = city.trim();
    jobGrid = grid;
    if (startPhase == 'search' && startIndex == 0) {
      debugReport = '';
      lastPageType = '';
      leads.clear();
    }
    progress = 0.02;
    status = 'تحديد موقع المدينة...';
    _notify();
    try {
      await FlutterForegroundTask.startService(
        notificationTitle: 'GM Scraper',
        callback: startCallback,
        notificationText: 'جاري جمع البيانات...',
      );
    } catch (_) {
      lastError = 'تعذر تشغيل الخدمة الأمامية — قد تتوقف المهمة عند إغلاق التطبيق';
    }
    try {
      await WakelockPlus.enable();
    } catch (_) {}

    final maps = MapsClient(delay: Duration(milliseconds: settings.delayMs));
    final scanner = SiteScanner();

    List<double>? center;
    if (city.trim().isNotEmpty) {
      try {
        center = await maps.geocode(city.trim());
      } catch (_) {
        center = null;
      }
    }

    final points = <List<double>>[];
    if (center == null) {
      points.add(<double>[0, 0]);
    } else {
      const step = 0.05;
      final n = grid < 1 ? 1 : grid;
      for (var i = 0; i < n; i++) {
        for (var j = 0; j < n; j++) {
          points.add([
            center[0] + (i - (n - 1) / 2) * step,
            center[1] + (j - (n - 1) / 2) * step,
          ]);
        }
      }
    }

    final searchQuery = city.trim().isEmpty
        ? query.trim()
        : query.trim() + ' in ' + city.trim();

    final seen = <String>{};
    for (final l in leads) {
      seen.add(l.placeId.isNotEmpty ? l.placeId : (l.title + '|' + l.phone));
    }

    final startOrder = startPhase == 'search'
        ? 0
        : (startPhase == 'enrich' ? 1 : 2);

    if (startOrder == 0) {
      for (var p = 0; p < points.length; p++) {
        if (cancelled) break;
        if (startPhase == 'search' && p < startIndex) continue;
        status = 'البحث في خرائط جوجل (نقطة ' +
            (p + 1).toString() +
            ' من ' +
            points.length.toString() +
            ')...';
        _notify();
        try {
          final lat = points[p][0] == 0 ? null : points[p][0];
          final lng = points[p][1] == 0 ? null : points[p][1];
          ScrapeOutcome outcome;
          if (settings.useWebViewFallback && !cancelled) {
            final url =
                MapsClient.buildSearchUrl(searchQuery, lat: lat, lng: lng);
            final page = await WebViewMapsScanner().fetchRenderedPage(url);
            if (page != null && page.html.isNotEmpty) {
              var webLeads = maps.parseLinks(page.linksJson, page.html);
              if (webLeads.isEmpty) {
                webLeads = maps.parseHtml(page.html);
              }
              outcome = ScrapeOutcome(
                leads: webLeads,
                pageType:
                    webLeads.isEmpty ? 'no-data (WebView)' : 'ok (WebView)',
                debugSummary: 'WebView: length=' +
                    page.html.length.toString() +
                    ' | links=' +
                    page.linksJson.length.toString() +
                    ' ' +
                    (page.linksJson.length < 300 ? page.linksJson : '') +
                    ' | leads=' +
                    webLeads.length.toString(),
              );
            } else {
              if (settings.debugMode) {
                debugReport = debugReport + 'WebView: فشل تحميل الصفحة\n';
              }
              outcome = await maps.search(searchQuery, lat: lat, lng: lng);
            }
          } else {
            outcome = await maps.search(searchQuery, lat: lat, lng: lng);
          }
          lastPageType = outcome.pageType;
          if (settings.debugMode) {
            debugReport = debugReport +
                '--- نقطة ' +
                (p + 1).toString() +
                ' ---\n' +
                outcome.debugSummary +
                '\n';
          }
          for (final l in outcome.leads) {
            final key =
                l.placeId.isNotEmpty ? l.placeId : (l.title + '|' + l.phone);
            if (seen.add(key)) leads.add(l);
          }
        } on RateLimitedException catch (e) {
          lastError = e.message;
          status = 'توقف مؤقت: جوجل طلبت تهدئة، أعد المحاولة لاحقاً';
          break;
        } catch (e) {
          lastError = e.toString();
        }
        progress = 0.05 + 0.35 * (p + 1) / points.length;
        await _saveJob('search', p + 1);
        _notify();
      }
    }

    await _saveJob('enrich', 0);

    if (startOrder <= 1 &&
        settings.enrichDetails &&
        !cancelled &&
        leads.isNotEmpty) {
      final wv = WebViewMapsScanner();
      final limit =
          leads.length < settings.maxSites ? leads.length : settings.maxSites;
      for (var i = 0; i < limit; i++) {
        if (cancelled) break;
        if (startPhase == 'enrich' && i < startIndex) continue;
        final l = leads[i];
        if (!l.placeId.startsWith('http')) continue;
        if (l.phone.isNotEmpty && l.website.isNotEmpty) continue;
        status = 'جمع تفاصيل الشركة (' +
            (i + 1).toString() +
            ' من ' +
            limit.toString() +
            ')...';
        _notify();
        final details = await wv.fetchPlaceDetails(l.placeId);
        if (details.isNotEmpty) {
          if (l.phone.isEmpty && (details['phone'] ?? '').isNotEmpty) {
            l.phone = _cleanPhone(details['phone']!);
          }
          if (l.website.isEmpty && (details['web'] ?? '').isNotEmpty) {
            l.website = _cleanWeb(details['web']!);
          }
          if (l.address.isEmpty && (details['addr'] ?? '').isNotEmpty) {
            l.address = _cleanAddr(details['addr']!);
          }
        }
        progress = 0.45 + 0.25 * (i + 1) / limit;
        await _saveJob('enrich', i + 1);
        _notify();
      }
    }

    if (startOrder <= 2 && settings.scanSites && !cancelled && leads.isNotEmpty) {
      for (var i = 0; i < leads.length; i++) {
        if (cancelled) break;
        if (i >= settings.maxSites) break;
        if (startPhase == 'scan' && i < startIndex) continue;
        if (leads[i].fetchStatus.isNotEmpty) continue;
        status = 'فحص مواقع الشركات (' +
            (i + 1).toString() +
            ' من ' +
            leads.length.toString() +
            ')...';
        await scanner.scan(
          leads[i],
          withSocials: settings.withSocials,
          withTech: settings.withTech,
        );
        if (leads[i].emails.isEmpty &&
            leads[i].website.isNotEmpty &&
            settings.useWebViewFallback &&
            !cancelled) {
          try {
            var site = leads[i].website.trim();
            if (!site.startsWith('http')) site = 'https://' + site;
            final page =
                await WebViewMapsScanner().fetchRenderedPage(site, scrollRounds: 2);
            if (page != null && page.html.isNotEmpty) {
              scanner.collectFromHtml(page.html, leads[i],
                  withSocials: settings.withSocials,
                  withTech: settings.withTech);
            }
          } catch (_) {}
        }
        progress = 0.7 + 0.3 * (i + 1) / leads.length;
        await _saveJob('scan', i + 1);
        _notify();
      }
    }

    if (settings.withTech) {
      leads.sort((a, b) => b.intentScore.compareTo(a.intentScore));
    }

    if (cancelled) {
      status = 'أُلغيت المهمة — يمكن استئنافها لاحقاً';
      await _saveJob(jobPhase, jobIndex);
    } else if (leads.isEmpty) {
      status = 'صفر نتائج — نوع الصفحة: ' +
          lastPageType +
          ' — شارك تقرير التشخيص';
      await _saveJob('done', 0);
    } else {
      status = 'تم بنجاح ✅ — ' + leads.length.toString() + ' نتيجة';
      await _saveJob('done', 0);
    }
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
    try {
      await WakelockPlus.disable();
    } catch (_) {}
    progress = 1;
    running = false;
    _notify();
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
    return 'المهمة: ' +
        jobQuery +
        (jobCity.isEmpty ? '' : ' — ' + jobCity) +
        '\nالمرحلة: ' +
        phaseName +
        ' (' +
        jobIndex.toString() +
        ' خطوة منجزة)' +
        '\nالنتائج المحفوظة: ' +
        leads.length.toString();
  }

  Future<void> cancelJob() async {
    jobPhase = 'done';
    jobIndex = 0;
    await _saveJob('done', 0);
    status = 'تم إلغاء المهمة غير المكتملة';
    _notify();
  }

  Future<void> _saveJob(String phase, int index) async {
    try {
      jobPhase = phase;
      jobIndex = index;
      final dir = await getApplicationDocumentsDirectory();
      final file = File(dir.path + '/job_state.json');
      final data = {
        'query': jobQuery,
        'city': jobCity,
        'grid': jobGrid,
        'phase': phase,
        'index': index,
        'leads': leads.map((l) => l.toJson()).toList(),
      };
      await file.writeAsString(jsonEncode(data));
    } catch (_) {}
  }

  Future<void> loadJob() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File(dir.path + '/job_state.json');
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
          leads.add(Lead.fromJson(item as Map<String, dynamic>));
        }
        status = canResume
            ? 'مهمة غير مكتملة (' +
                leads.length.toString() +
                ' نتيجة) — اضغط استئناف'
            : 'تم استرجاع ' + leads.length.toString() + ' نتيجة محفوظة';
        _notify();
      }
    } catch (_) {}
  }

  String _cleanPhone(String s) {
    var v = s.trim();
    if (v.startsWith('Phone:')) v = v.substring(6).trim();
    return v;
  }

  String _cleanWeb(String s) {
    var v = s.trim();
    if (v.startsWith('https://')) v = v.substring(8);
    if (v.startsWith('http://')) v = v.substring(7);
    return v.split('/').first;
  }

  String _cleanAddr(String s) {
    var v = s.trim();
    if (v.startsWith('Address:')) v = v.substring(8).trim();
    return v;
  }

  Future<void> _saveLeads() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File(dir.path + '/last_results.json');
      final data = leads.map((l) => l.toJson()).toList();
      await file.writeAsString(jsonEncode(data));
    } catch (_) {}
  }

  Future<void> loadSavedLeads() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File(dir.path + '/last_results.json');
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString()) as List<dynamic>;
        leads.clear();
        for (final item in data) {
          leads.add(Lead.fromJson(item as Map<String, dynamic>));
        }
        status = 'تم استرجاع ' + leads.length.toString() + ' نتيجة محفوظة';
        _notify();
      }
    } catch (_) {}
  }

  void cancel() {
    cancelled = true;
    status = 'جاري الإلغاء...';
    _notify();
  }

  List<Lead> filter(String q) {
    if (q.trim().isEmpty) return leads;
    final k = q.trim().toLowerCase();
    return leads
        .where((l) =>
            l.title.toLowerCase().contains(k) ||
            l.emails.toLowerCase().contains(k) ||
            l.category.toLowerCase().contains(k))
        .toList();
  }
}