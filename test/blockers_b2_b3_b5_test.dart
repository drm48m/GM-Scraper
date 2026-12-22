// test/blockers_b2_b3_b5_test.dart
//
// اختبارات العوائق B2 / B3 / B5 — TASK CARD #2 (TDD: تُكتب قبل الإصلاح).
// B2: الإيميلات المحفوظة لا تُفقد عند إعادة الفحص (mutation على _pick).
// B3: حدث التحميل المتأخر للصفحة السابقة لا يكمل التنقّل الجديد.
// B5: المؤقتات تتوقف عند إغلاق الشاشة (dispose).

import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/scraper/maps_webview_scanner.dart';
import 'package:maps_lead_kit/scraper/site_scanner.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('B2 — الإيميلات المحفوظة لا تُفقد عند إعادة الفحص', () {
    test('إيميلان محفوظان ينجوان من 4 إيميلات mailto جديدة', () {
      final lead = Lead(
        title: 'متجر',
        website: 'https://shop.example',
        emails: 'mine@saved.com; owner@saved.com',
      );
      const html = '<a href="mailto:new1@x.com">a</a>'
          '<a href="mailto:new2@x.com">b</a>'
          '<a href="mailto:new3@x.com">c</a>'
          '<a href="mailto:new4@x.com">d</a>';
      SiteScanner().collectFromHtml(html, lead);
      final got = lead.emails.split(';').map((e) => e.trim()).toList();
      expect(got, contains('mine@saved.com'));
      expect(got, contains('owner@saved.com'));
      expect(got.first, 'mine@saved.com'); // المحفوظة أولاً
      expect(got, hasLength(3)); // 2 محفوظة + أفضل جديد واحد
    });

    test('5 إيميلات محفوظة تبقى كاملة حتى مع 10 إيميلات جديدة', () {
      final lead = Lead(
        title: 'أ',
        website: 'https://shop.example',
        emails: 'a@s.com; b@s.com; c@s.com; d@s.com; e@s.com',
      );
      final html = [
        for (var i = 0; i < 10; i++) '<a href="mailto:n$i@x.com">x</a>',
      ].join();
      SiteScanner().collectFromHtml(html, lead);
      final got = lead.emails.split(';').map((e) => e.trim()).toList();
      expect(got, containsAll(['a@s.com', 'b@s.com', 'c@s.com', 'd@s.com', 'e@s.com']));
      expect(got, hasLength(5)); // لا يقل عن العدد المحفوظ
    });

    test('إعادة فحص بلا جديد تُبقي الإيميل المحفوظ كما هو', () {
      final lead =
          Lead(title: 'أ', website: 'https://shop.example', emails: 'kept@s.com');
      SiteScanner().collectFromHtml('<p>لا إيميلات هنا</p>', lead);
      expect(lead.emails, 'kept@s.com');
    });
  });

  group('B3 — ترتيب تحميل الصفحات (سباق Completer)', () {
    test('الحدث المتأخر لصفحة سابقة لا يكمل التنقّل الجديد', () {
      expect(
          MapsBrowser.loadEventCompletesNav(
            finishedUrl: 'https://www.google.com/maps/search/OLD',
            pendingUrl: 'https://www.google.com/maps/search/NEW',
            startedUrl: 'https://www.google.com/maps/search/OLD',
            startedSeq: 1,
            navSeq: 2,
          ),
          isFalse);
    });

    test('حدث الصفحة المطلوبة يكمل التنقّل', () {
      expect(
          MapsBrowser.loadEventCompletesNav(
            finishedUrl: 'https://www.google.com/maps/search/NEW',
            pendingUrl: 'https://www.google.com/maps/search/NEW',
            startedUrl: 'https://www.google.com/maps/search/NEW',
            startedSeq: 2,
            navSeq: 2,
          ),
          isTrue);
    });

    test('التحويل redirect داخل نفس الجيل يُقبل', () {
      expect(
          MapsBrowser.loadEventCompletesNav(
            finishedUrl: 'https://consent.google.com/?continue=x',
            pendingUrl: 'https://www.google.com/maps/search/NEW',
            startedUrl: 'https://consent.google.com/?continue=x',
            startedSeq: 2,
            navSeq: 2,
          ),
          isTrue);
    });

    test('حدث برابط فارغ لا يُكمل أبداً', () {
      expect(
          MapsBrowser.loadEventCompletesNav(
            finishedUrl: '',
            pendingUrl: 'https://www.google.com/maps/search/NEW',
            navSeq: 2,
          ),
          isFalse);
    });
  });

  group('B5 — إيقاف المؤقتات عند إغلاق الشاشة', () {
    test('dispose يوقف نبضة القلب والدفع المؤجَّل', () async {
      final s = ScraperState();
      addTearDown(s.dispose); // تنظيف مضمون مهما ترتّب الفشل
      // مهلة دفع قصيرة + انتظار مريح فوقها: لا يعتمد الاختبار على ساعة
      // الجدار ولا على سرعة المجرّ (يقلّل تذبذب CI).
      s.debugStartTimers(pushDelay: const Duration(milliseconds: 120));
      expect(s.debugTimersActive, isTrue);
      s.dispose();
      expect(s.debugTimersActive, isFalse);
      // لا ينبض شيء بعد الإغلاق — لا notifyListeners ولا دفع إشعار.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(s.debugTimersActive, isFalse);
    });

    test('المؤقتات تعمل فعلاً قبل الإغلاق', () async {
      final s = ScraperState();
      addTearDown(s.dispose);
      expect(s.debugTimersActive, isFalse);
      s.debugStartTimers(pushDelay: const Duration(milliseconds: 2000));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(s.debugTimersActive, isTrue);
      s.dispose();
      expect(s.debugTimersActive, isFalse);
    });
  });
}
