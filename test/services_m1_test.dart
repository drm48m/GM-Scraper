// M1 — اختبارات الخدمات المستخرجة: تُستورد مباشرة من ملفاتها الجديدة
// (تثبت أن التقسيم يعمل مستقلاً، لا عبر scraper_state).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/estimate.dart';
import 'package:maps_lead_kit/state/job_log.dart';
import 'package:maps_lead_kit/state/scrape_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('M1: التقدير — null قبل معرفة عدد الشركات', () {
    expect(estimateRemaining(leadsCount: 0), isNull);
  });

  test('M1: التقدير — low لا يتجاوز high', () {
    final e = estimateRemaining(
        leadsCount: 28, detailRemaining: 28, siteRemaining: 5, deepRemaining: 2);
    expect(e, isNotNull);
    expect(e!.low <= e.high, isTrue);
  });

  test('M1: بلا انتظار حصة وهمي — 28 صفحة وحصة فاضية → أقل من ساعة', () {
    final e = estimateRemaining(leadsCount: 28, detailRemaining: 28);
    expect(e!.high, lessThan(const Duration(minutes: 60)));
  });

  test('M1: remainingCounts — لا عدّ مزدوج بين site و deep', () {
    final waiting = Lead(title: 'a', website: 'https://x.com');
    final scanned = Lead(
        title: 'b', website: 'https://y.com', fetchStatus: 'deep', emails: '');
    final c = remainingCounts([waiting, scanned]);
    expect(c.site, 1); // بانتظار الفحص تُحسب بالمواقع فقط
    expect(c.deep, 1); // 0 مكتملة + ceil(1 * 0.4) = 1
  });

  test('M1: resumeAtFrom — بلا أوقات = epoch + ساعة (لا انتظار)', () {
    expect(resumeAtFrom([]),
        DateTime.fromMillisecondsSinceEpoch(60 * 60 * 1000));
  });

  test('M1: LogEntry — toJson/fromJson يحفظ كل الحقول', () {
    final e = LogEntry(DateTime(2026, 1, 2, 3, 4), 'search', 'warn', 'رسالة', ['a']);
    final back = LogEntry.fromJson(e.toJson());
    expect(back.phase, 'search');
    expect(back.level, 'warn');
    expect(back.message, 'رسالة');
    expect(back.chips, ['a']);
  });

  test('M1: ScrapeSettings — تحصين القيم الفاسدة المحفوظة', () async {
    SharedPreferences.setMockInitialValues({
      'language': 'fr',
      'gridOrder': 'x',
      'noFeedAction': 'zz',
      'maxSites': 0,
    });
    final s = ScrapeSettings();
    await s.load();
    expect(s.language, '');
    expect(s.gridOrder, 'snake');
    expect(s.noFeedAction, 'once');
    expect(s.maxSites, 1);
  });
}
