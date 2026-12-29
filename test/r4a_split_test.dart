import 'package:flutter_test/flutter_test.dart';

// search_coordinator.dart ملف part — الدوال العليا تُستورد من المكتبة الأم.
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  group('4أ-1 — تقسيم المناطق الكثيفة', () {
    test('الربعيات الأربعة حول المركز ± 0.0125', () {
      final q = splitQuadrants([31.5, 34.5]);
      expect(q, hasLength(4));
      expect(q[0], [31.5 - 0.0125, 34.5 - 0.0125]);
      expect(q[1], [31.5 - 0.0125, 34.5 + 0.0125]);
      expect(q[2], [31.5 + 0.0125, 34.5 - 0.0125]);
      expect(q[3], [31.5 + 0.0125, 34.5 + 0.0125]);
    });

    test('حدّ التمرير = إشارة ازدحام', () {
      expect(shouldSplitArea(status: 'ok', stopReason: 'max-rounds', count: 30),
          isTrue);
    });

    test('عدد النتائج قرب حد جوجل (~60) = ازدحام', () {
      expect(shouldSplitArea(status: 'ok', stopReason: 'stable-5', count: 55),
          isTrue);
    });

    test('منطقة عادية لا تُقسَّم', () {
      expect(shouldSplitArea(status: 'ok', stopReason: 'end-of-list', count: 20),
          isFalse);
      expect(shouldSplitArea(status: 'ok', stopReason: 'stable-5', count: 49),
          isFalse);
    });

    test('صفحة غير سليمة (no-feed/error) لا تُقسَّم', () {
      expect(
          shouldSplitArea(
              status: 'no-feed', stopReason: 'max-rounds', count: 90),
          isFalse);
      expect(
          shouldSplitArea(
              status: 'load-error', stopReason: 'max-rounds', count: 90),
          isFalse);
    });
  });
}
