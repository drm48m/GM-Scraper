import 'dart:async';
import 'dart:io';

import '../state/scraper_state.dart' show kAppVersion;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/scraper_state.dart';
import 'onboarding_screen.dart';
import 'results_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _queryCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  int _grid = 2;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final state = context.read<ScraperState>();
      await state.init();
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      if (!(prefs.getBool('onboarding_done') ?? false)) {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const OnboardingScreen()),
        );
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<ScraperState>().onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _queryCtrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  /// Same report as Settings > Advanced, but one tap from the home screen so
  /// a "no results" run can be shared without digging through the settings.
  void _showReport(BuildContext context, ScraperState state) {
    final report = '${state.debugReport}\n'
        'آخر نوع صفحة: ${state.lastPageType}\n'
        'آخر خطأ: ${state.lastError ?? '-'}\n'
        'الحالة: ${state.status}\n'
        'النتائج: ${state.leads.length}\n'
        'النظام: ${Platform.operatingSystemVersion}';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تقرير التشخيص'),
        content: SingleChildScrollView(child: SelectableText(report)),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: report));
              Navigator.of(ctx).pop();
            },
            child: const Text('نسخ'),
          ),
          TextButton(
            onPressed: () => Share.share(report),
            child: const Text('مشاركة'),
          ),
        ],
      ),
    );
  }

  Future<void> _start() async {
    final state = context.read<ScraperState>();
    if (_queryCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اكتب نوع النشاط أولاً')),
      );
      return;
    }
    if (state.canResume &&
        (state.jobQuery != _queryCtrl.text.trim() ||
            state.jobCity != _cityCtrl.text.trim())) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('في مهمة غير مكتملة'),
          content: const Text(
              'بدء بحث جديد سيحل محل المهمة المحفوظة. استمر؟ (للاستئناف اضغط إلغاء ثم زر الاستئناف)'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('ابدأ جديداً'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    FocusScope.of(context).unfocus();
    await state.run(_queryCtrl.text, _cityCtrl.text, grid: _grid);
    if (!mounted) return;
    final onTop = ModalRoute.of(context)?.isCurrent ?? false;
    if (onTop && state.leads.isNotEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ResultsScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ScraperState>();    return Scaffold(
      appBar: AppBar(
        title: Text('GM Scraper v' + kAppVersion),
        actions: [
          IconButton(
            tooltip: 'الإعدادات',
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.of(context).push(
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
            enabled: !state.running,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'نوع النشاط',
              hintText: 'مثال: عيادات أسنان',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _cityCtrl,
            enabled: !state.running,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => state.running ? null : _start(),
            decoration: const InputDecoration(
              labelText: 'المدينة',
              hintText: 'مثال: غزة',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.location_city),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _grid,
            decoration: const InputDecoration(
              labelText: 'حجم البحث',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.grid_view),
            ),
            items: const [
              DropdownMenuItem(value: 1, child: Text('صغير — الأسرع (منطقة وحدة)')),
              DropdownMenuItem(value: 2, child: Text('متوسط — توازن (4 مناطق)')),
              DropdownMenuItem(
                  value: 3, child: Text('كبير — أكتر نتائج وأبطأ (9 مناطق)')),
            ],
            onChanged: state.running ? null : (v) => setState(() => _grid = v ?? 2),
          ),
          const SizedBox(height: 16),
          if (state.running) ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: state.cancel,
              icon: const Icon(Icons.stop),
              label: const Text('إيقاف'),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: state.progress),
            const SizedBox(height: 6),
            Text('${(state.progress * 100).round()}% — ${state.phaseLabel}',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(state.status),
          ] else ...[
            FilledButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.play_arrow),
              label: const Text('ابدأ البحث'),
            ),
          ],
          const SizedBox(height: 12),
          if (state.canResume)
            Card(
              color: Colors.amber.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('في مهمة غير مكتملة',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text(state.jobDetails),
                    const SizedBox(height: 8),
                    Row(children: [
                      FilledButton(
                        onPressed: () async {
                          await state.resumeJob();
                          if (!mounted) return;
                          final nav = Navigator.of(context);
                          final onTop =
                              ModalRoute.of(context)?.isCurrent ?? false;
                          if (onTop && state.leads.isNotEmpty) {
                            nav.push(MaterialPageRoute(
                                builder: (_) => const ResultsScreen()));
                          }
                        },
                        child: const Text('استئناف'),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: state.cancelJob,
                        child: const Text('إلغاء المهمة'),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    Chip(label: Text('الشركات: ${state.leads.length}')),
                    Chip(label: Text('مع هاتف: ${state.withPhone}')),
                    Chip(label: Text('مع إيميل: ${state.withEmail}')),
                  ]),
                  if (!state.running) ...[
                    const SizedBox(height: 8),
                    Text(state.status),
                  ],
                  if (state.lastError != null) ...[
                    const SizedBox(height: 8),
                    Text(state.lastError!,
                        style: const TextStyle(color: Colors.red)),
                  ],
                  if (!state.running && state.settings.debugMode) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _showReport(context, state),
                      icon: const Icon(Icons.bug_report),
                      label: const Text('تقرير التشخيص'),
                    ),
                  ],
                  if (state.leads.isNotEmpty && !state.running) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ResultsScreen()),
                      ),
                      icon: const Icon(Icons.list),
                      label: const Text('عرض النتائج'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const _LiveLogCard(),
          const SizedBox(height: 8),
          const Text(
            'نصيحة: ابدأ بحجم "صغير" لتجرّب. التطبيق بيأخذ استراحات وبيتأخر عشوائياً عمداً عشان جوجل ما تحظرك، فالمهمة الكبيرة بتاخد وقت.',
            style: TextStyle(color: Colors.black54),
          ),
        ],
      ),
    );
  }
}


