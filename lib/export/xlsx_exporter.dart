import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/lead.dart';
import 'export_columns.dart';
import 'xlsx_writer.dart';

/// مصدّر Excel (.xlsx) — وحدة مستقلة (R4c): صفوف Lead ← ملف XLSX حقيقي
/// بنفس أعمدة CSV (وإخفاء الأعمدة يشملها أيضاً).
class XlsxExporter {
  /// الصفوف النصية للتصدير (الصف الأول = العناوين) — قابلة للاختبار.
  static List<List<String>> buildRows(List<Lead> leads,
      {Set<String> hidden = const {}}) {
    final cols = <int>[
      for (var i = 0; i < Lead.csvHeaders.length; i++)
        if (!hidden.contains(Lead.csvHeaders[i])) i
    ];
    final rows = <List<String>>[
      [for (final i in cols) Lead.csvHeaders[i]],
    ];
    final seen = <String>{};
    for (final l in leads) {
      final key = (l.placeId + '|' + l.phone + '|' + l.emails).toLowerCase();
      if (!seen.add(key)) continue;
      final row = l.toCsvRow();
      rows.add([for (final i in cols) row[i]]);
    }
    return rows;
  }

  /// حفظ الملف: مجلد التنزيلات إن أمكن، وإلا مجلد التطبيق.
  static Future<String> save(List<Lead> leads,
      {String label = '', Set<String> hidden = const {}}) async {
    final bytes = buildXlsx(buildRows(leads, hidden: hidden));
    final name = _name(label);
    for (final dir in const [
      '/storage/emulated/0/Download/GM-Scraper',
      '/storage/emulated/0/Download',
    ]) {
      try {
        final d = Directory(dir);
        if (!await d.exists()) await d.create(recursive: true);
        final f = File(d.path + '/' + name);
        await f.writeAsBytes(bytes, flush: true);
        return f.path;
      } catch (_) {}
    }
    final docs = await getApplicationDocumentsDirectory();
    final f = File(docs.path + '/' + name);
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  /// نسخة للمشاركة (مجلد مؤقت — يفتحه ورقة المشاركة).
  static Future<String> saveForShare(List<Lead> leads,
      {String label = '', Set<String> hidden = const {}}) async {
    final bytes = buildXlsx(buildRows(leads, hidden: hidden));
    final dir = await getTemporaryDirectory();
    final f = File(dir.path + '/' + _name(label));
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  static String _name(String label) {
    final safe = label
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9\u0600-\u06FF]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    final stamp = DateTime.now().millisecondsSinceEpoch.toString();
    return 'leads_' + (safe.isEmpty ? 'results' : safe) + '_' + stamp + '.xlsx';
  }
}
