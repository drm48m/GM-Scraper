import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../export/export_columns.dart';
import '../models/lead.dart';

/// Writes the CSV to the public Downloads folder.
///
/// On Android 10+ direct writes to `/storage/emulated/0/Download` fail under
/// scoped storage, and `MANAGE_EXTERNAL_STORAGE` gets the app rejected by
/// Google Play. So we ask the platform's MediaStore to create the file
/// (no dangerous permission needed) and stream the bytes into it.
class CsvExporter {
  static const MethodChannel _channel = MethodChannel('gm_scraper/csv');

  /// Locations that are reachable from a file manager.
  static bool isPublicPath(String path) =>
      path.startsWith('content://') ||
      path.startsWith('/storage/emulated/0/Download');

  static String build(List<Lead> leads,
      {bool phoneMark = true, Set<String> hidden = const {}}) {
    final buf = StringBuffer();
    // R4b: الأعمدة المخفية تُستبعد — ولا يُحذف عمود من التسجيل أبداً.
    final cols = <int>[
      for (var i = 0; i < Lead.csvHeaders.length; i++)
        if (!hidden.contains(Lead.csvHeaders[i])) i
    ];
    buf.writeln([for (final i in cols) _quote(Lead.csvHeaders[i])].join(','));
    final phoneIdx = Lead.csvHeaders.indexOf('phone');
    final seen = <String>{};
    for (final l in leads) {
      final key = (l.placeId + '|' + l.phone + '|' + l.emails).toLowerCase();
      if (!seen.add(key)) continue;
      // نسخة للتصدير فقط: build لا تعدّل بيانات المستخدم الأصلية.
      final l2 = Lead.fromJson(l.toJson());
      if (l2.emails.isNotEmpty) {
        // TASK CARD #12: لا قص ولا فلترة ثانية — كل إيميل مُجمّع يُصدَّر.
        l2.emails = l2.emails
            .split(';')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .join('; ');
      }
      final row = l2.toCsvRow();
      final cells = <String>[];
      for (final i in cols) {
        cells.add(i == phoneIdx
            ? _phoneCell(row[i], phoneMark)
            : _quote(_safe(row[i])));
      }
      buf.writeln(cells.join(','));
    }
    return buf.toString();
  }

