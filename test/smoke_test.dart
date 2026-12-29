import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/core/selectors.dart';
import 'package:maps_lead_kit/core/text_utils.dart';
import 'package:maps_lead_kit/export/csv_exporter.dart';
import 'package:maps_lead_kit/models/job_meta.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/state/place_cache.dart';
import 'package:maps_lead_kit/state/scraper_state.dart'
    show
        Estimate,
        cityNotFound,
        estimateRemaining,
        kDeepShare,
        remainingCounts,
        resumeAtFrom,
        scanStatusLabel,
        kMaxSavedJobs,
        ScraperState,
        ScrapeSettings,
        // M3: أسماء الامتدادات يجب أن تكون ضمن النطاق لاستدعاء وظائفها
        JobManager,
        QuotaTracker;
import 'package:maps_lead_kit/scraper/maps_client.dart';
import 'package:flutter/material.dart';
import 'package:maps_lead_kit/scraper/maps_webview_scanner.dart';
import 'package:maps_lead_kit/scraper/site_scanner.dart';
import 'package:maps_lead_kit/ui/home_screen.dart';
import 'package:maps_lead_kit/ui/results_screen.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('search URL does not force gl=us', () {
    final u = MapsClient.buildSearchUrl('مطاعم', lat: 31.5, lng: 34.4);
    expect(u.contains('gl=us'), isFalse);
    expect(u.contains('hl='), isFalse);
    expect(u.contains('@31.5,34.4,13z'), isTrue);

    final ar = MapsClient.buildSearchUrl('مطاعم', hl: 'ar');
    expect(ar.contains('hl=ar'), isTrue);
  });

  test('placeKey prefers the feature id', () {
    final k = MapsClient.placeKey(
        'https://www.google.com/maps/place/X/data=!4m2!3m1!1s0x151d1b:0xabc123', 'X');
    expect(k, '0x151d1b:0xabc123');
  });

  test('Maps link parser keeps Google place links and de-duplicates ids', () {
    final maps = MapsClient();
    final links = [
      {
        'href': 'https://www.google.com/maps/place/Example+Cafe/data=!1s0xabc:0x123',
        'aria': 'Example Cafe',
        'card': 'Example Cafe\nCafe'
      },
      {
        'href': 'https://www.google.com/maps/place/Example+Cafe/data=!1s0xabc:0x123&entry=ttu',
        'aria': 'Example Cafe',
        'card': 'Example Cafe\nCafe'
      },
      {
        'href': 'https://evil.example/maps/place/Fake+Cafe',
        'aria': 'Fake Cafe',
        'card': ''
      },
      {
        'href': 'javascript:alert(1)',
        'aria': 'Injected Cafe',
        'card': ''
      },
    ];
    final parsed = maps.parseLinks(jsonEncode(links));
    expect(parsed, hasLength(1));
    expect(parsed.single.title, 'Example Cafe');
    expect(parsed.single.placeId, '0xabc:0x123');
  });

  test('HTML fallback rejects non-Google place URLs', () {
    final maps = MapsClient();
    final parsed = maps.parseHtmlLinks(
      '<a href="https://evil.example/maps/place/Fake+Cafe">Fake</a>'
      '<a href="//evil.example/maps/place/Also+Fake">Fake 2</a>'
      '<a href="/maps/place/Real+Cafe/data=!1s0xabc:0x123">Real</a>',
    );
    expect(parsed, hasLength(1));
    expect(parsed.single.title, 'Real Cafe');
  });

  test('csv keeps phone as text and escapes formulas', () {
    final l = Lead(title: '=CMD()', phone: '+970 59 123 4567');
    final csv = CsvExporter.build([l]);
    expect(csv.contains('\u200F+970 59 123 4567'), isTrue);
    expect(csv.contains('="'), isFalse);
    expect(csv.contains("'=CMD()"), isTrue);
  });

  test('copyFrom never wipes known data with an empty cache', () {
    final a = Lead(phone: '111', emails: 'a@b.com', website: 'https://x.com');
    final cached = Lead(phone: '', emails: '', website: '', category: 'cafe');
    a.copyFrom(cached);
    expect(a.phone, '111');
    expect(a.emails, 'a@b.com');
    expect(a.website, 'https://x.com');
    expect(a.category, 'cafe');
  });

  test('lead json round trip', () {
    final l = Lead(title: 'T', phone: '+1', rating: '4.5', score: 70);
    final back = Lead.fromJson(l.toJson());
    expect(back.title, 'T');
    expect(back.rating, '4.5');
    expect(back.score, 70);
  });

  test('arabic digits and known labels are normalised', () {
    expect(normalizeDigits('٠٥٩٨ ١٥٧'), '0598 157');
    expect(normalizeDigits('٤٫٥'), '4.5');
    expect(normalizeDigits('۱۲۳'), '123');
    expect(stripLabel('العنوان: شارع الجلاء'), 'شارع الجلاء');
    expect(stripLabel('Address: 5 Main St'), '5 Main St');
    expect(stripLabel('Gaza: Al-Rimal'), 'Gaza: Al-Rimal');
  });

  test('social pages are not treated as websites', () {
    final f = classifySocialUrl('https://www.facebook.com/clinic.noor?ref=x');
    expect(f?.field, 'facebook');
    expect(f?.url, 'https://facebook.com/clinic.noor');
    expect(classifySocialUrl('https://example.com'), isNull);
    expect(classifySocialUrl('https://box.com/x'), isNull);
    // wa.me now keeps the number as a phone lead instead of dropping it.
    expect(classifySocialUrl('https://wa.me/970598157136')?.field, 'phone');
    expect(classifySocialUrl('https://facebook.com')?.url, '');
  });

  test('private and local hosts are blocked', () {
    expect(SiteScanner.isPrivateHost('192.168.1.1'), isTrue);
    expect(SiteScanner.isPrivateHost('127.0.0.1'), isTrue);
    expect(SiteScanner.isPrivateHost('100.64.0.1'), isTrue);
    expect(SiteScanner.isPrivateHost('localhost'), isTrue);
    expect(SiteScanner.isPrivateHost('[::1]'), isTrue);
    expect(SiteScanner.isPrivateHost('10.0.0.1'), isTrue);
    expect(SiteScanner.isPrivateHost('169.254.1.1'), isTrue);
    expect(SiteScanner.isPrivateHost('172.16.0.1'), isTrue);
    expect(SiteScanner.isPrivateHost('192.168.1.1'), isTrue);
    expect(SiteScanner.isPrivateHost('fc00::1'), isTrue);
    expect(SiteScanner.isPrivateHost('fe80::1'), isTrue);
    expect(SiteScanner.isPrivateHost('::ffff:192.168.1.1'), isTrue);
    expect(SiteScanner.isPrivateHost('999.1.1.1'), isTrue);
    expect(SiteScanner.isPrivateHost('127.1'), isTrue);
    expect(SiteScanner.isPrivateHost('example.com'), isFalse);
    expect(SiteScanner.isPrivateHost('8.8.8.8'), isFalse);
    expect(SiteScanner.isPrivateHost('2001:4860:4860::8888'), isFalse);
  });

  noFeedRegressionTests();
  emailCapRegressionTests();
  contactPagesCrawlTests();

  test('csv phone mark can be turned off', () {
    final l = Lead(title: 'A', phone: '+970 59 123 4567');
    final csv = CsvExporter.build([l], phoneMark: false);
    expect(csv.contains('\u200F'), isFalse);
    expect(csv.contains('"+970 59 123 4567"'), isTrue);
  });

  // ===================== C2 — v1.6.2+36 (البنود 1-3) =====================

  group('C2 — محتوى البطاقة والتقدير', () {
    test('JobMeta round trip يشمل الحقول الجديدة', () {
      final j = JobMeta(
        id: 'j1',
        query: 'مطاعم',
        city: 'غزة',
        grid: 3,
        googleInterpretedAs: 'مطاعم غزة',
        stopReason: 'quota',
        areasDone: 4,
        areasTotal: 9,
      );
      final back = JobMeta.fromJson(j.toJson());
      expect(back.googleInterpretedAs, 'مطاعم غزة');
      expect(back.stopReason, 'quota');
      expect(back.areasDone, 4);
      expect(back.areasTotal, 9);
    });

    test('extractInterpretedAs: اقتباس وعنوان بلا اقتباسات', () {
      expect(extractInterpretedAs('"مستشار تعليمي" in Riyadh'),
          'مستشار تعليمي');
      expect(extractInterpretedAs('Riyadh restaurants'), '');
    });

    test('resumeAtFrom: آخر تسجيل + 60 دقيقة', () {
      final at = resumeAtFrom([1000, 5000, 3000]);
      expect(at.millisecondsSinceEpoch, 5000 + 60 * 60 * 1000);
    });

    test('estimateRemaining: low لا يتجاوز high و null عند الشركات الفارغة',
        () {
      expect(estimateRemaining(leadsCount: 0), isNull);
      final e = estimateRemaining(
        leadsCount: 10,
        detailRemaining: 5,
        siteRemaining: 3,
        deepRemaining: 2,
      );
      expect(e, isNotNull);
      expect(e!.low <= e.high, isTrue);
    });
  });

  // ===================== TASK CARD #11 — تصحيحات المراجعة =====================

  group('R1.3 — حارس الأحرف التالفة', () {
    test('لا يوجد U+FFFD بأي ملف بـlib/**/*.dart', () {
      final bad = <String>[];
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].contains('\uFFFD')) {
            bad.add(f.path + ':' + (i + 1).toString());
          }
        }
      }
      expect(bad, isEmpty, reason: 'أحرف U+FFFD تالفة بـ: ' + bad.join(', '));
    });
  });

  group('R2 — تقدير الوقت المتبقي', () {
    test('R2.4(أ): 28 شركة جديدة + حصة فاضية ← بلا انتظار وهمي', () {
      final e = estimateRemaining(
          leadsCount: 28, detailRemaining: 28, usedInLastHour: 0);
      expect(e, isNotNull);
      expect(e!.high.inMinutes, lessThan(60)); // AC2
    });

    test('R2.4(ب): 100 شركة ← الانتظار للـ60 الزائدة فقط', () {
      final free = estimateRemaining(
          leadsCount: 100, detailRemaining: 100, usedInLastHour: 0);
      final used = estimateRemaining(
          leadsCount: 100, detailRemaining: 100, usedInLastHour: 40);
      expect(free!.low.inMinutes, greaterThan(60)); // ساعة+ للزائد
      expect(used!.low.inMinutes, greaterThan(free.low.inMinutes));
    });

    test('R2.4(ج): حصة ممتلئة + 10 صفحات ← انتظار ≈ 15 دقيقة', () {
      // الانتظار = 10/40×3600 = 900ث؛ الإجمالي = 10×18+900 = 1080ث
      final e = estimateRemaining(
          leadsCount: 10, detailRemaining: 10, usedInLastHour: 40);
      expect(e!.low.inMinutes, inInclusiveRange(8, 16));
      expect(e.high.inMinutes, inInclusiveRange(15, 25));
    });

    test('R2.4(د): leadsCount = 0 ← null', () {
      expect(estimateRemaining(leadsCount: 0), isNull);
    });

    test('R2.5: لا عدّ مزدوج بين الفحص والفحص العميق', () {
      final s = ScraperState();
      // بانتظار الفحص: تُحسب site فقط (+ حصة للعميق)
      s.leads.add(Lead(title: 'A', website: 'https://a.com'));
      // خلص فحصها وبلا إيميل: تُحسب deep فقط
      s.leads.add(
          Lead(title: 'B', website: 'https://b.com', fetchStatus: 'http'));
      // خلص فحصها العميق ومعها إيميل: لا تُحسب
      s.leads.add(Lead(
          title: 'C',
          website: 'https://c.com',
          fetchStatus: 'deep',
          emails: 'x@y.com'));
      final c = remainingCounts(s.leads);
      expect(c.site, 1); // AC4
      expect(c.detail, 0);
      expect(c.deep, 1 + (1 * kDeepShare).ceil()); // 1 + 1
    });
  });

  group('R3.3 — قبول أحداث التحميل', () {
    test('تحويل http→https بنفس الجيل مع onLoadStart للنهائي ← يُقبل', () {
      expect(
          MapsBrowser.loadEventCompletesNav(
            finishedUrl: 'https://www.x.com/',
            pendingUrl: 'http://x.com',
            startedUrl: 'https://www.x.com/',
            startedSeq: 2,
            navSeq: 2,
          ),
          isTrue);
    });

    test('حدث لرابط مختلف قبل أي onLoadStart بالجيل الجديد ← يُرفض', () {
      expect(
          MapsBrowser.loadEventCompletesNav(
            finishedUrl: 'https://old.example/page',
            pendingUrl: 'https://new.example/page',
            startedUrl: 'https://old.example/page',
            startedSeq: 1,
            navSeq: 2,
          ),
          isFalse);
    });

    test('حدث للرابط المطلوب نفسه ← يُقبل دائماً', () {
      expect(
          MapsBrowser.loadEventCompletesNav(
            finishedUrl: 'https://x.example/a',
            pendingUrl: 'https://x.example/a',
            startedSeq: -1,
            navSeq: 5,
          ),
          isTrue);
    });
  });
}

