import 'package:flutter/material.dart';

import '../export/export_columns.dart';

/// حوار أعمدة التصدير — وحدة مستقلة (R4b): إظهار/إخفاء كل عمود.
Future<void> showExportColumnsDialog(BuildContext context) async {
  final hidden = Set<String>.from(await ExportColumns.loadHidden());
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        title: const Text('أعمدة التصدير'),
        content: SizedBox(
          width: 340,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: ExportColumns.all.length,
            itemBuilder: (_, i) {
              final id = ExportColumns.all[i];
              return SwitchListTile(
                dense: true,
                value: !hidden.contains(id),
                title: Text(ExportColumns.label(id)),
                onChanged: (v) => setSt(() {
                  if (v) {
                    hidden.remove(id);
                  } else {
                    hidden.add(id);
                  }
                }),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إغلاق'),
          ),
          FilledButton(
            onPressed: () async {
              await ExportColumns.saveHidden(hidden);
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    ),
  );
}
