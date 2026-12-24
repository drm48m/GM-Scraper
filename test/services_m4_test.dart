// M4 — اختبارات خدمة الإشعارات (المنقول): بلا خدمة نظام حقيقية.
import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('M4: testNotification — يرجع نصاً ولا يرمي حتى بلا خدمة نظام', () async {
    final s = ScraperState();
    addTearDown(() => s.dispose());
    final out = await s.testNotification();
    expect(out, isA<String>());
    expect(out.isNotEmpty, isTrue);
    expect(s.notificationCheckedAt, isNotNull);
  });

  test('M4: pushBodyFor مع extra — يُلحق البادئة بعد نقطة', () {
    expect(
        ScraperState.pushBodyFor(
            running: true,
            cancelled: false,
            halted: false,
            status: 'فحص',
            withEmail: 3,
            extra: 'باقي ≈ 5 د'),
        'فحص · 3 إيميل · باقي ≈ 5 د');
  });

  test('M4: describeServiceResult — نص دائماً (حتى لقيمة null)', () {
    expect(ScraperState.describeServiceResult(null), isA<String>());
  });
}
