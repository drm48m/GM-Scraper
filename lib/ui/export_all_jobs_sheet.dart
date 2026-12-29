import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../export/all_jobs_exporter.dart';
import '../export/csv_exporter.dart';
import '../export/export_columns.dart';
import '../state/scraper_state.dart';

/// ورقة التصدير الشامل لكل المهام — وحدة مستقلة (R4c).
Future<void> showExportAllJobsSheet(BuildContext context, ScraperState state) async {
  if (state.running) {
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('في مهمة جارية — انتظر انتهائها')));
    return;
  }
  final hidden = await ExportColumns.loadHidden();
  Future<void> run(String kind) async {
    final dir = await JobRepository().jobsDir();
    String path;
    if (kind == 'csv') {
      path = await AllJobsExporter.exportCsv(dir, hidden: hidden);
    } else if (kind == 'json') {
      path = await AllJobsExporter.exportJson(dir, hidden: hidden);
    } else {
      path = await AllJobsExporter.exportXlsx(dir, hidden: hidden);
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(CsvExporter.isPublicPath(path)
            ? 'انحفظ التصدير الشامل في مجلد Downloads/GM-Scraper'
            : 'انحفظ التصدير الشامل داخل مجلد التطبيق')));
  }

  await showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Wrap(
        children: [
          ListTile(
            leading: const Icon(Icons.table_chart),
            title: const Text('تصدير كل المهام (CSV)'),
            onTap: () { Navigator.of(ctx).pop(); run('csv'); },
          ),
          ListTile(
            leading: const Icon(Icons.data_object),
            title: const Text('تصدير كل المهام (JSON)'),
            onTap: () { Navigator.of(ctx).pop(); run('json'); },
          ),
          ListTile(
            leading: const Icon(Icons.grid_on),
            title: const Text('تصدير كل المهمات (Excel / XLSX)'),
            onTap: () { Navigator.of(ctx).pop(); run('xlsx'); },
          ),
          ListTile(
            leading: const Icon(Icons.share),
            title: const Text('مشاركة Excel شامل'),
            onTap: () async {
              Navigator.of(ctx).pop();
              final dir = await JobRepository().jobsDir();
              final leads = await AllJobsExporter.loadAllLeads(dir);
              final path = await CsvExporter.saveForShare(leads,
                  label: 'all_jobs', hidden: hidden);
              await Share.shareXFiles([XFile(path)], text: 'تصدير GM Scraper الشامل');
            },
          ),
        ],
      ),
    ),
  );
}
