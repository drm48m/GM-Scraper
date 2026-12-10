import 'dart:io';

import 'package:media_store_plus/media_store_plus.dart';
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

  /// الحفظ: MediaStore أولاً (بدون أذونات خطرة)، ثم محاولات بديلة.
  static Future<String> save(List<Lead> leads) async {
    final name =
        'leads_' + DateTime.now().millisecondsSinceEpoch.toString() + '.csv';
    final content = '\uFEFF' + build(leads);

    // 1) MediaStore — بدون إذن التخزين الخطر (Android 10+)
    try {
      final tmpDir = await getTemporaryDirectory();
      final temp = File(tmpDir.path + '/' + name);
      await temp.writeAsString(content);
      final info = await MediaStore().saveFile(
        tempFilePath: temp.path,
        dirType: DirType.download,
        dirName: DirName.download,
        relativePath: 'GM-Scraper',
      );
      if (info != null) {
        return 'Downloads/GM-Scraper/' + info.name;
      }
    } catch (_) {}

    // 2) كتابة مباشرة (احتياطية — تحتاج إذناً)
    await _ensureStoragePermission();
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

    // 3) مخزن التطبيق (آخر حل)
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
