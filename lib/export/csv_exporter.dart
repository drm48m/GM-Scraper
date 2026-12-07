import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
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
    await _ensureStoragePermission();
    final name =
        'leads_' + DateTime.now().millisecondsSinceEpoch.toString() + '.csv';
    final content = '\uFEFF' + build(leads);

    // 1) الهدف الأساسي: فولدر Downloads/GM-Scraper
    final candidates = <String>[
      '/storage/emulated/0/Download/GM-Scraper',
      '/storage/emulated/0/Download',
    ];
    for (final path in candidates) {
      try {
        final d = Directory(path);
        await d.create(recursive: true);
        final f = File(path + '/' + name);
        await f.writeAsString(content);
        return f.path;
      } catch (_) {}
    }

    // 2) احتياطي: مخزن التطبيق
    final dir = await getApplicationDocumentsDirectory();
    final file = File(dir.path + '/' + name);
    await file.writeAsString(content);
    return file.path;
  }

  static Future<void> _ensureStoragePermission() async {
    if (!Platform.isAndroid) return;
    try {
      var status = await Permission.manageExternalStorage.status;
      if (!status.isGranted) {
        status = await Permission.manageExternalStorage.request();
      }
      if (!status.isGranted) {
        await Permission.storage.request();
      }
    } catch (_) {}
  }

  static Future<void> saveAndShare(List<Lead> leads) async {
    final path = await save(leads);
    await Share.shareXFiles([XFile(path)], text: 'Google Maps Leads');
  }
}