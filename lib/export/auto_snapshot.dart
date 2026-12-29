import 'dart:io';

import '../models/lead.dart';
import 'csv_exporter.dart';

/// الحفظ التلقائي بالدفعة — وحدة مستقلة (4د):
/// مجلد **بتاريخ البحث** + ملف مرقّم لكل دفعة (ملف 1، 2، 3...)،
/// وملف نهائي مدموج عند الاكتمال — **الملفات المرقّمة لا تُحذف أبداً**.
class AutoSnapshot {
  /// اسم آمن لعناصر الملف/المجلد (عربي مسموح).
  static String safeName(String s) {
    final v = s
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9\u0600-\u06FF]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_+$'), '');
    return v.length > 40 ? v.substring(0, 40) : v;
  }

  /// اسم مجلد البحث: بحث_YYYY-MM-DD_الكلمات
  static String folderLabel(String query, DateTime created) =>
      'بحث_' +
          created.toIso8601String().substring(0, 10) +
          '_' +
          safeName(query);

  /// مفتاح الشركة للتتبّع (لا نفس الشركة مرتين بأي دفعة).
  static String keyOf(Lead l) =>
      l.placeId.isNotEmpty ? l.placeId : (l.title + '|' + l.phone);

  /// دفعة جديدة (ملف مرقّم) — [batch] هي الشركات الجديدة فقط.
  /// يرجع مسار الملف أو '' إن كانت الدفعة فارغة.
  static Future<String> exportBatch(List<Lead> batch,
      {required String folder,
      required int fileNo,
      Set<String> hidden = const {},
      Directory? targetDir}) async {
    if (batch.isEmpty) return '';
    final content = '\uFEFF' + CsvExporter.build(batch, hidden: hidden);
    return _write(content, folder, folder + '_' + fileNo.toString() + '.csv',
        targetDir: targetDir);
  }

  /// الملف النهائي المدموج (كل النتائج) — بلا حذف للملفات المرقّمة.
  static Future<String> exportMerged(List<Lead> leads,
      {required String folder,
      Set<String> hidden = const {},
      Directory? targetDir}) async {
    if (leads.isEmpty) return '';
    final content = '\uFEFF' + CsvExporter.build(leads, hidden: hidden);
    return _write(content, folder, folder + '_مكتمل.csv', targetDir: targetDir);
  }

  /// الكتابة: مجلد بتاريخ البحث إن أمكن (وإلا ملف باسم يحمل التسمية —
  /// التخزين المقيَّد بأندرويد 10+ يمنع المجلدات الفرعية أحياناً).
  static Future<String> _write(String content, String folder, String name,
      {Directory? targetDir}) async {
    if (targetDir != null) {
      final f = File(targetDir.path + '/' + name);
      await f.writeAsString(content, flush: true);
      return f.path;
    }
    for (final base in const [
      '/storage/emulated/0/Download/GM-Scraper',
      '/storage/emulated/0/Download',
    ]) {
      try {
        final d = Directory(base + '/' + folder);
        if (!await d.exists()) await d.create(recursive: true);
        final f = File(d.path + '/' + name);
        await f.writeAsString(content, flush: true);
        return f.path;
      } catch (_) {}
    }
    return CsvExporter.saveContent(content, name);
  }
}
