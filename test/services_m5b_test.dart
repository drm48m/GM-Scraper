// M5b — اختبارات الوحدات المستقلة (تُنشأ وتُختبر مباشرة) + الحالات المحكمة.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:maps_lead_kit/models/job_phase.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('JobPhase — الحالات المحكمة', () {
    test('wire يحفظ النصوص القديمة كما هي (توافق البيانات)', () {
      expect(JobPhase.parse('search').wire, 'search');
      expect(JobPhase.parse('enrich').wire, 'enrich');
      expect(JobPhase.parse('scan').wire, 'scan');
      expect(JobPhase.parse('done').wire, 'done');
    });

    test('قيمة غير معروفة تبقى كما هي', () {
      final p = JobPhase.parse('قديم');
      expect(p, isA<JobPhaseCustom>());
      expect(p.wire, 'قديم');
      expect(p.isDone, isFalse);
    });

    test('isDone يفرّق بين المنتهية وغيرها', () {
      expect(JobPhase.parse('done').isDone, isTrue);
      expect(JobPhase.parse('scan').isDone, isFalse);
    });
  });

  group('JobManager — الوحدة المستقلة', () {
    test('تُنشأ وتُختبر مباشرة على الحالة', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('m5b_job');
      final s = ScraperState()..debugDocsDir = dir;
      addTearDown(() => s.dispose());
      final mgr = JobManager(s);
      expect(await mgr.createJob('q', 'c', 1), isTrue);
      expect(s.jobs.length, 1);
      expect(mgr.incompleteJobs.map((j) => j.id), contains(s.activeJobId));
      await mgr.deleteJob(s.activeJobId);
      expect(s.jobs, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await dir.delete(recursive: true);
    });
  });

  group('QuotaTracker — الوحدة المستقلة', () {
    test('تقدير الوحدة يعكس الحالة', () {
      final s = ScraperState();
      addTearDown(() => s.dispose());
      final q = QuotaTracker(s);
      expect(q.estimateNow, isNull);
      s.leads.add(Lead(title: 'a', mapsUrl: 'https://www.google.com/maps/place/x'));
      expect(q.estimateNow, isNotNull);
      expect(q.quotaResumeAt, DateTime.fromMillisecondsSinceEpoch(60 * 60 * 1000));
    });
  });
}
