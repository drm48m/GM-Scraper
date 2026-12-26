// الدفعة 1 (وقف الضياع) — اختبارات إصلاحات المراجعة: الأخطاء 1، 2، 3، 13، 14.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/scraper/site_scanner.dart';
import 'package:maps_lead_kit/state/cache_repository.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('M7/1: الفحص المبكر لا يغيّر مرحلة الاستئناف إطلاقاً', () async {
    SharedPreferences.setMockInitialValues({});
    final s = ScraperState();
    addTearDown(() => s.dispose());
    s.jobPhase = 'enrich';
    s.jobIndex = 7;
    await s.runEarlyScanPreservingPhase(() async {
      // ما يفعله الفحص المبكر داخلياً:
      s.jobPhase = 'scan';
      s.jobIndex = 99;
    });
    expect(s.jobPhase, 'enrich');
    expect(s.jobIndex, 7);
  });

  test('M7/2: لا تعليم "بدون موقع" لشركة لم تُجمع تفاصيلها', () async {
    final unknown = Lead(title: 'a', website: '', detailsDone: false);
    await SiteScanner().scan(unknown);
    expect(unknown.fetchStatus, ''); // تبقى فارغة — ستُفحص لاحقاً
    final confirmed = Lead(title: 'b', website: '', detailsDone: true);
    await SiteScanner().scan(confirmed);
    expect(confirmed.fetchStatus, 'no_website');
  });

  test('M7/2: زر أكمل النواقص — يفرّغ no_website ويعيد المهمة للتفاصيل', () async {
    SharedPreferences.setMockInitialValues({});
    final s = ScraperState();
    addTearDown(() => s.dispose());
    s.leads.add(Lead(title: 'x', fetchStatus: 'no_website', detailsDone: false));
    s.leads.add(Lead(title: 'y', fetchStatus: 'no_website', detailsDone: true));
    s.jobPhase = 'scan';
    await s.repairIncompleteDetails();
    expect(s.leads[0].fetchStatus, ''); // غير المؤكدة فقط
    expect(s.leads[1].fetchStatus, 'no_website'); // المؤكدة تبقى
    expect(s.jobPhase, 'enrich');
  });

  test('M7/14: مواقع الـerror لا تدخل الكاش (30 يوم)', () async {
    final repo = CacheRepository();
    final ok = Lead(title: 'x', placeId: 'p1', detailsDone: true, fetchStatus: 'http');
    final err = Lead(title: 'y', placeId: 'p2', detailsDone: true, fetchStatus: 'error');
    await repo.cacheLeads([ok, err], scanSites: true);
    expect(repo.get('p1'), isNotNull);
    expect(repo.get('p2'), isNull);
  });

  test('M7/3: pendingDetailsCount تحسب الناقص (حد maxSites مرئي)', () {
    final s = ScraperState();
    addTearDown(() => s.dispose());
    s.leads.add(Lead(title: 'a', mapsUrl: 'u1', detailsDone: false));
    s.leads.add(Lead(title: 'b', mapsUrl: 'u2', detailsDone: true));
    s.leads.add(Lead(title: 'c', mapsUrl: '', detailsDone: false));
    expect(s.pendingDetailsCount, 1);
  });
}
