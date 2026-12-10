import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../export/csv_exporter.dart';
import '../models/lead.dart';
import '../state/scraper_state.dart';

class ResultsScreen extends StatefulWidget {
  const ResultsScreen({super.key});

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ScraperState>();
    final rows = state.filter(_query);

    return Scaffold(
      appBar: AppBar(title: const Text('النتائج')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                labelText: 'بحث داخل النتائج',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(
                    child: Text('لا توجد نتائج بعد — ابدأ مهمة بحث أولاً'),
                  )
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, i) =>
                        _LeadTile(lead: rows[i], index: i + 1),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: rows.isEmpty
                      ? null
                      : () async {
                          final path = await CsvExporter.save(rows);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('تم حفظ الملف: ' + path)),
                          );
                        },
                  icon: const Icon(Icons.save_alt),
                  label: const Text('حفظ CSV'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      rows.isEmpty
                          ? null
                          : () async {
                              try {
                                await CsvExporter.saveAndShare(rows);
                              } catch (e) {
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content:
                                          Text('فشلت المشاركة — جرّب حفظ الملف أولاً')),
                                );
                              }
                            },
                  icon: const Icon(Icons.share),
                  label: const Text('مشاركة'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LeadTile extends StatelessWidget {
  final Lead lead;
  final int index;

  const _LeadTile({required this.lead, required this.index});

  @override
  Widget build(BuildContext context) {
    final socials = <String>[
      if (lead.instagram.isNotEmpty) 'Instagram',
      if (lead.facebook.isNotEmpty) 'Facebook',
      if (lead.linkedin.isNotEmpty) 'LinkedIn',
      if (lead.tiktok.isNotEmpty) 'TikTok',
      if (lead.youtube.isNotEmpty) 'YouTube',
      if (lead.x.isNotEmpty) 'X',
    ];

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(radius: 14, child: Text(index.toString())),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    lead.title.isEmpty ? '(بدون اسم)' : lead.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (lead.intentScore > 0)
                  Chip(
                    label: Text('🔥 سكور: ' + lead.intentScore.toString() + '/100'),
                    backgroundColor: Colors.teal.shade50,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (lead.phone.isNotEmpty)
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text('📞 ' + lead.phone),
              ),
            if (lead.emails.isNotEmpty)
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text('✉️ ' + lead.emails),
              ),
            if (lead.website.isNotEmpty)
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text('🌐 ' + lead.website),
              ),
            if (lead.category.isNotEmpty) Text('🏷️ ' + lead.category),
            if (lead.address.isNotEmpty) Text('📍 ' + lead.address),
            if (lead.rating.isNotEmpty) Text('⭐ ' + lead.rating),
            if (socials.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  children: socials.map((s) => Chip(label: Text(s))).toList(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