  /// JSON export (مراجعة 2026-12) #11 — نفس منطق CSV: بلا قص ولا فلترة،
  /// وحذف التكرار بنفس المفتاح.
  static String buildJson(List<Lead> leads, {Set<String> hidden = const {}}) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final l in leads) {
      final key = (l.placeId + '|' + l.phone + '|' + l.emails).toLowerCase();
      if (!seen.add(key)) continue;
      // نسخة للتصدير فقط: لا تعدّل بيانات المستخدم الأصلية.
      final l2 = Lead.fromJson(l.toJson());
      if (l2.emails.isNotEmpty) {
        l2.emails = l2.emails
            .split(';')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .join('; ');
      }
      // R4b: نفس أعمدة CSV المفلترة — بلا حذف نهائي.
      final m = l2.toJson();
      final filtered = <String, dynamic>{};
      for (final h in Lead.csvHeaders) {
        if (hidden.contains(h)) continue;
        final k = ExportColumns.jsonKey(h);
        if (m.containsKey(k)) filtered[k] = m[k];
      }
      out.add(filtered);
    }
    return const JsonEncoder.withIndent('  ').convert(out);
  }

  static String _name(String label, {String ext = 'csv'}) {
    final safe = label
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9\u0600-\u06FF]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    final stamp = DateTime.now().millisecondsSinceEpoch.toString();
    return 'leads_' + (safe.isEmpty ? 'results' : safe) + '_' + stamp + '.' + ext;
  }

  static String _quote(String v) => '"${v.replaceAll('"', '""')}"';

  /// Stops Excel/Sheets from running a value as a formula.
  static String _safe(String v) {
    if (v.isEmpty) return v;
    final c = v[0];
    if (c == '=' || c == '+' || c == '-' || c == '@' || c == '\t' || c == '\r') {
      return "'$v";
    }
    return v;
  }

  /// Keeps the leading "+" / "0" of phone numbers.
  ///
  /// Excel needs `="+970..."` to keep the sign, but Google Sheets and
  /// LibreOffice show that literally. The right-to-left mark (U+200F) makes
  /// every spreadsheet treat the cell as plain text while the digits stay
  /// readable, so we use it instead of a formula.
  static String _phoneCell(String v, bool phoneMark) {
    final p = v.replaceAll('"', '').trim();
    if (p.isEmpty) return '""';
    // هاتف حقيقي يبقى كما هو (بلا فاصلة عليا حتى لو بدأ بـ+)؛ أي قيمة
    // أخرى (قد تكون معادلة) تمر على _safe قبل الاقتباس (بند 5.1).
    final looksLikePhone = RegExp(r'^\+?[0-9][0-9 ()\-]{5,}$').hasMatch(p);
    final safe = looksLikePhone ? p : _safe(p);
    // The mark (U+200F) makes Excel/Sheets treat the value as text, so the
    // leading "+" / "0" survive. It is invisible but part of the value.
    return _quote(phoneMark ? '\u200F$safe' : safe);
  }

  /// Writes the CSV to the app cache only, for the share sheet. `save()` can
  /// return a `content://` URI (MediaStore) which the share sheet cannot open
  /// as a file, and sharing should not drop another copy into Downloads.
  static Future<String> saveForShare(List<Lead> leads,
      {bool phoneMark = true,
      String label = '',
      Set<String> hidden = const {}}) async {
    return _writeShare(
        '\uFEFF${build(leads, phoneMark: phoneMark, hidden: hidden)}',
        _name(label));
  }

  /// مراجعة (2026-12) #11: نسخة JSON لورقة المشاركة.
  static Future<String> saveJsonForShare(List<Lead> leads,
      {String label = '', Set<String> hidden = const {}}) async {
    return _writeShare(buildJson(leads, hidden: hidden), _name(label, ext: 'json'));
  }

  static Future<String> _writeShare(String content, String name) async {
    final dir = await getTemporaryDirectory();
    final f = File(
        '${dir.path}/' + name);
    await f.writeAsString(content, flush: true);
    return f.path;
  }

  /// Saves the CSV and returns the location (a `content://` URI on Android
  /// 10+, a file path on older devices).
  static Future<String> save(List<Lead> leads,
      {bool phoneMark = true,
      String label = '',
      Set<String> hidden = const {}}) async {
    return saveContent(
        '\uFEFF${build(leads, phoneMark: phoneMark, hidden: hidden)}',
        _name(label));
  }

  /// مراجعة (2026-12) #11: حفظ JSON بنفس مسار CSV (MediaStore ثم التنزيلات).
  static Future<String> saveJson(List<Lead> leads,
      {String label = '', Set<String> hidden = const {}}) async {
    return saveContent(buildJson(leads, hidden: hidden), _name(label, ext: 'json'));
  }

  /// حفظ محتوى جاهز باسم صريح (تستعمله الوحدات المستقلة كـAutoSnapshot).
  static Future<String> saveContent(String content, String name) async {

    // أندرويد 9 وما قبله: الكتابة المباشرة تحتاج إذن التخزين.
    try {
      await Permission.storage.request();
    } catch (_) {}

    if (Platform.isAndroid) {
      try {
        final uri = await _channel.invokeMethod<String>(
          'saveCsv',
          {'name': name, 'content': content},
        );
        if (uri != null && uri.isNotEmpty) return uri;
      } catch (_) {
        // Fall through to the legacy path below.
      }
      // Android 9 and older: plain write, WRITE_EXTERNAL_STORAGE covers it.
      for (final dir in const [
        '/storage/emulated/0/Download/GM-Scraper',
        '/storage/emulated/0/Download',
      ]) {
        try {
          final d = Directory(dir);
          if (!await d.exists()) await d.create(recursive: true);
          final f = File('${d.path}/$name');
          await f.writeAsString(content, flush: true);
          return f.path;
        } catch (_) {}
      }
    }

    // Last resort: the app's own folder (shareable, not browsable).
    final docs = await getApplicationDocumentsDirectory();
    final f = File('${docs.path}/$name');
    await f.writeAsString(content, flush: true);
    return f.path;
  }
}