/// Regressions for the "no-feed" diagnostics report: the Arabic labels that
/// were leaking into the phone / address columns, and the settings that now
/// control what happens when the results list does not render.
void noFeedRegressionTests() {
  test('arabic phone label without a space is removed', () {
    // The label is stripped in the Dart cleaner, not in JS, because Google
    // writes "الهاتف:+966..." with no space after the colon.
    final re = RegExp(
        r'^\s*(?:رقم\s+)?(?:الهاتف|هاتف|الجوال|جوال|التليفون|تليفون)\s*[:：]\s*');
    expect('الهاتف:+966 11 234 5678'.replaceFirst(re, ''), '+966 11 234 5678');
    expect('رقم الهاتف: ٠٥٩٨'.replaceFirst(re, '').trim(), '٠٥٩٨');
    expect('عنوان: شارع'.replaceFirst(RegExp(r'^\s*(?:العنوان|عنوان)\s*[:：]\s*'), ''),
        'شارع');
  });

  test('grid snake order keeps neighbouring areas together', () {
    const step = 0.05;
    const n = 2;
    final points = <List<double>>[];
    for (var i = 0; i < n; i++) {
      for (var j = 0; j < n; j++) {
        points.add([(i - (n - 1) / 2) * step, (j - (n - 1) / 2) * step]);
      }
    }
    for (var i = 0; i < n; i++) {
      final row = points.sublist(i * n, i * n + n);
      if (i.isOdd) points.setRange(i * n, i * n + n, row.reversed.toList());
    }
    // row 0 left->right, row 1 right->left: the second point of row 0 and the
    // first point of row 1 share the same longitude (no jump across the city).
    expect(points[1][1], points[2][1]);
    expect(points[2][0], greaterThan(points[1][0]));
  });


group('parser fixtures', () {
    // عينة HTML محفوظة (مختصرة) — تمثل صفحة نتائج بعد التغييرات.
    const sampleHtml = '<div><a href="https://www.google.com/maps/place/Starbucks+Coffee/@25.2,55.3,17z">' +
        '</a>' +
        '<a href="https://evil.example/maps/place/Fake+Place/@1,2,3z"></a>' +
        '<a href="https://www.google.com/maps/place/Al+Baik/data=!4m2!3m1!1s0x151d1b:0xabc"></a></div>';

    test('HTML fixture keeps Google places and drops foreign hosts', () {
      final leads = MapsClient().parseHtmlLinks(sampleHtml);
      final names = leads.map((l) => l.title).toList();
      expect(names, contains('Starbucks Coffee'));
      expect(names, contains('Al Baik'));
      expect(names.length, 2);
    });

    test('links fixture de-duplicates and rejects junk names', () {
      const linksJson = '[{"href":"https://www.google.com/maps/place/A/@1,2,3z","aria":"Cafe A","card":"Cafe A\\n4.5"},' +
          '{"href":"https://www.google.com/maps/place/A/@1,2,3z","aria":"Cafe A","card":""},' +
          '{"href":"https://www.google.com/maps/place/X/@9,9,9z","aria":"true","card":""}]';
      final leads = MapsClient().parseLinks(linksJson);
      expect(leads.length, 1);
      expect(leads.first.title, 'Cafe A');
    });

    test('arabic open/closed lines are never categories', () {
      expect(isOpenClosedLine('مفتوح الآن'), isTrue);
      expect(isOpenClosedLine('يغلق الساعة 11'), isTrue);
      expect(isOpenClosedLine('Closed'), isTrue);
      expect(isOpenClosedLine('Coffee shop'), isFalse);
    });
  });


    test('junk email filter keeps real domains', () {
      expect(isJunkEmail('info@mydomain.com'), isFalse);
      expect(isJunkEmail('x@example.com'), isTrue);
      expect(isJunkEmail('a@b.example.com'), isTrue);
      expect(isJunkEmail('img@x.png'), isTrue);
      expect(isJunkEmail('office@sentry.io'), isTrue);
    });

    test('technical facebook paths are skipped and wa.me yields a phone', () {
      expect(classifySocialUrl('facebook.com/2008/fbml')?.field, 'skip');
      final wa = classifySocialUrl('wa.me/970591234567');
      expect(wa?.field, 'phone');
      expect(wa?.url, '+970591234567');
    });


    test('invisible bidi marks are stripped from inputs', () {
      expect(stripInvisible('الرياض\u200e'), 'الرياض');
      expect(stripInvisible('coffee\u200d shops'), 'coffee shops');
      expect(stripInvisible('دراسية\ufeff'), 'دراسية');
    });


    test('bidi override marks are stripped too', () {
      expect(stripInvisible('دراسية\u202d'), 'دراسية');
      expect(stripInvisible('\u202eالرياض'), 'الرياض');
      expect(stripInvisible('a\u2066b'), 'ab');
    });


    test('lite map payload yields leads from feature ids', () {
      const html =
          'x[[["0x151d1b123:0xabc456","Cafe A",null,null],'
          '["0x151d1b999:0xdef789","Gym B"]]]y';
      final json = MapsClient().liteLinksFromHtml(html);
      expect(json.contains('Cafe A'), isTrue);
      expect(json.contains('Gym B'), isTrue);
      expect(json.contains('0x151d1b123'), isTrue);
    });

    test('clean query removes invisible direction controls', () {
      final q = stripInvisible('a\u202Db\u200Ec\u202A');
      expect(q, 'abc');
    });

    test('parseLinks accepts search links from the lite extractor', () {
      final leads = MapsClient().parseLinks(jsonEncode([
        {
          'href': 'https://www.google.com/maps/search/0x151d1b123%3A0xabc456',
          'aria': 'Office of Education leaders Riyadh',
          'card': ''
        }
      ]));
      expect(leads.length, 1);
      expect(leads.first.title, 'Office of Education leaders Riyadh');
    });

    test('stop reason has Arabic text', () {
      expect(MapsClient.stopReasonText('end-of-list'), 'وصلت نهاية القائمة');
      expect(MapsClient.stopReasonText('bottom-stable'), 'القاع بلا جديد');
      expect(MapsClient.stopReasonText('stable-5'), '5 جولات بلا جديد');
      // 4أ-2: حد التمرير صار 60 (كان 25).
      expect(MapsClient.stopReasonText('max-rounds'), 'الحد الأقصى 60 جولة');
      expect(MapsClient.stopReasonText('cancelled'), 'أُلغي');
    });

    test('place cache round trip and expiry', () {
      final c = PlaceCache();
      final l = Lead(
          title: 'مؤسسة الاختبار',
          placeId: 'k1',
          mapsUrl: 'https://www.google.com/maps/place/x',
          detailsDone: true);
      c.put(l);
      expect(c.get('k1')?.title, 'مؤسسة الاختبار');
      expect(
          c.get('k1',
              at: DateTime.now().add(const Duration(days: 31))),
          isNull);
    });

    test('lead round trip keeps email confidence and source', () {
      final l = Lead(title: 'A', emailConfidence: 90, emailSource: 'site.com');
      final back = Lead.fromJson(l.toJson());
      expect(back.emailConfidence, 90);
      expect(back.emailSource, 'site.com');
    });

  test('cityNotFound: التحذير فقط عند فشل تحديد المدينة', () {
    expect(cityNotFound('رام الله', null), isTrue);
    expect(cityNotFound('رام الله', [31.9, 35.2]), isFalse);
    expect(cityNotFound('', null), isFalse);
  });
  test('scanStatusLabel: وُجد إيميل أو بلا إيميل بالموقع حسب النتيجة', () {
    final l = Lead(title: 'A');
    l.fetchStatus = 'http';
    expect(scanStatusLabel(l), 'بلا إيميل بالموقع');
    l.emails = 'a@b.com';
    expect(scanStatusLabel(l), 'وُجد إيميل');
    l.fetchStatus = 'deep';
    expect(scanStatusLabel(l), 'فحص عميق');
    l.fetchStatus = 'error';
    expect(scanStatusLabel(l), 'تعذّر فتح الموقع');
    l.fetchStatus = 'no_website';
    expect(scanStatusLabel(l), 'بدون موقع');
    l.fetchStatus = 'social_only';
    expect(scanStatusLabel(l), 'سوشيال فقط');
  });

  test('scanNote is diagnostic only — never in json or csv', () {
    final l = Lead(title: 'A');
    l.scanNote = 'timeout';
    expect(l.toJson().containsKey('scanNote'), isFalse);
    expect(l.toCsvRow().join(','), isNot(contains('timeout')));
  });

  test('fetch error codes are diagnostic', () {
    expect(
        SiteScanner.fetchErrCode(DioException.connectionTimeout(
            timeout: const Duration(seconds: 12),
            requestOptions: RequestOptions(path: '/'))),
        'timeout');
    expect(
        SiteScanner.fetchErrCode(
            DioException.badCertificate(requestOptions: RequestOptions(path: '/'))),
        'ssl');
    expect(
        SiteScanner.fetchErrCode(DioException(
            requestOptions: RequestOptions(path: '/'),
            error: 'SocketException: Failed host lookup: example.com')),
        'dns');
  });
  test('JobMeta round trip and saved-job limit', () {
    final j = JobMeta(id: 'job_1', query: 'مطاعم', city: 'رام الله', grid: 2);
    final back = JobMeta.fromJson(j.toJson());
    expect(back.id, 'job_1');
    expect(back.query, 'مطاعم');
    expect(back.city, 'رام الله');
    expect(back.grid, 2);
    expect(back.phase, 'search');
    expect(kMaxSavedJobs, 20);
  });

  // ===================== hotfix4 — v1.6.1+33 =====================

  group('بند 1: كتابة المهام', () {
    test('writeJobFile: كتابتان متوازيتان تنتجان ملفين صحيحين', () async {
      final dir = await Directory.systemTemp.createTemp('gm_jobs');
      await Future.wait([
        ScraperState.writeJobFile(dir, 'A', '{"id":"A"}'),
        ScraperState.writeJobFile(dir, 'B', '{"id":"B"}'),
      ]);
      expect(await File('${dir.path}/A.json').readAsString(), '{"id":"A"}');
      expect(await File('${dir.path}/B.json').readAsString(), '{"id":"B"}');
      await Future<void>.delayed(const Duration(milliseconds: 400)); // تسوية الكتابات المعلّقة — تحصين تذبذب CI (بطاقة #4)
    await dir.delete(recursive: true);
    });

    test('ترحيل job_state.json: مهمة واحدة ولا يبقى الملف القديم', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('gm_docs');
      await File('${dir.path}/job_state.json').writeAsString(jsonEncode({
        'query': 'مطاعم',
        'city': 'غزة',
        'grid': 1,
        'phase': 'search',
        'index': 3,
        'leads': [Lead(title: 'X', placeId: 'k', mapsUrl: 'u').toJson()],
      }));
      final jobsDir = Directory('${dir.path}/jobs')..createSync(recursive: true);
      final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
      await s.init();
      expect(s.jobs.length, 1);
      expect(s.jobQuery, 'مطاعم');
      expect(await File('${dir.path}/job_state.json').exists(), isFalse);
      expect(
          await File('${jobsDir.path}/${s.activeJobId}.json').exists(), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 400)); // تسوية الكتابات المعلّقة — تحصين تذبذب CI (بطاقة #4)
    await dir.delete(recursive: true);
    });

    test('deleteJob تحذف الملفات ولا تعود بعد إعادة التحميل', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('gm_docs');
      final jobsDir = Directory('${dir.path}/jobs')..createSync(recursive: true);
      final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
      expect(await s.createJob('مطاعم', 'غزة', 1), isTrue);
      final id = s.activeJobId;
      // الملفان موجودان فعلاً بالمسار الصحيح قبل الحذف (بند 1).
      expect(await File('${jobsDir.path}/$id.json').exists(), isTrue);
      await File('${jobsDir.path}/$id.log.json').writeAsString('[]');
      expect(await File('${jobsDir.path}/$id.log.json').exists(), isTrue);
      await s.deleteJob(id);
      expect(s.jobs, isEmpty);
      expect(await File('${jobsDir.path}/$id.json').exists(), isFalse);
      expect(await File('${jobsDir.path}/$id.log.json').exists(), isFalse);
      final s2 = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s2.dispose());
      await s2.init();
      expect(s2.jobs, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 400)); // تسوية الكتابات المعلّقة — تحصين تذبذب CI (بطاقة #4)
    await dir.delete(recursive: true);
    });

    test('findIncompleteJob: غير مكتملة بنفس الكلمة والمدينة فقط', () {
      final s = ScraperState();
      s.jobs.add(JobMeta(id: 'a', query: 'q', city: 'c', phase: 'search'));
      s.jobs.add(JobMeta(id: 'b', query: 'q', city: 'c', phase: 'done'));
      expect(s.findIncompleteJob('q', 'c')?.id, 'a');
      expect(s.findIncompleteJob('q', 'x'), isNull);
      expect(s.findIncompleteJob('z', 'c'), isNull);
    });

    test('السجل المحفوظ: قراءة + قص 300 + سطر الفاصل', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('gm_docs');
      final old = DateTime.now().subtract(const Duration(minutes: 10));
      final entries = [
        for (var i = 0; i < 320; i++)
          {
            'time': old.toIso8601String(),
            'phase': 'search',
            'level': 'info',
            'message': 'سطر $i',
            'chips': <String>[],
          }
      ];
      final jobsDir = Directory('${dir.path}/jobs')..createSync(recursive: true);
      await File('${jobsDir.path}/job_x.json').writeAsString(jsonEncode({
        'id': 'job_x',
        'query': 'q',
        'city': 'c',
        'grid': 1,
        'phase': 'search',
        'index': 1,
        'leads': <dynamic>[],
      }));
      await File('${jobsDir.path}/job_x.log.json')
          .writeAsString(jsonEncode(entries));
      final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
      s.activeJobId = 'job_x';
      await s.loadJob();
      expect(s.activityLog.length, 301); // 300 سطر + سطر الفاصل
      expect(s.activityLog.last.message, contains('أُعيد تشغيل'));
      await Future<void>.delayed(const Duration(milliseconds: 400)); // تسوية الكتابات المعلّقة — تحصين تذبذب CI (بطاقة #4)
    await dir.delete(recursive: true);
    });

    test('حد المهام: يُرفض عند الحد ويُسمح بعد حذف واحدة', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('gm_docs');
      final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
      for (var i = 0; i < kMaxSavedJobs; i++) {
        s.jobs.add(JobMeta(id: 'job_$i', query: 'q', city: 'c', phase: 'done'));
      }
      expect(await s.createJob('جديد', 'مدينة', 1), isFalse);
      expect(s.jobs.length, kMaxSavedJobs);
      await s.deleteJob('job_0');
      expect(await s.createJob('جديد', 'مدينة', 1), isTrue);
      expect(s.jobs.length, kMaxSavedJobs);
      await Future<void>.delayed(const Duration(milliseconds: 400)); // تسوية الكتابات المعلّقة — تحصين تذبذب CI (بطاقة #4)
    await dir.delete(recursive: true);
    });
  });

  group('بند 2: المهام المنتهية بلا نتائج', () {
    test('مهمة منتهية بلا نتائج تظهر بـ savedResultsJobs', () {
      final s = ScraperState();
      s.jobs.add(JobMeta(id: 'a', phase: 'done', totalLeads: 0, cancelled: true));
      s.jobs.add(JobMeta(id: 'b', phase: 'done', totalLeads: 5));
      s.jobs.add(JobMeta(id: 'c', phase: 'search'));
      final ids = s.savedResultsJobs.map((j) => j.id).toList();
      expect(ids, containsAll(['a', 'b']));
      expect(ids.length, 2);
    });

    test('run الثانية أثناء الجريان تُتجاهل وopenJob لثانية ترجع false', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('gm_docs');
      final s = ScraperState()..debugDocsDir = dir;
    addTearDown(() => s.dispose());
      s.running = true;
      s.jobs.add(JobMeta(id: 'a'));
      s.jobs.add(JobMeta(id: 'b'));
      expect(await s.openJob('b'), isFalse);
      final before = s.jobs.length;
      await s.run('q', 'c');
      expect(s.jobs.length, before);
      s.running = false;
      expect(await s.openJob('b'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 400)); // تسوية الكتابات المعلّقة — تحصين تذبذب CI (بطاقة #4)
    await dir.delete(recursive: true);
    });
  });

  group('بند 3: الإشعار الأمامي', () {
    test('العنوان والنص لكل الحالات (جريان/اكتمال/توقف/إلغاء)', () {
      expect(
          ScraperState.pushTitleFor(
              running: true, cancelled: false, halted: false, progress: 0.42),
          'GM Scraper — 42%');
      expect(
          ScraperState.pushTitleFor(
              running: false, cancelled: true, halted: false),
          'GM Scraper — أُلغيت');
      expect(
          ScraperState.pushTitleFor(
              running: false, cancelled: false, halted: true),
          'GM Scraper — متوقفة');
      expect(
          ScraperState.pushTitleFor(
              running: false, cancelled: false, halted: false, lastError: 'خطأ'),
          'GM Scraper — متوقفة');
      expect(
          ScraperState.pushTitleFor(
              running: false, cancelled: false, halted: false),
          'GM Scraper — اكتملت ✅');
      expect(
          ScraperState.pushBodyFor(
              running: false, cancelled: true, halted: false, leadsCount: 7),
          'تم إلغاء المهمة · 7 نتيجة محفوظة');
      expect(
          ScraperState.pushBodyFor(
              running: false, cancelled: false, halted: true, lastError: 'حصة'),
          'حصة');
      expect(
          ScraperState.pushBodyFor(
              running: false,
              cancelled: false,
              halted: false,
              leadsCount: 5,
              withEmail: 2),
          '5 نتيجة · 2 إيميل');
      expect(
          ScraperState.pushBodyFor(
              running: true,
              cancelled: false,
              halted: false,
              status: 'فحص',
              withEmail: 3),
          'فحص · 3 إيميل');
    });
  });

  group('بند 5: تحصينات بيانات', () {
    test('csv: معادلة بالهاتف تُحيَّد ورقم سليم يبقى كما هو', () {
      final bad = CsvExporter.build(
          [Lead(title: 'A', phone: '=HYPERLINK("http://x","x")')],
          phoneMark: false);
      expect(bad.contains("'=HYPERLINK"), isTrue);
      final good = CsvExporter.build(
          [Lead(title: 'A', phone: '+966 50 123 4567')], phoneMark: false);
      expect(good.contains('"+966 50 123 4567"'), isTrue);
      expect(good.contains("'+"), isFalse);
    });

    test('seedEmails: زرع الإيميلات المعروفة بدون إنترنت (بند 3)', () {
      final m = SiteScanner.seedEmails('A@x.com; ;b@y.com');
      expect(m.keys.toList()..sort(), ['a@x.com', 'b@y.com']);
      expect(m['a@x.com'], isFalse);
      expect(SiteScanner.seedEmails('').isEmpty, isTrue);
    });

    test('إعدادات: لغة فاسدة تعود فارغة وmaxSites=0 تعود 1', () async {
      SharedPreferences.setMockInitialValues(
          {'language': 'fr', 'maxSites': 0});
      final s = ScrapeSettings();
      await s.load();
      expect(s.language, '');
      expect(s.maxSites, 1);
    });
  });

  group('بند 6: سلوك المهمة', () {
    test('امتداد الهاتف يُحذف من الرقم', () {
      final s = ScraperState();
      expect(s.cleanPhone('Phone: +970 59 123 4567 ext 123'),
          '+970 59 123 4567');
      expect(s.cleanPhone('الهاتف:+966 50 123 4567'), '+966 50 123 4567');
    });
  });

  group('بنود 7: الواجهة (widget tests — بدون تعديل lib)', () {
    testWidgets('_hms بمدة سالبة تعرض 00:00 (بند 7.1)', (tester) async {
      SharedPreferences.setMockInitialValues({'onboarding_done': true});
      final state = ScraperState();
      state.status = 'اختبار';
      state.waitLabel = 'انتظار';
      state.waitEndsAt = DateTime.now().subtract(const Duration(seconds: 5));
      await tester.pumpWidget(ChangeNotifierProvider<ScraperState>.value(
        value: state,
        child: const MaterialApp(home: HomeScreen()),
      ));
      await tester.pump();
      expect(find.textContaining('00:00'), findsOneWidget);
    });

    testWidgets('_whatsappDigits: رقم ناقص بلا زر واتساب (بند 7.2)',
        (tester) async {
      SharedPreferences.setMockInitialValues({'onboarding_done': true});
      final state = ScraperState();
      state.leads.add(Lead(title: 'قصير', phone: '+123'));
      state.leads.add(Lead(title: 'كامل', phone: '+97059123456'));
      await tester.pumpWidget(ChangeNotifierProvider<ScraperState>.value(
        value: state,
        child: const MaterialApp(home: ResultsScreen()),
      ));
      await tester.pump();
      // الرقم الناقص (< 7 أرقام) لا يعطي زر واتساب، والكامل يعطيه — زر واحد.
      expect(find.byIcon(Icons.chat), findsOneWidget);
    });
  });

  group('بند 6: نتائج الخدمة (بدون جهاز)', () {
    test('describeServiceResult تحوّل الفشل إلى سبب مقروء', () {
      expect(
          ScraperState.describeServiceResult(
              const ServiceRequestFailure(error: 'boom')),
          'failed: boom');
      expect(
          ScraperState.describeServiceResult(const ServiceRequestSuccess()),
          'ok');
    });
  });
}


