import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/lead.dart';

/// بناء ملف CSV وحفظه ومشاركته (مع BOM ليفتح بإكسيل بشكل صحيح).
class CsvExporter {
  static String build(List<Lead> leads) {
    final buf = StringBuffer();
    buf.writeln(Lead.csvHeaders.map(_esc).join(','));
    for (final l in leads) {
      buf.writeln(l.toCsvRow().map(_esc).join(','));
    }
    return buf.toString();
  }

  static String _esc(String v) {
    final s = v.replaceAll('"', '""');
    return '"' + s + '"';
  }

  static Future<String> save(List<Lead> leads) async {
    final dir = await getApplicationDocumentsDirectory();
    final name =
        'leads_' + DateTime.now().millisecondsSinceEpoch.toString() + '.csv';
    final file = File(dir.path + '/' + name);
    await file.writeAsString('\uFEFF' + build(leads));
    return file.path;
  }

  static Future<void> saveAndShare(List<Lead> leads) async {
    final path = await save(leads);
    await Share.shareXFiles([XFile(path)], text: 'Google Maps Leads');
  }
}
