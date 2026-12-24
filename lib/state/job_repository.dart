// M2 — استُخرج من scraper_state.dart (منطق الكتابة كما هو حرفياً).
// المسؤولية: I/O ملفات المهام — لا منطق ولا حالة.
// ملاحظة: `_saveJob`/`_loadJobs` (ذاتا الحالة) تنتقل مع JobManager بـM3.
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class JobRepository {
  Future<Directory> docsDir({Directory? debugDocsDir}) async {
    final d = debugDocsDir;
    if (d != null) return d;
    return getApplicationDocumentsDirectory();
  }

  Future<Directory> jobsDir({Directory? debugDocsDir}) async {
    final dir = await docsDir(debugDocsDir: debugDocsDir);
    final jobsDir = Directory('${dir.path}/jobs');
    if (!await jobsDir.exists()) await jobsDir.create(recursive: true);
    return jobsDir;
  }

  static Future<void> writeJobFile(
      Directory dir, String id, String snapshot) async {
    final file = File('${dir.path}/$id.json');
    // Write to a temp file then rename: a kill mid-write cannot corrupt
    // the saved job.
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(snapshot, flush: true);
    await tmp.rename(file.path);
  }
}
