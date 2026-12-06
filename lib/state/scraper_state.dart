import 'package:flutter/foundation.dart';

import '../models/lead.dart';
import '../scraper/maps_client.dart';
import '../scraper/site_scanner.dart';

/// إعدادات المهمة القابلة للتعديل من شاشة الإعدادات.
class ScrapeSettings {
  int delayMs = 900;
  bool scanSites = true;
  bool withSocials = true;
  bool withTech = true;
  int maxSites = 200;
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

  void refresh() {
    notifyListeners();
  }

  Future<void> run(String query, String city, {int grid = 1}) async {
    if (running || query.trim().isEmpty) return;
    running = true;
    cancelled = false;
    lastError = null;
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
        final found = await maps.search(
          query.trim(),
          lat: points[p][0] == 0 ? null : points[p][0],
          lng: points[p][1] == 0 ? null : points[p][1],
        );
        for (final l in found) {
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
        progress = 0.5 + 0.5 * (i + 1) / leads.length;
        notifyListeners();
      }
    }

    if (settings.withTech) {
      leads.sort((a, b) => b.intentScore.compareTo(a.intentScore));
    }

    status = cancelled
        ? 'أُلغيت المهمة'
        : ('تم بنجاح ✅ — ' + leads.length.toString() + ' نتيجة');
    progress = 1;
    running = false;
    notifyListeners();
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
