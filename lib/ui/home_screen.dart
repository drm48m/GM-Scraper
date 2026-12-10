import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../state/scraper_state.dart';
import 'results_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget { // v1.0.1
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _queryCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  int _grid = 2;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _requestPermissions();
      context.read<ScraperState>().loadJob();
    });
  }

  Future<void> _requestPermissions() async {
    if (!Platform.isAndroid) return;
    try {
      await Permission.notification.request();
    } catch (_) {}
    try {
      await Permission.storage.request();
    } catch (_) {}
    try {
      await Permission.manageExternalStorage.request();
    } catch (_) {}
    try {
      await FlutterForegroundTask.requestNotificationPermission();
    } catch (_) {}
    try {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (_) {}
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final state = context.read<ScraperState>();
    await state.run(_queryCtrl.text, _cityCtrl.text, grid: _grid);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ResultsScreen()),
    );
  }

  Future<void> _shareDebug(String report) async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(dir.path + '/debug_report.txt');
    await file.writeAsString(report);
    await Share.shareXFiles([XFile(file.path)], text: 'GM Scraper debug report');
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ScraperState>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('GM Scraper'),
        actions: [
          IconButton(
            tooltip: 'النتائج',
            icon: const Icon(Icons.table_chart_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ResultsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'الإعدادات',
            icon: const Icon(Icons.tune),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _queryCtrl,
            decoration: InputDecoration(
              labelText: 'نوع النشاط',
              hintText: 'مثلاً: عيادات أسنان / مطاعم / صالونات',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () => _queryCtrl.clear(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _cityCtrl,
            decoration: InputDecoration(
              labelText: 'المدينة',
              hintText: 'مثلاً: الرياض، دبي، القاهرة',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () => _cityCtrl.clear(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            value: _grid,
            decoration: const InputDecoration(
              labelText: 'نطاق البحث (كلما زاد زادت النتائج)',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 1, child: Text('صغير — نقطة واحدة')),
              DropdownMenuItem(value: 2, child: Text('متوسط — 4 نقاط')),
              DropdownMenuItem(value: 3, child: Text('كبير — 9 نقاط')),
            ],
            onChanged: (v) => setState(() => _grid = v ?? 2),
          ),
          const SizedBox(height: 20),
          if (state.running) ...[
            LinearProgressIndicator(
                value: state.progress > 0 ? state.progress : null),
            const SizedBox(height: 8),
            Text(state.status),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: state.cancel,
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('إيقاف المهمة'),
            ),
          ] else ...[
            FilledButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.search),
              label: const Text('ابدأ الاستخراج'),
            ),
          ],
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'النتائج الحالية: ' + state.leads.length.toString(),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(state.status),
                  if (state.lastError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'تنبيه: ' + state.lastError!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (state.leads.isNotEmpty && !state.running) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: state.clearResults,
              icon: const Icon(Icons.delete_sweep_outlined),
              label: const Text('مسح النتائج المحفوظة'),
            ),
          ],
          if (state.canResume && !state.running) ...[
            const SizedBox(height: 8),
            Card(
              color: Colors.indigo.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('مهمة غير مكتملة:',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Text(state.jobDetails),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                                backgroundColor: Colors.indigo),
                            onPressed: state.resumeJob,
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('استئناف'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: state.cancelJob,
                            icon: const Icon(Icons.delete_outline),
                            label: const Text('إلغاء المهمة'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          if (state.debugReport.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => _shareDebug(state.debugReport),
              icon: const Icon(Icons.bug_report_outlined),
              label: const Text('مشاركة تقرير التشخيص'),
            ),
          const SizedBox(height: 12),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                '💡 نصيحة: ابدأ بنطاق صغير لاختبار النتائج، ثم وسّع النطاق. '
                'كلما زاد التأخير في الإعدادات قلّ خطر الحظر.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
