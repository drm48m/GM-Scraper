import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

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

  static String build(List<Lead> leads) {
    final buf = StringBuffer();
    buf.writeln(Lead.csvHeaders.map(_quote).join(','));
    final phoneIdx = Lead.csvHeaders.indexOf('phone');
    for (final l in leads) {
      final row = l.toCsvRow();
      final cells = <String>[];
      for (var i = 0; i < row.length; i++) {
        cells.add(i == phoneIdx ? _phoneCell(row[i]) : _quote(_safe(row[i])));
      }
      buf.writeln(cells.join(','));
    }
    return buf.toString();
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
  static String _phoneCell(String v) {
    final p = v.replaceAll('"', '').trim();
    if (p.isEmpty) return '""';
    return _quote('\u200F$p');
  }

  /// Saves the CSV and returns the location (a `content://` URI on Android
  /// 10+, a file path on older devices).
  static Future<String> save(List<Lead> leads) async {
    final csv = '\uFEFF${build(leads)}';
    final name = 'leads_${DateTime.now().millisecondsSinceEpoch}.csv';

    if (Platform.isAndroid) {
      try {
        final uri = await _channel.invokeMethod<String>(
          'saveCsv',
          {'name': name, 'content': csv},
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
          await f.writeAsString(csv, flush: true);
          return f.path;
        } catch (_) {}
      }
    }

    // Last resort: the app's own folder (shareable, not browsable).
    final docs = await getApplicationDocumentsDirectory();
    final f = File('${docs.path}/$name');
    await f.writeAsString(csv, flush: true);
    return f.path;
  }
}
