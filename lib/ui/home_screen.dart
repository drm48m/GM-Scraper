import 'dart:async';
import 'dart:io';

import '../state/scraper_state.dart' show kAppVersion;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../export/csv_exporter.dart';
import '../export/export_columns.dart';
import '../models/job_meta.dart';
import '../state/scraper_state.dart';
import 'onboarding_screen.dart';
import 'export_all_jobs_sheet.dart';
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
    } else if (state == AppLifecycleState.paused) {
      context.read<ScraperState>().onAppPaused();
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
        'notification=${state.notificationState} | checked_at=${state.notificationCheckedAt ?? '-'}\n'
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
    if (state.running) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('في مهمة جارية — لا يمكن بدء بحث آخر')),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    // M7/الخطأ 15: مهمة غير مكتملة بنفس البحث بحجم شبكة مختلف — اسأل.
    var startNew = false;
    final existing =
        state.findIncompleteJob(_queryCtrl.text, _cityCtrl.text);
    if (existing != null && existing.grid != _grid) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('في مهمة غير مكتملة بنفس البحث'),
          content: Text('مهمة شبكة ' +
              existing.grid.toString() +
              '×' + existing.grid.toString() +
              ' (' + existing.totalLeads.toString() +
              ' نتيجة) — تكمّلها ولا تبدأ مهمة جديدة بشبكة ' +
              _grid.toString() + '×' + _grid.toString() + '؟'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('كمّل القديمة')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('مهمة جديدة')),
          ],
        ),
      );
      startNew = choice == true;
    }
    await state.run(_queryCtrl.text, _cityCtrl.text,
        grid: _grid, startNewInstead: startNew);
    if (!mounted) return;
    if (state.consumeLimitReached()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(state.status)),
      );
      return;
    }
    final onTop = ModalRoute.of(context)?.isCurrent ?? false;
    if (onTop && state.leads.isNotEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => ResultsScreen(jobId: state.activeJobId)),
      );
    }
  }

  /// وقت نسبي (بند 1.4): الآن / قبل N د / قبل N س / اليوم H:MM ص/م /
  /// أمس H:MM ص/م / وإلا D/M.
  String _relTime(DateTime t) {
    final now = DateTime.now();
    final d = now.difference(t);
    if (d.inMinutes < 1) return 'الآن';
    if (d.inMinutes < 60) return 'قبل ' + d.inMinutes.toString() + ' د';
    if (d.inHours < 24) return 'قبل ' + d.inHours.toString() + ' س';
    if (_sameDay(t, now)) return 'اليوم ' + _clock12(t);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    if (_sameDay(t, yesterday)) return 'أمس ' + _clock12(t);
    return t.day.toString() + '/' + t.month.toString();
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String _clock12(DateTime t) {
    final h24 = t.hour;
    final h = h24 % 12 == 0 ? 12 : h24 % 12;
    final mm = t.minute.toString().padLeft(2, '0');
    return h.toString() + ':' + mm + ' ' + (h24 < 12 ? 'ص' : 'م');
  }

  String _phaseAr(String p) {
    switch (p) {
      case 'search':
        return 'البحث في الخرائط';
      case 'enrich':
        return 'جمع التفاصيل';
      case 'scan':
        return 'فحص مواقع الشركات';
      default:
        return 'منتهية';
    }
  }

  Future<void> _confirmDelete(ScraperState state, JobMeta job) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف المهمة؟'),
        content: Text('رح تُحذف المهمة ونتائجها (' +
            job.totalLeads.toString() +
            ') نهائياً.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('لا'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('نعم، احذف'),
          ),
        ],
      ),
    );
    if (ok == true) await state.deleteJob(job.id);
  }

  /// بند 2.1: حوار إلغاء المهمة من زر X.
  Future<void> _confirmCancel(ScraperState state, JobMeta job) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إلغاء المهمة؟'),
        content: Text('ما رح تقدر تستأنف هذه المهمة، والنتائج المحفوظة (' +
            job.totalLeads.toString() +
            ') بتضل محفوظة.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('لا'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('نعم، ألغِ'),
          ),
        ],
      ),
    );
    if (ok == true) await state.cancelJob(job.id);
  }

  /// بند 2.3: حالة التوقف — عدّاد للحصة، أو ✓ جاهز، أو نص فقط.
  List<Widget> _stopWidgets(ScraperState state, JobMeta job) {
    // العدّاد (mm:ss) بالزاوية تحت زر X — أثناء الانتظار فقط
    // (استراحة/حصة/حظر) وللبطاقة النشطة فقط — بلا تكرار (بند العدّاد).
    final isActiveCard = job.id == state.activeJobId;
    if (isActiveCard) {
      final waitEnd = state.waitEndsAt;
      if (waitEnd != null && DateTime.now().isBefore(waitEnd)) {
        return [
          Align(
            alignment: AlignmentDirectional.bottomEnd,
            child: _CountdownText(target: waitEnd),
          ),
        ];
      }
    }
    final sr = job.stopReason;
    if (sr.isEmpty || job.phase == 'done') return const [];
    if (sr == 'quota') {
      final resumeAt = state.quotaResumeAt;
      if (DateTime.now().isBefore(resumeAt)) {
        return [
          if (isActiveCard)
            Align(
              alignment: AlignmentDirectional.bottomEnd,
              child: _CountdownText(target: resumeAt),
            )
          else
            Text('بانتظار الحصة',
                style: const TextStyle(color: Colors.black54, fontSize: 12)),
        ];
      }
      return [
        Row(children: const [
          Icon(Icons.check_circle, color: Colors.green, size: 16),
          SizedBox(width: 4),
          Text('جاهز للاستئناف', style: TextStyle(color: Colors.green)),
        ]),
      ];
    }
    return [
      Text(_stopAr(sr),
          style: const TextStyle(color: Colors.black54, fontSize: 12)),
    ];
  }

  String _stopAr(String sr) {
    switch (sr) {
      case 'blocked':
        return 'توقف: حظر من جوجل';
      case 'cancelled':
        return 'ملغاة';
      case 'error':
        return 'توقف: خطأ';
      case 'quota':
        return 'بانتظار الحصة';
      default:
        return '';
    }
  }

  /// بند 3.4 + R2.3: الوقت المتبقي — كل مهمة تعرض تقديرها هي؛ المهمة
  /// النشطة الجارية تستمر بالمعايرة الحية. بلا سطر قبل معرفة الشركات
  /// ولا قبل أول حفظ (أعداد 0 للملفات القديمة).
  List<Widget> _estimateWidgets(ScraperState state, JobMeta job) {
    final Estimate? est;
    if (job.id == state.activeJobId) {
      est = state.estimateNow;
    } else if (job.detailRemaining <= 0 &&
        job.siteRemaining <= 0 &&
        job.deepRemaining <= 0) {
      est = null;
    } else {
      est = estimateRemaining(
        leadsCount: job.totalLeads,
        detailRemaining: job.detailRemaining,
        siteRemaining: job.siteRemaining,
        deepRemaining: job.deepRemaining,
      );
    }
    if (est == null) return const [];
    return [
      Text('الوقت المتبقي: ' + _humanRange(est),
          style: const TextStyle(color: Colors.black54, fontSize: 12)),
    ];
  }

  String _humanRange(Estimate e) {
    if (e.high.inMinutes < 90) {
      return 'حوالي ' +
          e.low.inMinutes.toString() +
          ' إلى ' +
          e.high.inMinutes.toString() +
          ' دقيقة (تقدير)';
    }
    String h(Duration d) {
      final v = d.inMinutes / 60.0;
      final rr = v >= 10 ? v.round() : (v * 10).round() / 10.0;
      return rr.toString();
    }
    return 'حوالي ' + h(e.low) + ' إلى ' + h(e.high) + ' ساعات (تقدير)';
  }

  Future<void> _openResults(ScraperState state, JobMeta job) async {
    final ok = await state.openJob(job.id);
    if (!ok || !mounted) return;
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => ResultsScreen(jobId: job.id)));
  }

  /// فتح مهمة بلا نتائج: يحمّل سجلها ويعرضه (بند 2.2).
  Future<void> _showJobLog(ScraperState state, JobMeta job) async {
    final ok = await state.openJob(job.id);
    if (!ok || !mounted) return;
    final lines = state.activityLog
        .map((e) =>
            '${e.time.hour.toString().padLeft(2, '0')}:${e.time.minute.toString().padLeft(2, '0')} ${e.message}')
        .join('\n');
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('سجل المهمة'),
        content: SingleChildScrollView(
          child: SelectableText(lines.isEmpty ? 'السجل فارغ' : lines),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportJob(ScraperState state, JobMeta job) async {
    final ok = await state.openJob(job.id);
    if (!ok) return;
    try {
      final path = await CsvExporter.save(state.leads,
          label: job.query + ' ' + job.city,
          phoneMark: state.settings.csvPhoneMark,
          hidden: await ExportColumns.loadHidden());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(CsvExporter.isPublicPath(path)
              ? 'انحفظ في مجلد Downloads/GM-Scraper'
              : 'انحفظ داخل مجلد التطبيق — للتصدير الخارجي استخدم المشاركة من شاشة النتائج')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر حفظ الملف: ' + e.toString())));
    }
  }

  Widget _jobCard(ScraperState state, JobMeta job) {
    final isActive = state.running && job.id == state.activeJobId;
    final interpreted = job.googleInterpretedAs.trim();
    final showInterpreted =
        interpreted.isNotEmpty && interpreted != job.query.trim();
    return Card(
      color: isActive ? Colors.amber.shade50 : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            // مساحة زر X أعلى اليسار حتى لا يتراكب مع المحتوى (بند 2.1).
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 40, top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1) العنوان
                  Text(
                    job.query + (job.city.isEmpty ? '' : ' — ' + job.city),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  // 2) "جوجل فهمتها كـ" — فقط إن اختلفت عن الاستعلام
                  if (showInterpreted) ...[
                    const SizedBox(height: 2),
                    Text('جوجل فهمتها كـ: ' + interpreted,
                        style: const TextStyle(
                            color: Colors.black54, fontSize: 12)),
                  ],
                  const SizedBox(height: 4),
                  // 3) النطاق
                  Text('شبكة ' +
                      job.grid.toString() +
                      '×' +
                      job.grid.toString() +
                      ' — المناطق ' +
                      job.areasDone.toString() +
                      ' من ' +
                      job.areasTotal.toString() +
                      (job.keywordCount > 1
                          ? ' — كلمة ' +
                              (job.keywordIndex + 1).toString() +
                              ' من ' +
                              job.keywordCount.toString()
                          : '')),
                  // 4) التقدم + العدادات
                  Text(_phaseAr(job.phase) +
                      ' — شركات ' +
                      job.totalLeads.toString() +
                      ' — هاتف ' +
                      job.withPhone.toString() +
                      ' — إيميل ' +
                      job.withEmail.toString() +
                      ' — جديدة ' +
                      job.freshCount.toString() +
                      '، من الكاش ' +
                      job.cachedCount.toString()),
                  // R4c: عدّادات «ناقص» لكل مهمة.
                  if (job.totalLeads > 0)
                    Text('ناقص: ' +
                        job.missingEmail.toString() +
                        ' بلا إيميل · ' +
                        job.missingPhone.toString() +
                        ' بلا هاتف',
                        style: const TextStyle(
                            color: Colors.black54, fontSize: 12)),
                  // 5) التواريخ النسبية
                  Text(
                      'أُنشئت: ' +
                          _relTime(job.createdAt) +
                          ' — آخر نشاط: ' +
                          _relTime(job.updatedAt),
                      style: const TextStyle(
                          color: Colors.black54, fontSize: 12)),
                  // 6) حالة التوقف + 7) العدّاد/الجاهزية (بند 2.3)
                  ..._stopWidgets(state, job),
                  // 8) الوقت المتبقي (بند 3)
                  ..._estimateWidgets(state, job),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    if (isActive) ...[
                      const Chip(label: Text('جارية الآن')),
                    ] else ...[
                      FilledButton(
                        onPressed: state.running
                            ? null
                            : () async {
                                await state.resumeJob(job.id);
                                if (!mounted) return;
                                final onTop =
                                    ModalRoute.of(context)?.isCurrent ?? false;
                                if (onTop && state.leads.isNotEmpty) {
                                  Navigator.of(context).push(MaterialPageRoute(
                                      builder: (_) =>
                                          ResultsScreen(jobId: job.id)));
                                }
                              },
                        child: const Text('استئناف'),
                      ),
                      if (state.running)
                        const Text('في مهمة جارية',
                            style: TextStyle(
                                color: Colors.black54, fontSize: 12)),
                    ],
                    if (job.totalLeads > 0)
                      TextButton(
                        onPressed: () => _openResults(state, job),
                        child: const Text('فتح النتائج'),
                      ),
                  ]),
                ],
              ),
            ),
            // زر X أعلى اليسار (end في RTL) — بند 2.1
            PositionedDirectional(
              end: 0,
              top: 0,
              child: IconButton(
                tooltip: 'إلغاء المهمة',
                icon: const Icon(Icons.close),
                onPressed: () => _confirmCancel(state, job),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _savedCard(ScraperState state, JobMeta job) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              job.query +
                  (job.city.isEmpty ? '' : ' — ' + job.city) +
                  (job.cancelled ? ' (ملغاة)' : ''),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(job.totalLeads == 0
                ? 'بدون نتائج — ' +
                    (job.cancelled ? 'ملغاة' : 'انتهت بدون نتائج')
                : 'نتائج ' +
                    job.totalLeads.toString() +
                    ' — هاتف ' +
                    job.withPhone.toString() +
                    ' — إيميل ' +
                    job.withEmail.toString() +
                    ' — ناقص ' +
                    job.missingEmail.toString() +
                    ' بلا إيميل — ' +
                    _relTime(job.updatedAt)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              FilledButton(
                onPressed: job.totalLeads == 0
                    ? () => _showJobLog(state, job)
                    : () => _openResults(state, job),
                child: Text(job.totalLeads == 0 ? 'فتح' : 'فتح النتائج'),
              ),
              if (job.totalLeads > 0)
                TextButton(
                  onPressed: () => _exportJob(state, job),
                  child: const Text('تصدير CSV'),
                ),
              TextButton(
                onPressed: () => _confirmDelete(state, job),
                child: const Text('حذف', style: TextStyle(color: Colors.red)),
              ),
            ]),
          ],
        ),
      ),
    );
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
              hintText: 'مثال: عيادات أسنان، بيونير',
              helperText:
                  'يمكنك كتابة أكثر من كلمة مفصولة بفاصلة (،) — كل كلمة تُبحث على حدة وتُدمج النتائج',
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
          // بطاقات المهام غير المكتملة (بند 4) — الجارية أولاً ثم الأحدث.
          if (state.incompleteJobs.isNotEmpty) ...[
            const SizedBox(height: 4),
            const Text('المهام',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            for (final job in state.incompleteJobs) _jobCard(state, job),
          ],
          if (state.savedResultsJobs.isNotEmpty) ...[
            const SizedBox(height: 4),
            const Text('النتائج المحفوظة',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            for (final job in state.savedResultsJobs) _savedCard(state, job),
          ],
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
                  // M7/الخطأ 2: إصلاح المهام القديمة — يُعيد النواقص لجمع التفاصيل.
                  if (!state.running && state.leads.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await state.repairIncompleteDetails();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content:
                                  Text('أُعيدت النواقص لجمع التفاصيل — استأنف المهمة')),
                        );
                      },
                      icon: const Icon(Icons.build),
                      label: const Text('أكمل النواقص'),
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
                  // R4c: التصدير الشامل لكل المهام (CSV/JSON/Excel).
                  if (!state.running && state.savedResultsJobs.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => showExportAllJobsSheet(context, state),
                      icon: const Icon(Icons.archive_outlined),
                      label: const Text('تصدير شامل (كل المهام)'),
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


/// مؤقت واحد مشترك يحدّث كل العدادات التنازلي (بند 2.3: لا مؤقت لكل بطاقة).
class _Tick {
  static Timer? _timer;
  static final List<VoidCallback> _listeners = <VoidCallback>[];

  static void attach(VoidCallback fn) {
    _listeners.add(fn);
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      for (final f in List<VoidCallback>.of(_listeners)) {
        f();
      }
    });
  }

  static void detach(VoidCallback fn) {
    _listeners.remove(fn);
    if (_listeners.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }
}

