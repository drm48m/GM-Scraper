import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:maps_lead_kit/export/all_jobs_exporter.dart';
import 'package:maps_lead_kit/export/xlsx_exporter.dart';
import 'package:maps_lead_kit/export/xlsx_writer.dart';
import 'package:maps_lead_kit/models/job_meta.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/quota_auto_resume.dart';

void main() {
  group('R4c — كاتب XLSX (وحدة مستقلة)', () {
    test('CRC-32 بمتجه معروف', () {
      expect(crc32(utf8.encode('123456789')), 0xCBF43926);
    });

    test('الملف يبدأ بتوقيع ZIP وينتهي بـ EOCD', () {
      final bytes = buildXlsx([
        ['اسم', 'هاتف'],
        ['مطعم', '0599'],
      ]);
      expect(bytes.sublist(0, 4), [0x50, 0x4B, 0x03, 0x04]);
      // توقيع EOCD (0x06054b50) في آخر 22 بايت.
      expect(bytes.sublist(bytes.length - 22, bytes.length - 18),
          [0x50, 0x4B, 0x05, 0x06]);
      expect(bytes.length, greaterThan(500));
    });

    test('أسماء الأعمدة والمحتوى XML آمن', () {
      expect(colRef(0), 'A');
      expect(colRef(25), 'Z');
      expect(colRef(26), 'AA');
      expect(xmlEscape('a&b<c>'),
          'a' + String.fromCharCode(38) + 'amp;' + 'b' + String.fromCharCode(38) + 'lt;' + 'c' + String.fromCharCode(38) + 'gt;');
      final bytes = buildXlsx([
        ['<script>'],
      ]);
      expect(bytes.length, greaterThan(400));
    });
  });

  group('R4c — مصدّر Excel بنفس أعمدة CSV', () {
    test('الصفوف تطابق الأعمدة المرئية', () {
      final l = Lead(title: 't', phone: '1', whatsapp: '970')..placeId = 'p';
      final rows = XlsxExporter.buildRows([l], hidden: {'whatsapp'});
      expect(rows, hasLength(2));
      expect(rows[0].contains('whatsapp'), isFalse);
      expect(rows[1].contains('970'), isFalse);
      final full = XlsxExporter.buildRows([l]);
      expect(full[0].length, Lead.csvHeaders.length);
    });
  });

  group('R4c — التصدير الشامل لكل المهام', () {
    test('يقرأ كل الملفات ويلغي التكرار ويملأ المدينة', () async {
      final dir = await Directory.systemTemp.createTemp('alljobs');
      addTearDown(() async {
        await Future.delayed(const Duration(milliseconds: 200));
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      await File(dir.path + '/a.json').writeAsString(jsonEncode({
        'city': 'غزة',
        'leads': [
          {'title': 'أ', 'placeId': 'p1'},
          {'title': 'ب', 'placeId': 'p2'},
        ],
      }));
      await File(dir.path + '/b.json').writeAsString(jsonEncode({
        'city': 'خانيونس',
        'leads': [
          {'title': 'أ-مكرر', 'placeId': 'p1'},
          {'title': 'ج', 'placeId': ''},
        ],
      }));
      await File(dir.path + '/c.log.json').writeAsString('[]');
      final leads = await AllJobsExporter.loadAllLeads(dir);
      // p1 مكرر (مرة واحدة) + p2 + الجهة بلا معرف = 3
      expect(leads, hasLength(3));
      // ترتيب list() غير مضمون — النسخة المحفوظة للـp1 أيٌّ ما كان الملف أولاً.
      expect(
          leads.firstWhere((l) => l.placeId == 'p1').title,
          anyOf('أ', 'أ-مكرر'));
      expect(leads.firstWhere((l) => l.placeId == 'p2').sourceCity, 'غزة');
    });
  });

  group('R4c — الاستئناف التلقائي بعد الحصة', () {
    test('يُستدعى بعد الوقت المحدد', () async {
      final q = QuotaAutoResume();
      var calls = 0;
      q.schedule(DateTime.now().add(const Duration(milliseconds: 60)),
          onResume: () async { calls++; }, guard: () => true);
      await Future.delayed(const Duration(milliseconds: 300));
      expect(calls, 1);
      expect(q.scheduled, isFalse);
    });

    test('حارس false يمنع التنفيذ', () async {
      final q = QuotaAutoResume();
      var calls = 0;
      q.schedule(DateTime.now().add(const Duration(milliseconds: 40)),
          onResume: () async { calls++; }, guard: () => false);
      await Future.delayed(const Duration(milliseconds: 200));
      expect(calls, 0);
    });

    test('الإلغاء يمنع التنفيذ — والجدولة الجديدة تلغي القديمة', () async {
      final q = QuotaAutoResume();
      var calls = 0;
      q.schedule(DateTime.now().add(const Duration(milliseconds: 40)),
          onResume: () async { calls++; }, guard: () => true);
      q.cancel();
      q.schedule(DateTime.now().add(const Duration(milliseconds: 80)),
          onResume: () async { calls += 10; }, guard: () => true);
      await Future.delayed(const Duration(milliseconds: 300));
      expect(calls, 10);
    });
  });

  group('R4c — عدّادات الناقص لكل مهمة', () {
    test('مشتقة من العدادات المحفوظة', () {
      final m = JobMeta(id: 'x', totalLeads: 10, withEmail: 7, withPhone: 9);
      expect(m.missingEmail, 3);
      expect(m.missingPhone, 1);
    });
  });
}
