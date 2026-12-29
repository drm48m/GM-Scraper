import 'dart:convert';
import 'dart:io';

import '../models/lead.dart';
import 'csv_exporter.dart';
import 'export_columns.dart';
import 'xlsx_exporter.dart';

/// التصدير الشامل لكل المهام — وحدة مستقلة (R4c): يقرأ كل ملفات المهام
/// ويدمج نتائجها (بلا تكرار عبر placeId) في ملف واحد.
class AllJobsExporter {
  /// كل الشركات من كل ملفات [jobsDir] — بلا تكرار، وcity تُملأ إن خلت.
  static Future<List<Lead>> loadAllLeads(Directory jobsDir) async {
    final out = <Lead>[];
    final seen = <String>{};
    if (!await jobsDir.exists()) return out;
    await for (final f in jobsDir.list()) {
      if (f is! File) continue;
      final name = f.path.split('/').last;
      if (!name.endsWith('.json') ||
          name.endsWith('.log.json') ||
          name.endsWith('.bak')) {
        continue;
      }
      try {
        final data =
            jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final city = (data['city'] ?? '').toString();
        for (final item in ((data['leads'] ?? []) as List)) {
          final l = Lead.fromJson(Map<String, dynamic>.from(item as Map));
          if (l.placeId.isNotEmpty && !seen.add(l.placeId)) continue;
          if (l.sourceCity.isEmpty) l.sourceCity = city;
          out.add(l);
        }
      } catch (_) {}
    }
    return out;
  }

  /// تصدير CSV لكل المهام — نفس أعمدة التصدير المفلترة.
  static Future<String> exportCsv(Directory jobsDir,
      {Set<String> hidden = const {}}) async {
    final leads = await loadAllLeads(jobsDir);
    return CsvExporter.save(leads, label: 'all_jobs', hidden: hidden);
  }

  static Future<String> exportJson(Directory jobsDir,
      {Set<String> hidden = const {}}) async {
    final leads = await loadAllLeads(jobsDir);
    return CsvExporter.saveJson(leads, label: 'all_jobs', hidden: hidden);
  }

  static Future<String> exportXlsx(Directory jobsDir,
      {Set<String> hidden = const {}}) async {
    final leads = await loadAllLeads(jobsDir);
    return XlsxExporter.save(leads, label: 'all_jobs', hidden: hidden);
  }
}
