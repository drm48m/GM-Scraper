import 'package:flutter_test/flutter_test.dart';

import 'package:maps_lead_kit/core/selectors.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/scraper/site_scanner.dart';
import 'package:maps_lead_kit/state/scraper_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('إصلاح 1 — إيميلات صحيحة لا تُرمى', () {
    test('fireprotection.com ليست نفاية (حالة المالك)', () {
      expect(isJunkEmail('info@fireprotection.com'), isFalse);
    });

    test('protection وحدها لم تعد نفاية', () {
      expect(isJunkEmail('protection@x.com'), isFalse);
    });

    test('email-protection يبقى نفاية (بقايا Cloudflare)', () {
      expect(isJunkEmail('email-protection@x.com'), isTrue);
    });

    test('السلوك القديم المطلوب محفوظ', () {
      expect(isJunkEmail('info@mydomain.com'), isFalse);
      expect(isJunkEmail('x@example.com'), isTrue);
      expect(isJunkEmail('a@b.example.com'), isTrue);
      expect(isJunkEmail('img@x.png'), isTrue);
      expect(isJunkEmail('office@sentry.io'), isTrue);
    });

    test('إيميل مرمّز بـ \\u0040 داخل الصفحة يُستخرج (لا يُمحى)', () async {
      String big(String b) => '<html><body>' + b + ('x' * 400) + '</body></html>';
      final html = big('تواصل: info' +
          String.fromCharCode(92) +
          'u0040fireprotection.com');
      final scanner = SiteScanner(fetcher: (url) async => (html, ''));
      final lead = Lead(title: 't', website: 'https://x.com');
      await scanner.scan(lead);
      final probe = RegExp(r'\\+u([0-9a-fA-F]{4})').firstMatch(html);
      print('::notice title=DBG::emails=' +
          lead.emails.replaceAll('|', '/').replaceAll(String.fromCharCode(10), ' ') +
          ' || len=' + html.length.toString() +
          ' || hasAt=' + html.contains('@').toString() +
          ' || regex=' + (probe == null ? 'NULL' : probe.group(0)!));
      expect(lead.emails, contains('info@fireprotection.com'));
    });
  });

  group('إصلاح 2 — صفحات اتصل بنا بالمسارات النسبية', () {
    test('clinic.com/ar + ar/contact ← ar/contact فقط (لا ar/ar/ar)', () async {
      final opened = <String>[];
      String big(String b) => '<html><body>' + b + ('x' * 400) + '</body></html>';
      final home = big('<a href="ar/contact">اتصل بنا</a>');
      final scanner = SiteScanner(fetcher: (url) async {
        opened.add(url);
        return (url.contains('contact') ? big('<p>c</p>') : home, '');
      });
      final lead = Lead(title: 't', website: 'https://clinic.com/ar');
      await scanner.scan(lead);
      expect(opened, contains('https://clinic.com/ar/contact'));
      expect(opened, isNot(contains('https://clinic.com/ar/ar/contact')));
    });
  });

  group('إصلاح 3 — مناطق الفشل تُحفظ وتُعاد', () {
    test('safeResumeIndex يعود لأقدم خطوة فاشلة', () {
      final s = ScraperState();
      addTearDown(s.dispose);
      s.failedAreas = [7, 2];
      expect(s.searchCoordinator.safeResumeIndex(5), 2);
      expect(s.searchCoordinator.safeResumeIndex(1), 1);
      s.failedAreas = [];
      expect(s.searchCoordinator.safeResumeIndex(5), 5);
    });

    test('الحقل المحفوظ لا يُظلَّل محلياً (استئناف بعد إلغاء)', () {
      final s = ScraperState();
      addTearDown(s.dispose);
      // الخطوة 3 فشلت ثم أُلغيت عند 9 — الحفظ يعود لـ3 لا لـ9.
      s.failedAreas = [3];
      expect(s.searchCoordinator.safeResumeIndex(9), 3);
    });
  });
}