class _LiveLogCard extends StatefulWidget {
  const _LiveLogCard();
  @override
  State<_LiveLogCard> createState() => _LiveLogCardState();
}

class _LiveLogCardState extends State<_LiveLogCard>
    with WidgetsBindingObserver {
  bool _problemsOnly = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startTick();
  }

  /// لا مؤقت شغّال بالخلفية (بند 5) — يُلغى عند الذهاب ويُعاد عند العودة.
  void _startTick() {
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startTick();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    super.dispose();
  }

  static Color _levelColor(String level) {
    switch (level) {
      case 'success':
        return Colors.green;
      case 'warn':
        return Colors.orange;
      case 'error':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  static IconData _levelIcon(String level) {
    switch (level) {
      case 'success':
        return Icons.check_circle_outline;
      case 'warn':
        return Icons.warning_amber_outlined;
      case 'error':
        return Icons.error_outline;
      default:
        return Icons.info_outline;
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _hms(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '$h:${_two(m)}:${_two(s)}' : '${_two(m)}:${_two(s)}';
  }

  void _copy(List<LogEntry> entries) {
    final text = entries.map((e) {
      final t =
          '${_two(e.time.hour)}:${_two(e.time.minute)}:${_two(e.time.second)}';
      final chips = e.chips.isEmpty ? '' : ' [' + e.chips.join(' ') + ']';
      return '$t ${e.message}$chips';
    }).join('\n');
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('نُسخ السجل')));
  }

  void _expand(List<LogEntry> entries) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('السجل المباشر'),
        content: SizedBox(
          width: double.maxFinite,
          height: 420,
          child: ListView.builder(
            itemCount: entries.length,
            itemBuilder: (_, i) => _line(entries[i], compact: false),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('إغلاق')),
        ],
      ),
    );
  }

  Widget _line(LogEntry e, {bool compact = true}) {
    final t = _two(e.time.hour) + ':' + _two(e.time.minute);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_levelIcon(e.level), size: 15, color: _levelColor(e.level)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(e.message,
                style: TextStyle(
                    fontSize: compact ? 12 : 13, color: Colors.black87)),
          ),
          if (e.chips.isNotEmpty)
            Text(e.chips.join(' '),
                style: const TextStyle(fontSize: 11, color: Colors.black54)),
          const SizedBox(width: 6),
          Text(t, style: const TextStyle(fontSize: 10, color: Colors.black45)),
        ],
      ),
    );
  }

  Widget _step(String label, String state2, String counter) {
    IconData icon = Icons.radio_button_unchecked;
    Color color = Colors.black26;
    if (state2 == 'done') {
      icon = Icons.check_circle;
      color = Colors.green;
    } else if (state2 == 'current') {
      icon = Icons.timelapse;
      color = Colors.teal;
    } else if (state2 == 'skipped') {
      icon = Icons.skip_next;
      color = Colors.grey;
    }
    return Expanded(
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 3),
              Flexible(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: color)),
              ),
            ],
          ),
          Text(counter,
              style: const TextStyle(fontSize: 10, color: Colors.black54)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ScraperState>();
    if (state.activityLog.isEmpty && state.status == 'جاهز للبدء') {
      return const SizedBox.shrink();
    }
    final entries = _problemsOnly
        ? state.activityLog.reversed
            .where((e) => e.level == 'warn' || e.level == 'error')
            .toList()
        : state.activityLog.reversed.toList();
    final total = state.leads.length;
    final detailsDone = state.leads.where((l) => l.detailsDone).length;
    final scanned = state.leads.where((l) => l.fetchStatus.isNotEmpty).length;
    final ph = state.jobPhase;
    final scanSkipped = !state.settings.scanSites;
    final waitEnd = state.waitEndsAt;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _step('البحث', ph == 'search' ? 'current' : 'done',
                    '✓ ' + total.toString()),
                _step(
                    'التفاصيل',
                    ph == 'enrich'
                        ? 'current'
                        : (ph == 'search' ? 'up' : 'done'),
                    detailsDone.toString() + '/' + total.toString()),
                _step(
                    'المواقع',
                    scanSkipped
                        ? 'skipped'
                        : (ph == 'scan'
                            ? 'current'
                            : (ph == 'done' ? 'done' : 'up')),
                    scanned.toString()),
                _step('الختام', ph == 'done' ? 'done' : 'up', '—'),
              ],
            ),
            const Divider(height: 16),
            Row(
              children: [
                const Icon(Icons.play_arrow, size: 16, color: Colors.teal),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(state.status,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600)),
                ),
                if (waitEnd != null)
                  Text(
                    (state.waitLabel.isEmpty ? 'انتظار' : state.waitLabel) +
                        ' ' +
                        _hms(waitEnd.difference(DateTime.now())),
                    style: const TextStyle(fontSize: 12, color: Colors.orange),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                ChoiceChip(
                  label: const Text('الكل', style: TextStyle(fontSize: 11)),
                  selected: !_problemsOnly,
                  onSelected: (_) => setState(() => _problemsOnly = false),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label:
                      const Text('المشاكل فقط', style: TextStyle(fontSize: 11)),
                  selected: _problemsOnly,
                  onSelected: (_) => setState(() => _problemsOnly = true),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'نسخ السجل',
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () => _copy(entries),
                ),
                IconButton(
                  tooltip: 'ملء الشاشة',
                  icon: const Icon(Icons.open_in_full, size: 18),
                  onPressed: () => _expand(entries),
                ),
              ],
            ),
            SizedBox(
              height: 260,
              child: entries.isEmpty
                  ? const Center(
                      child: Text('لا أحداث بعد',
                          style: TextStyle(color: Colors.black45)))
                  : ListView.builder(
                      itemCount: entries.length,
                      itemBuilder: (_, i) => _line(entries[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
