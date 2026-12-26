// الدفعة 2 (الترابط والاستئناف) — اختبارات: حفظ مركزي/مناطق فاشلة + .bak + التوافق.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('M7/7+5: مركز المدينة والمناطق الفاشلة يُحفظان ويعودان بالاستئناف', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('m7_resume');
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    expect(await s.createJob('q', 'c', 2), isTrue);
    s.cityCenter = '31.5,34.4';
    s.failedAreas = [3, 7];
    s.leads.add(Lead(title: 'a', placeId: 'p1'));
    await s.debugSaveThrottled('search', 2);
    final id = s.activeJobId;
    final s2 = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s2.dispose());
    await s2.openJob(id);
    expect(s2.cityCenter, '31.5,34.4'); // الاستئناف لن يفقد الشبكة
    expect(s2.failedAreas, [3, 7]); // المناطق الفاشلة محفوظة
    expect(s2.leads.length, 1);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });

  test('M7/16: ملف مهمة تالف يُحفظ .bak ولا يختفي بصمت', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('m7_bak');
    final jobsDir = Directory('${dir.path}/jobs')..createSync(recursive: true);
    await File('${jobsDir.path}/bad_1.json').writeAsString('{not json');
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    await s.init();
    expect(await File('${jobsDir.path}/bad_1.json.bak').exists(), isTrue);
    expect(s.jobs.any((j) => j.id == 'bad_1'), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });

  test('M7: صيغة ملف المهمة تتوافق قديماً وجديداً', () async {
    // ملف قديم بلا الحقول الجديدة — يُقرأ بلا خطأ والحقول الافتراضية سليمة.
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('m7_compat');
    final jobsDir = Directory('${dir.path}/jobs')..createSync(recursive: true);
    await File('${jobsDir.path}/old_1.json').writeAsString(jsonEncode({
      'id': 'old_1',
      'query': 'q',
      'city': 'c',
      'grid': 1,
      'phase': 'done',
      'index': 0,
      'leads': [Lead(title: 'قديم', placeId: 'o1').toJson()],
    }));
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    await s.openJob('old_1');
    expect(s.leads.length, 1);
    expect(s.cityCenter, ''); // افتراضي سليم
    expect(s.failedAreas, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });
}
