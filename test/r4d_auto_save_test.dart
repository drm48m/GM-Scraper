import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:maps_lead_kit/export/auto_snapshot.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('4د — الحفظ التلقائي: التسمية', () {
    test('مجلد بتاريخ البحث والكلمات', () {
      final f = AutoSnapshot.folderLabel('مطاعم، بيتزا',
          DateTime(2026, 12, 29));
      expect(f, startsWith('بحث_2026-12-29_'));      expect(f, contains('مطاعم'));    });

    test('الاسم الآمن يحذف الرموز ويحدّد الطول', () {
      expect(AutoSnapshot.safeName('a/b:c*d'), 'a_b_c_d');
      expect(AutoSnapshot.safeName('x').length, 1);
      expect(
          AutoSnapshot.safeName(List.filled(30, 'كلمة-').join('')).length,
          lessThanOrEqualTo(40));
    });

    test('مفتاح الشركة: المعرف أو الاسم+الهاتف', () {
      final a = Lead(title: 'أ', phone: '1')..placeId = 'p';
      expect(AutoSnapshot.keyOf(a), 'p');
      expect(AutoSnapshot.keyOf(Lead(title: 'ب', phone: '2')), 'ب|2');
    });
  });

  group('4د — الدفعات والدمج (الملفات لا تُحذف)', () {
    test('ملف 1 ثم 2 ثم المدموج — والمرقّمة تبقى', () async {
      final dir = await Directory.systemTemp.createTemp('snap');
      addTearDown(() async {
        await Future.delayed(const Duration(milliseconds: 200));
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final folder = AutoSnapshot.folderLabel('مطاعم', DateTime(2026, 12, 29));
      final batch1 = [for (var i = 0; i < 40; i++) Lead(title: 'a' + i.toString(), phone: '1')..placeId = 'p' + i.toString()];
      final batch2 = [for (var i = 40; i < 43; i++) Lead(title: 'a' + i.toString(), phone: '1')..placeId = 'p' + i.toString()];
      final p1 = await AutoSnapshot.exportBatch(batch1,
          folder: folder, fileNo: 1, targetDir: dir);
      final p2 = await AutoSnapshot.exportBatch(batch2,
          folder: folder, fileNo: 2, targetDir: dir);
      expect(p1.endsWith('_1.csv'), isTrue);
      expect(p2.endsWith('_2.csv'), isTrue);
      final merged = await AutoSnapshot.exportMerged([...batch1, ...batch2],
          folder: folder, targetDir: dir);
      expect(merged.contains('مكتمل'), isTrue);
      // الملفات الثلاثة موجودة — لا حذف بعد الدمج.
      expect(await File(p1).exists(), isTrue);
      expect(await File(p2).exists(), isTrue);
      final mergedLines = await File(merged).readAsString();
      expect(mergedLines.split(RegExp(r'\r?\n')).length, greaterThanOrEqualTo(44));
    });

    test('الدفعة الفارغة لا تكتب ملفاً', () async {
      final dir = await Directory.systemTemp.createTemp('snap2');
      addTearDown(() async {
        await Future.delayed(const Duration(milliseconds: 200));
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final p = await AutoSnapshot.exportBatch([],
          folder: 'f', fileNo: 1, targetDir: dir);
      expect(p, '');
    });
  });

  group('4د — عدادات الدفعات تُحفظ بالمهمة', () {
    test('الاستئناف لا يكرر الأرقام ولا الشركات', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('snap3');
      addTearDown(() async {
        await Future.delayed(const Duration(milliseconds: 200));
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final s = ScraperState()..debugDocsDir = dir;
      addTearDown(s.dispose);
      expect(await s.createJob('مطاعم', 'غزة', 1), isTrue);
      final id = s.activeJobId;
      s.autoExportIndex = 3;
      s.autoExportedIds = ['p1', 'p2'];
      await s.debugSaveThrottled('search', 2);
      final s2 = ScraperState()..debugDocsDir = dir;
      addTearDown(s2.dispose);
      s2.activeJobId = id;
      await s2.loadJob();
      expect(s2.autoExportIndex, 3);
      expect(s2.autoExportedIds, ['p1', 'p2']);
    });
  });
}
