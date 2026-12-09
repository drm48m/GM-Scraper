import 'package:flutter/foundation.dart';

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

  void refresh() { // v1.0.1
    notifyListeners();
  }

  Future<void> run(String query, String city, {int grid = 1}) async {
    if (running || query.trim().isEmpty) return;
    running = true;
    cancelled = false;
    lastError = null;
    debugReport = '';
    lastPageType = '';
    leads.clear();
    progress = 0.02;
    status = 'تحديد موقع المدينة...';
    notifyListeners();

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

    final seen = <String>{};
    for (var p = 0; p < points.length; p++) {
      if (cancelled) break;
      status = 'البحث في خرائط جوجل (نقطة ' +
          (p + 1).toString() +
          ' من ' +
          points.length.toString() +
          ')...';
      notifyListeners();
      try {
        final lat = points[p][0] == 0 ? null : points[p][0];
        final lng = points[p][1] == 0 ? null : points[p][1];
        // WebView هو المحرك الأساسي (جوجل تتطلب JavaScript)
        ScrapeOutcome outcome;
        if (settings.useWebViewFallback && !cancelled) {
          status = 'البحث عبر المتصفح المخفي WebView (نقطة ' +
              (p + 1).toString() +
              ')...';
          notifyListeners();
          final url =
              MapsClient.buildSearchUrl(query.trim(), lat: lat, lng: lng);
          final page = await WebViewMapsScanner().fetchRenderedPage(url);
          if (page != null && page.html.isNotEmpty) {
            var webLeads = maps.parseLinks(page.linksJson, page.html);
            if (webLeads.isEmpty) {
              webLeads = maps.parseHtml(page.html);
            }
            outcome = ScrapeOutcome(
              leads: webLeads,
              pageType: webLeads.isEmpty ? 'no-data (WebView)' : 'ok (WebView)',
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
            outcome = await maps.search(query.trim(), lat: lat, lng: lng);
          }
        } else {
          outcome = await maps.search(query.trim(), lat: lat, lng: lng);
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
      progress = 0.05 + 0.45 * (p + 1) / points.length;
      notifyListeners();
    }

    // مرحلة إثراء التفاصيل: الهاتف + الموقع + العنوان
    if (settings.enrichDetails && !cancelled && leads.isNotEmpty) {
      final wv = WebViewMapsScanner();
      final limit =
          leads.length < settings.maxSites ? leads.length : settings.maxSites;
      for (var i = 0; i < limit; i++) {
        if (cancelled) break;
        final l = leads[i];
        if (!l.placeId.startsWith('http')) continue;
        status = 'جمع تفاصيل الشركة (' +
            (i + 1).toString() +
            ' من ' +
            limit.toString() +
            ')...';
        notifyListeners();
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
        notifyListeners();
      }
    }

    if (settings.scanSites && !cancelled && leads.isNotEmpty) {
      for (var i = 0; i < leads.length; i++) {
        if (cancelled) break;
        if (i >= settings.maxSites) break;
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
        progress = 0.7 + 0.3 * (i + 1) / leads.length;
        notifyListeners();
      }
    }

    if (settings.withTech) {
      leads.sort((a, b) => b.intentScore.compareTo(a.intentScore));
    }

    if (cancelled) {
      status = 'أُلغيت المهمة';
    } else if (leads.isEmpty) {
      status = 'صفر نتائج — نوع الصفحة: ' +
          lastPageType +
          ' — شارك تقرير التشخيص';
    } else {
      status = 'تم بنجاح ✅ — ' + leads.length.toString() + ' نتيجة';
    }
    progress = 1;
    running = false;
    notifyListeners();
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

  void cancel() {
    cancelled = true;
    status = 'جاري الإلغاء...';
    notifyListeners();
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