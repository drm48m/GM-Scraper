import 'package:flutter_test/flutter_test.dart';

import 'package:maps_lead_kit/core/email_heuristics.dart';
import 'package:maps_lead_kit/core/whatsapp_utils.dart';
import 'package:maps_lead_kit/export/csv_exporter.dart';
import 'package:maps_lead_kit/export/export_columns.dart';
import 'package:maps_lead_kit/models/lead.dart';

void main() {
  group('R4b — أرقام واتساب (وحدة مستقلة)', () {
    test('رقم محلي بمفتاح الدولة يتحول دولي', () {
      expect(whatsappDigits('059 912 3456', countryDial: '970'), '970599123456');
    });

    test('رقم دولي يبقى كما هو', () {
      expect(whatsappDigits('+970 599 111 222'), '970599111222');
    });

    test('رقم قصير جداً لا يصلح لواتساب', () {
      expect(whatsappDigits('123'), '');
    });

    test('رابط wa.me يُبنى من الأرقام', () {
      expect(waMeUrl('970599123456'), 'https://wa.me/970599123456');
      expect(waMeUrl(''), '');
    });
  });

  group('R4b — قواعد الإيميل (بلا تفضيل اسم أو نطاق)', () {
    test('رسائل النظام والنماذج والملفات = نفايات مؤكدة', () {
      expect(isConfirmedJunkEmail('noreply@shop.com'), isTrue);
      expect(isConfirmedJunkEmail('no-reply@shop.com'), isTrue);
      expect(isConfirmedJunkEmail('yourname@domain.com'), isTrue);
      expect(isConfirmedJunkEmail('logo.png@x.com'), isTrue);
    });

    test('info وsales وsupport والأسماء غير المألوفة تبقى (طلب المستخدم)', () {
      expect(isConfirmedJunkEmail('info@shop.com'), isFalse);
      expect(isConfirmedJunkEmail('sales@shop.com'), isFalse);
      expect(isConfirmedJunkEmail('support@shop.com'), isFalse);
      expect(isConfirmedJunkEmail('abu-khaled-1978@site.net'), isFalse);
      expect(isConfirmedJunkEmail('zz@x.io'), isFalse);
    });

    test('الإيميل الأساسي = أول غير نفاية — بلا تفضيل نطاق/اسم', () {
      expect(
          pickPrimaryEmail([
            'noreply@x.com',
            'abu-khaled@random-site.net',
            'info@other.com',
          ]),
          'abu-khaled@random-site.net');
    });
  });

  group('R4b — أعمدة التصدير (إخفاء بلا حذف)', () {
    test('التسجيل مطابق لأعمدة CSV (حارس ضد الانفصال)', () {
      expect(ExportColumns.all, Lead.csvHeaders);
    });

    test('إخفاء عمود يحذفه من الصف فقط', () {
      final row = ['a', 'b', 'c'];
      // 'phone' بالفهرس 1 — إخفاؤه يبقي title وemails فقط.
      expect(ExportColumns.filterRow(row, {'phone'}), ['a', 'c']);
      expect(ExportColumns.filterRow(row, {'title'}), ['b', 'c']);
    });

    test('ربط أعمدة JSON بمفاتيحها الصحيحة', () {
      expect(ExportColumns.jsonKey('email_primary'), 'emailPrimary');
      expect(ExportColumns.jsonKey('plus_code'), 'plusCode');
      expect(ExportColumns.jsonKey('title'), 'title');
    });

    test('التصدير الخفي يحذف العمود من CSV وال.JSON معاً', () {
      final l = Lead(title: 't', phone: '1', whatsapp: '97059')
        ..placeId = 'p';
      final full = CsvExporter.build([l]);
      final cut = CsvExporter.build([l], hidden: {'whatsapp'});
      expect(full, contains('whatsapp'));
      expect(cut, isNot(contains('97059')));
      final j = CsvExporter.buildJson([l], hidden: {'whatsapp'});
      expect(j, isNot(contains('97059')));
      expect(j, contains('"title"'));
    });

    test('الحقول الجديدة تبقى بعد toJson (توافق الملفات)', () {
      final l = Lead(title: 'x', phone2: '2', hours: '9-17', plusCode: 'A+B')
        ..lat = '31.5'
        ..lng = '34.4'
        ..collectedAt = '2026-12-29'
        ..sourceCity = 'غزة'
        ..whatsapp = '97059';
      final back = Lead.fromJson(l.toJson());
      expect(back.phone2, '2');
      expect(back.hours, '9-17');
      expect(back.plusCode, 'A+B');
      expect(back.lat, '31.5');
      expect(back.collectedAt, '2026-12-29');
      expect(back.sourceCity, 'غزة');
      expect(back.whatsapp, '97059');
      expect(l.toCsvRow().length, Lead.csvHeaders.length);
    });
  });
}