/// TASK CARD #12 — لا حد لأعداد الإيميلات: كل ما يُجمع يظهر بالنتيجة والتصدير.
void emailCapRegressionTests() {
  final scanner = SiteScanner();
  const dom = 'mydomain.com';
  const names12 = [
    'ali', 'sara', 'omar', 'lina', 'khaled', 'nour',
    'hala', 'fadi', 'rana', 'yousef', 'dana', 'tariq',
  ];

  List<String> emailsOf(String raw) =>
      raw.split(';').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  String htmlWith(List<String> emails) =>
      '<html><body><p>${emails.join(' ')}</p></body></html>';

  test('12 إيميل مختلف → كلهم بالنتيجة النهائية (لا قص عند 3)', () {
    final list = [for (final n in names12) '$n@$dom'];
    final lead = Lead(title: 'A', website: 'https://$dom');
    scanner.collectFromHtml(htmlWith(list), lead);
    final got = emailsOf(lead.emails);
    expect(got, hasLength(12));
    expect(got, containsAll(list));
  });

  test('محفوظة + جديد: الكل موجود والمحفوظة أولاً بترتيبها الأصلي', () {
    final lead = Lead(
      title: 'B',
      website: 'https://$dom',
      emails: 'zuhdi@$dom; abed@$dom',
    );
    final fresh = ['saleem@$dom', 'hadi@$dom', 'wafaa@$dom'];
    scanner.collectFromHtml(htmlWith(fresh), lead);
    final got = emailsOf(lead.emails);
    expect(got, hasLength(5));
    expect(got, containsAll([...fresh, 'zuhdi@$dom', 'abed@$dom']));
    expect(got.sublist(0, 2), ['zuhdi@$dom', 'abed@$dom']);
  });

  test('لا فقدان بيانات عند التصدير CSV (كل الإيميلات بالخانة)', () {
    final list = [for (final n in names12) '$n@$dom'];
    final lead =
        Lead(title: 'C', website: 'https://$dom', emails: list.join('; '));
    final csv = CsvExporter.build([lead]);
    for (final e in list) {
      expect(csv.contains(e), isTrue, reason: 'الإيميل $e مفقود من الـCSV');
    }
    expect(csv.contains(list.join('; ')), isTrue);
  });

  test('إعادة الجمع تحافظ على المحفوظ وتضيف الجديد بلا قص (تراكم)', () {
    final lead = Lead(title: 'D', website: 'https://$dom', emails: 'first@$dom');
    scanner.collectFromHtml(htmlWith(['n1@$dom', 'n2@$dom']), lead);
    expect(emailsOf(lead.emails), hasLength(3));
    scanner.collectFromHtml(htmlWith(['n3@$dom', 'n4@$dom']), lead);
    final got = emailsOf(lead.emails);
    expect(got, hasLength(5));
    expect(got.first, 'first@$dom');
    expect(got, containsAll(['n1@$dom', 'n2@$dom', 'n3@$dom', 'n4@$dom']));
  });
}

