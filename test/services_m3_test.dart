// M3 — اختبارات منطق المهام والمنقول: يُختبر من نفس الواجهة العامة
// (ScraperState) — لأن المنطق انتقل لملفات part مع بقاء الحالة كما هي.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:maps_lead_kit/models/job_meta.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('M3: createJob — يكتب ملف المهمة فوراً ويظهر بـincompleteJobs', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('m3_jobs');
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    expect(await s.createJob('مطعم', 'غزة', 1), isTrue);
    final jobsDir = Directory('${dir.path}/jobs');
    expect(jobsDir.existsSync(), isTrue);
    expect(jobsDir.listSync().whereType<File>(), isNotEmpty);
    expect(s.incompleteJobs.map((j) => j.query), contains('مطعم'));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });

  test('M3: openJob — يحمّل نتائج المهمة المحفوظة', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('m3_open');
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    final jobsDir = Directory('${dir.path}/jobs')..createSync(recursive: true);
    await ScraperState.writeJobFile(jobsDir, 'job_x', jsonEncode({
      'id': 'job_x',
      'query': 'q',
      'city': 'c',
      'grid': 1,
      'phase': 'done',
      'index': 1,
      'leads': [Lead(title: 'شركة', placeId: 'p1').toJson()],
    }));
    s.jobs.add(JobMeta(id: 'job_x', query: 'q', city: 'c', phase: 'done'));
    expect(await s.openJob('job_x'), isTrue);
    expect(s.leads.length, 1);
    expect(s.leads.first.title, 'شركة');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });

  test('M3: quotaResumeAt — بلا أوقات = epoch + ساعة (لا انتظار)', () {
    expect(ScraperState().quotaResumeAt,
        DateTime.fromMillisecondsSinceEpoch(60 * 60 * 1000));
  });

  test('M3: estimateNow — null قبل وجود شركات ثم low ≤ high', () {
    final s = ScraperState();
    expect(s.estimateNow, isNull);
    s.leads.add(Lead(title: 'a', mapsUrl: 'https://www.google.com/maps/place/x'));
    final e = s.estimateNow;
    expect(e, isNotNull);
    expect(e!.low <= e.high, isTrue);
  });
}
