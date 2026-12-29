// M1 — استُخرج حرفاً بحرف من scraper_state.dart (لا تغيير سلوكي).
// المسؤولية: إعدادات المستخدم وحفظها (SharedPreferences).
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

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

  /// R4c: الاستئناف التلقائي بعد فتح الحصة.
  bool autoResumeQuota = true;

  /// 4د: الحفظ التلقائي بالدفعة (مجلد بتاريخ البحث + ملفات مرقّمة + مدموج).
  bool autoSnapshot = true;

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
      autoResumeQuota = p.getBool('autoResumeQuota') ?? autoResumeQuota;
      autoSnapshot = p.getBool('autoSnapshot') ?? autoSnapshot;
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
      await p.setBool('autoResumeQuota', autoResumeQuota);
      await p.setBool('autoSnapshot', autoSnapshot);
    } catch (_) {}
  }
}