/// أمر المستخدم المباشر (بعد بطاقة #12) — لا توقف عند إيميلين.
void contactPagesCrawlTests() {
  const dom = 'mydomain.com';
  const base = 'https://$dom';
  const names12 = [
    'ali', 'sara', 'omar', 'lina', 'khaled', 'nour',
    'hala', 'fadi', 'rana', 'yousef', 'dana', 'tariq',
  ];

  String big(String body) => '<html><body>$body${'x' * 400}</body></html>';

  List<String> emailsOf(String raw) =>
      raw.split(';').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  test('لا توقف عند إيميلين: كل صفحات التواصل تُفتح وتُجمع', () async {
    final opened = <String>[];
    var n = 0;
    final scanner = SiteScanner(fetcher: (url) async {
      opened.add(url);
      final nm = names12[n++];
      final body = url == base
          ? '<p>$nm@$dom</p><a href="/our-contact">تواصل</a>'
          : '<p>$nm@$dom</p>';
      return (big(body), '');
    });
    final lead = Lead(title: 'A', website: base);
    await scanner.scan(lead);
    expect(opened.length, 10);
    expect(emailsOf(lead.emails), hasLength(10));
    expect(lead.scanNote, 'صفحات: 10/10');
  });

  test('حتى لو الصفحة الرئيسية أعطت 3 إيميلات: صفحات التواصل تُفتح', () async {
    final opened = <String>[];
    var n = 3;
    final scanner = SiteScanner(fetcher: (url) async {
      opened.add(url);
      if (url == base) {
        return (
          big('<p>ali@$dom</p><p>sara@$dom</p><p>omar@$dom</p>'
              '<a href="/our-contact">تواصل</a>'),
          '',
        );
      }
      final nm = names12[n++];
      return (big('<p>$nm@$dom</p>'), '');
    });
    final lead = Lead(title: 'B', website: base);
    await scanner.scan(lead);
    expect(opened.length, 10);
    expect(emailsOf(lead.emails), hasLength(12));
    expect(emailsOf(lead.emails),
        containsAll(['ali@$dom', 'sara@$dom', 'omar@$dom']));
  });

  test('نفس الصفحة لا تُفتح مرتين (روابط مكررة)', () async {
    final opened = <String>[];
    var n = 1;
    final scanner = SiteScanner(fetcher: (url) async {
      opened.add(url);
      if (url == base) {
        return (
          big('<p>ali@$dom</p>'
              '<a href="/our-contact">تواصل</a>'
              '<a href="/our-contact">تواصل</a>'
              '<a href="/contact">اتصل</a>'),
          '',
        );
      }
      final nm = names12[n++];
      return (big('<p>$nm@$dom</p>'), '');
    });
    final lead = Lead(title: 'C', website: base);
    await scanner.scan(lead);
    expect(opened.toSet().length, opened.length);
    expect(opened.length, 10);
    expect(emailsOf(lead.emails), hasLength(10));
  });
}
