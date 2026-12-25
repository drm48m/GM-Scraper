// M5a — حارس النقل: الواجهة العامة كما هي تماماً بعد استخراج التنسيق.
// (وظائف التنسيق نفسها خاصة بالحالة وتُختبر عبر run() والاختبارات
// السلوكية القائمة + اختبار الجهاز؛ هنا حارس سطح الواجهة.)
import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  test('M5: الواجهة العامة تعمل كما هي بعد نقل التنسيق', () {
    final s = ScraperState();
    addTearDown(() => s.dispose());
    expect(s.filter(''), s.leads);
    expect(s.cleanPhone('Phone: +970 59 123 4567'), '+970 59 123 4567');
    expect(s.debugReport, '');
    expect(s.estimateNow, isNull);
  });

  test('M5: الحالة الابتدائية سليمة بعد النقل', () {
    final s = ScraperState();
    addTearDown(() => s.dispose());
    expect(s.running, isFalse);
    expect(s.jobPhase, 'done');
    expect(s.status, 'جاهز للبدء');
    expect(s.leads, isEmpty);
  });

  test('M5: الإحصاءات المحسوبة تعمل بعد النقل', () {
    final s = ScraperState();
    addTearDown(() => s.dispose());
    s.leads.add(Lead(title: 'a', phone: '123', emails: 'x@y.com'));
    s.leads.add(Lead(title: 'b'));
    expect(s.withPhone, 1);
    expect(s.withEmail, 1);
  });
}