/// عدّاد تنازلي لجاهزية الاستئناف (بند 2.2) — الصيغة mm:ss أو h:mm:ss.
class _CountdownText extends StatefulWidget {
  const _CountdownText({required this.target});

  final DateTime target;

  @override
  State<_CountdownText> createState() => _CountdownTextState();
}

class _CountdownTextState extends State<_CountdownText> {
  late final VoidCallback _onTick;

  @override
  void initState() {
    super.initState();
    _onTick = () {
      if (mounted) setState(() {});
    };
    _Tick.attach(_onTick);
  }

  @override
  void dispose() {
    _Tick.detach(_onTick);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.target.difference(DateTime.now());
    final s = left.isNegative ? 0 : left.inSeconds;
    final hh = s ~/ 3600;
    final mm = ((s % 3600) ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    final txt = hh > 0 ? hh.toString() + ':' + mm + ':' + ss : mm + ':' + ss;
    return Text('⏳ ' + txt,
        style: const TextStyle(
            fontWeight: FontWeight.bold, color: Colors.deepOrange));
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
    final d2 = d.isNegative ? Duration.zero : d;
    final h = d2.inHours, m = d2.inMinutes % 60, s = d2.inSeconds % 60;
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
                // بند العدّاد: لا يعرض السجل سطر "استراحة قصيرة" — العدّاد
                // بالبطاقة كافي. يظهر هذا السطر احتياطياً فقط عند غياب
                // البطاقات تماماً (لا تكرار مع العدّاد بالزاوية).
                if (waitEnd != null && state.incompleteJobs.isEmpty)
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
