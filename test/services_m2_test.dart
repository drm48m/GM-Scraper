// M2 — اختبارات الخدمات المستخرجة: CacheRepository + JobRepository.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/cache_repository.dart';
import 'package:maps_lead_kit/state/job_repository.dart';

void main() {
  test('M2: writeJobFile — كتابة ذرية (tmp يُنشأ ثم يُعاد تسميته)', () async {
    final dir = await Directory.systemTemp.createTemp('m2_jobs');
    await JobRepository.writeJobFile(dir, 'a', '{"id":"a"}');
    expect(await File('${dir.path}/a.json').readAsString(), '{"id":"a"}');
    expect(await File('${dir.path}/a.json.tmp').exists(), isFalse);
    await dir.delete(recursive: true);
  });

  test('M2: docsDir — يحترم debugDocsDir الممرَّر', () async {
    final dir = await Directory.systemTemp.createTemp('m2_docs');
    final got = await JobRepository().docsDir(debugDocsDir: dir);
    expect(got.path, dir.path);
    await dir.delete(recursive: true);
  });

  test('M2: jobsDir — ينشئ مجلد jobs داخله', () async {
    final dir = await Directory.systemTemp.createTemp('m2_docs2');
    final got = await JobRepository().jobsDir(debugDocsDir: dir);
    expect(got.path, dir.path + '/jobs');
    expect(await got.exists(), isTrue);
    await dir.delete(recursive: true);
  });

  test('M2: identityFor — المعرّف المحفوظ يُطبَّع ويُفضَّل', () {
    final repo = CacheRepository();
    expect(repo.identityFor(Lead(title: 'X', placeId: 'ABC')), 'abc');
    expect(
        repo.identityFor(Lead(
            title: 'X',
            placeId:
                'https://www.google.com/maps/place/X/data=!4m2!3m1!1s0x151d1b:0xabc123')),
        '0x151d1b:0xabc123');
    expect(
        repo.identityFor(Lead(
            title: 'X',
            placeId: '',
            mapsUrl:
                'https://www.google.com/maps/place/X/data=!4m2!3m1!1s0x151d1b:0xabc123')),
        '0x151d1b:0xabc123');
  });

  test('M2: applyCache — يستعيد البيانات المحفوظة ولا يمسح المعرفة', () {
    final repo = CacheRepository();
    repo.put(Lead(title: 'X', placeId: 'p1', detailsDone: true, phone: '123'));
    expect(repo.size, 1);
    final target = Lead(title: 'Y', placeId: 'p1');
    expect(repo.applyCache(target), isTrue);
    expect(target.phone, '123');
    expect(repo.applyCache(Lead(placeId: 'zzz')), isFalse);
  });
}
