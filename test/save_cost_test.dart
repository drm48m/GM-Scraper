// M6/F-01 — اختبارات تحسين الحفظ: ترميز مطابق + توقيع التغيير + تخطي الكتابة
// الفارغة مع بقاء الاستعادة كاملة.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('M6: encodeSnapshot مطابق لـjsonEncode حرفياً (توافق الصيغة)', () async {
    final payload = {
      'id': 'x',
      'leads': [Lead(title: 'a', phone: '1').toJson()],
    };
    expect(await JobManager.encodeSnapshot(payload), jsonEncode(payload));
  });

  test('M6: saveSignature يتغيّر مع أي تغيير بحقول الشركة', () {
    final a = [Lead(title: 'a', phone: '111')];
    final s1 = JobManager.saveSignature(a, 'search', 1);
    expect(JobManager.saveSignature(a, 'search', 1), s1); // ثابت بلا تغيير
    a.first.phone = '222';
    expect(JobManager.saveSignature(a, 'search', 1), isNot(s1));
    expect(JobManager.saveSignature(a, 'scan', 1), isNot(s1)); // المرحلة تُحسب
  });

  test('M6: لا كتابة عند عدم التغيير — والاستعادة تعمل كاملة', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('m6_save');
    final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
    await s.createJob('q', 'c', 1); // حفظ كامل
    await s.debugSaveThrottled('search', 0); // بلا تغيير → يتخطى
    expect(s.jobManager.debugSkippedSaves, 1);
    await s.debugSaveThrottled('search', 0); // مرة ثانية → يتخطى أيضاً
    expect(s.jobManager.debugSkippedSaves, 2);
    s.leads.add(Lead(title: 'جديد', placeId: 'p1', detailsDone: true));
    await s.debugSaveThrottled('search', 0); // تغيّر → يحفظ فعلاً
    expect(s.jobManager.debugSkippedSaves, 2);
    // الاستعادة: مهمة مفتوحة من الملف = نفس البيانات (شرط غير قابل للتفاوض).
    final s2 = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s2.dispose());
    await s2.openJob(s.activeJobId);
    expect(s2.leads.length, 1);
    expect(s2.leads.first.title, 'جديد');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await dir.delete(recursive: true);
  });
}
