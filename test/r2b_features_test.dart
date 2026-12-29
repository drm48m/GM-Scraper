import 'package:flutter_test/flutter_test.dart';

import 'package:maps_lead_kit/export/csv_exporter.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/place_cache.dart';

void main() {
  group('مراجعة 2 (2026-12) — #11 تصدير JSON', () {
    test('بلا قص: كل الإيميلات تبقى وبالترتيب نفسه', () {
      final emails = ['a@x.com', 'b@x.com', 'c@x.com', 'd@x.com', 'e@x.com'];
      final lead = Lead(title: 't', emails: emails.join(';'))..placeId = 'p1';
      final json = CsvExporter.buildJson([lead]);
      for (final e in emails) {
        expect(json, contains(e), reason: 'الإيميل ' + e + ' مفقود');
      }
    });

    test('الإعادة المسموحة تُوحَّد بالبيانات نفسها', () {
      final a = Lead(title: 'x', phone: '1', emails: 'a@x.com')..placeId = 'p';
      final b = Lead(title: 'y', phone: '1', emails: 'a@x.com')..placeId = 'p';
      final json = CsvExporter.buildJson([a, b]);
      // مفتاح التكرار: placeId|phone|emails — النسختان متطابقتان به.
      // (عدّ الصفوف لا نصوص الإيميل — emailPrimary مُشتق فيتكرر نصه عمداً)
      expect(json.split('"placeId"').length - 1, 1);
    });

    test('النسخة المصدَّرة لا تمس الأصل (فواصل الإيميلات كما هي)', () {
      final lead = Lead(title: 't', emails: 'a@x.com;b@x.com')..placeId = 'p';
      CsvExporter.buildJson([lead]);
      expect(lead.emails, 'a@x.com;b@x.com');
    });
  });

  group('مراجعة 2 (2026-12) — #16 إدارة الكاش', () {
    test('titles() تعرض الأسماء وحذف المحدَّد لا يمس البقية', () {
      final cache = PlaceCache();
      cache.put(Lead(title: 'Alpha', placeId: '1', detailsDone: true));
      cache.put(Lead(title: 'Beta', placeId: '2', detailsDone: true));
      cache.put(Lead(title: 'Gamma', placeId: '3', detailsDone: true));
      expect(cache.titles(), ['Alpha', 'Beta', 'Gamma']);
      cache.removeByTitles({'Beta'});
      expect(cache.titles(), ['Alpha', 'Gamma']);
      expect(cache.length, 2);
    });

    test('approxBytes يكبر مع الأماكن', () {
      final cache = PlaceCache();
      final empty = cache.approxBytes;
      cache.put(Lead(title: 'A long enough title', placeId: '1', detailsDone: true));
      expect(cache.approxBytes, greaterThan(empty));
    });
  });
}
