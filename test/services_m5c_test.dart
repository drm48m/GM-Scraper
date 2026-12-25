// M5c — اختبارات الوحدات الأربع المستقلة (تُنشأ وتُختبر مباشرة).
import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M5c — الوحدات الأربع ككلاسات مستقلة', () {
    test('تُنشأ مباشرة على الحالة (النمط المثبت)', () {
      final s = ScraperState();
      addTearDown(() => s.dispose());
      expect(NotificationService(s), isNotNull);
      expect(SearchCoordinator(s), isNotNull);
      expect(DetailsProcessor(s), isNotNull);
      expect(SiteScanCoordinator(s), isNotNull);
    });

    test('NotificationService.testNotification — يرجع نصاً ولا يرمي', () async {
      final s = ScraperState();
      addTearDown(() => s.dispose());
      final out = await NotificationService(s).testNotification();
      expect(out, isA<String>());
      expect(out.isNotEmpty, isTrue);
    });

    test('المندوبات على ScraperState تعمل كما هي (واجهة ثابتة)', () async {
      final s = ScraperState();
      // انتظار كامل: future معلّق بعد dispose يكسر الاختبارات التالية.
      final f = s.testNotification();
      expect(f, isA<Future<String>>());
      expect(s.notificationState, 'unknown');
      await f;
      s.dispose();
    });
  });
}
