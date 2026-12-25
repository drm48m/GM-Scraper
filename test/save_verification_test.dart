// تحقق الأداء وسلامة البيانات لنظام الحفظ (M6/F-01) — ملف تحقق فقط:
// لا يغيّر أي كود مصدر. القياسات تُطبع كـworkflow commands لتظهر بتعليقات CI.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void note(String msg) => print('::notice title=verify::$msg');

Lead makeLead(int i) => Lead(
      title: 'شركة رقم $i للتجارة والخدمات',
      phone: '+970591234${100 + i}',
      emails: 'info$i@company$i.com; sales$i@company$i.com',
      website: 'https://site$i.example-store.com',
      category: 'متجر',
      address: 'غزة - شارع الرشيد رقم $i',
      rating: '4.${i % 10}',
      reviewCount: '${100 + i}',
      placeId: 'plc_$i',
      mapsUrl: 'https://www.google.com/maps/place/x$i',
      detailsDone: true,
      fetchStatus: 'http',
    );

Map<String, dynamic> payloadOf(String phase, int index, List<Lead> leads) => {
      'id': 'job_bench',
      'query': 'مطاعم',
      'city': 'غزة',
      'grid': 2,
      'phase': phase,
      'index': index,
      'leads': leads.map((l) => l.toJson()).toList(),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('V1: قياس الأداء — نفس البيانات، القديم مقابل الجديد', () async {
    final leads = [for (var i = 0; i < 500; i++) makeLead(i)];
    final sw = Stopwatch();
    sw.start();
    final payload = payloadOf('search', 3, leads);
    sw.stop();
    final tBuild = sw.elapsedMicroseconds / 1000.0;
    sw.reset();
    sw.start();
    final oldEncoded = jsonEncode(payload);
    sw.stop();
    final tEncodeSync = sw.elapsedMicroseconds / 1000.0;
    sw.reset();
    sw.start();
    final newCold = await JobManager.encodeSnapshot(payload);
    sw.stop();
    final tComputeCold = sw.elapsedMicroseconds / 1000.0;
    sw.reset();
    sw.start();
    final newWarm = await JobManager.encodeSnapshot(payload);
    sw.stop();
    final tComputeWarm = sw.elapsedMicroseconds / 1000.0;
    sw.reset();
    sw.start();
    final sig = JobManager.saveSignature(leads, 'search', 3);
    sw.stop();
    final tSig = sw.elapsedMicroseconds / 1000.0;
    expect(newCold, oldEncoded);
    expect(newWarm, oldEncoded);
    expect(JobManager.saveSignature(leads, 'search', 3), sig);
    note('PERF leads=500 bytes=${oldEncoded.length}');
    note('PERF build_payload_ms=' + tBuild.toStringAsFixed(2));
    note('PERF encode_OLD_main_isolate_ms=' + tEncodeSync.toStringAsFixed(2) + ' (كان يحجب الإطار)');
    note('PERF encode_NEW_compute_cold_ms=' + tComputeCold.toStringAsFixed(2));
    note('PERF encode_NEW_compute_warm_ms=' + tComputeWarm.toStringAsFixed(2));
    note('PERF save_signature_ms=' + tSig.toStringAsFixed(2) + ' (المسار المتخطّي)');
    note('PERF memory_rss_mb=' + (ProcessInfo.currentRss / 1048576).toStringAsFixed(1));
  });

  test('V2: القديم مقابل الجديد — مسار الحفظ الكامل على 500 شركة', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('v_save');
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    final sw = Stopwatch();
    final jobsDir = Directory('${dir.path}/jobs')..createSync(recursive: true);
    // السيناريو (أ): 5 حفظات بلا أي تغيير — المتوقع: كتابة واحدة + 4 تخطيات
    s.leads.addAll([for (var i = 0; i < 500; i++) makeLead(i)]);
    await s.debugSaveThrottled('search', 0);
    final skippedBefore = s.jobManager.debugSkippedSaves;
    sw.start();
    for (var i = 0; i < 4; i++) {
      await s.debugSaveThrottled('search', 0); // بلا تغيير
    }
    sw.stop();
    final tSkipPath = sw.elapsedMicroseconds / 1000.0;
    final skipped = s.jobManager.debugSkippedSaves - skippedBefore;
    // السيناريو (ب): تغيّر كل مرة (فهرس مختلف) — يقاس مقابل القديم
    sw.reset();
    sw.start();
    for (var i = 0; i < 5; i++) {
      await s.debugSaveThrottled('search', 100 + i);
    }
    sw.stop();
    final tNewChanged = sw.elapsedMicroseconds / 1000.0;
    // القديم (محاكاة): ترميز + كتابة كاملة في كل مرة
    sw.reset();
    sw.start();
    for (var i = 0; i < 5; i++) {
      final p = payloadOf('search', i, s.leads);
      final enc = jsonEncode(p);
      await File('${jobsDir.path}/old_sim.json').writeAsString(enc, flush: true);
    }
    sw.stop();
    final tOld = sw.elapsedMicroseconds / 1000.0;
    note('PERF skip_path_4x_no_change_ms=' + tSkipPath.toStringAsFixed(2));
    note('PERF skipped_writes=$skipped من 4 (الكتابة تتم مرة واحدة فقط)');
    note('PERF save_5x_OLD_full_ms=' + tOld.toStringAsFixed(2));
    note('PERF save_5x_NEW_changed_ms=' + tNewChanged.toStringAsFixed(2));
    expect(skipped, 4); // التخطي حقيقي: 4 من 4 بلا تغيير
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });
  test('V3: الاستعادة الكاملة بعد الإغلاق — 500 شركة بلا فقدان', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('v_restore');
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    expect(await s.createJob('q', 'c', 1), isTrue); // تنشئ المهمة وتُفرّغ القائمة
    s.leads.addAll([for (var i = 0; i < 500; i++) makeLead(i)]);
    await s.debugSaveThrottled('scan', 12);
    final savedId = s.activeJobId;
    final s2 = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s2.dispose());
    await s2.openJob(savedId);
    expect(s2.leads.length, 500);
    expect(s2.leads.first.title, s.leads.first.title);
    expect(s2.leads.last.emails, s.leads.last.emails);
    expect(s2.jobPhase, 'scan');
    expect(s2.jobIndex, 12);
    note('RESTORE leads=${s2.leads.length} phase=${s2.jobPhase} ok');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });

  test('V4: التعافي من كتابة مقطوعة/ملف تالف — لا فقدان ولا انهيار', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('v_crash');
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    s.leads.add(makeLead(1));
    expect(await s.createJob('q', 'c', 1), isTrue);
    final id = s.activeJobId;
    final jobsDir = Directory('${dir.path}/jobs');
    final main = File('${jobsDir.path}/$id.json');
    final good = await main.readAsString();
    await File('${jobsDir.path}/$id.json.tmp').writeAsString('{"broken');
    expect(await main.readAsString(), good);
    await File('${jobsDir.path}/corrupt_1.json').writeAsString('{not json');
    final s2 = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s2.dispose());
    await s2.init();
    expect(s2.jobs.any((j) => j.id == id), isTrue);
    expect(s2.jobs.any((j) => j.id == 'corrupt_1'), isFalse);
    note('CRASH_RECOVERY main_intact=true corrupt_skipped=true');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });

  test('V5: التوافق — compute لا يغيّر بايتاً واحداً (بيانات عربية/رموز)', () async {
    final payload = {
      'q': 'مطعم بيت الشاورما — تجربة 🍕',
      'n': 1234567890123,
      'd': 12.345,
      'b': true,
      'nil': null,
      'list': ['أ', 'ب', {'x': 'نص خاص'}],
    };
    expect(await JobManager.encodeSnapshot(payload), jsonEncode(payload));
    expect(jsonDecode(await JobManager.encodeSnapshot(payload)), payload);
    final round = Lead.fromJson(makeLead(7).toJson());
    expect(round.title, makeLead(7).title);
    expect(round.emails, makeLead(7).emails);
    expect(round.detailsDone, isTrue);
    note('COMPAT byte_identical=true schema_roundtrip=true');
  });
}
