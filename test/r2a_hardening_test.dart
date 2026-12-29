import 'package:flutter_test/flutter_test.dart';

import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/scraper/maps_client.dart';
import 'package:maps_lead_kit/scraper/maps_webview_scanner.dart';
import 'package:maps_lead_kit/scraper/site_scanner.dart';

void main() {
  group('مراجعة 2 (2026-12) — #2 توحيد أهداف الصفحات', () {
    test('الشرطة الأخيرة وwww والمخطط لا تصنع صفحة جديدة', () {
      expect(SiteScanner.normalizeTargetKey('https://y.com/contact/'),
          SiteScanner.normalizeTargetKey('https://y.com/contact'));
      expect(SiteScanner.normalizeTargetKey('https://www.y.com/contact'),
          SiteScanner.normalizeTargetKey('https://y.com/contact'));
      expect(SiteScanner.normalizeTargetKey('http://y.com/contact'),
          SiteScanner.normalizeTargetKey('https://y.com/contact'));
    });

    test('المسارات المختلفة تبقى مختلفة', () {
      expect(SiteScanner.normalizeTargetKey('https://y.com/about'),
          isNot(SiteScanner.normalizeTargetKey('https://y.com/contact')));
      expect(SiteScanner.normalizeTargetKey('https://y.com/?a=1'),
          isNot(SiteScanner.normalizeTargetKey('https://y.com/')));
    });

    test('صفحة واحدة بصيغ ثلاث تُفتح مرة واحدة', () async {
      final opened = <String>[];
      String big(String b) => '<html><body>' + b + ('x' * 400) + '</body></html>';
      final lead = Lead(title: 't', website: 'https://y.com');
      // الصفحة الرئيسية تحويلة مسبقاً: الروابط الثلاث كلها صفحة تواصل واحدة
      final home = big('<a href="/contact/">تواصل</a>'
          '<a href="/contact">تواصل</a>'
          '<a href="https://www.y.com/contact">تواصل</a>');
      // _fetcher يُستدعى للرئيسية أيضاً — نميّزها بالمحتوى
      final scanner2 = SiteScanner(fetcher: (url) async {
        opened.add(url);
        return (url.contains('contact') ? big('<p>c</p>') : home, '');
      });
      await scanner2.scan(lead);
      // العدّ بالصفحة الموحّدة نفسها — لا نصّ الرابط (وإلا شمل
      // contact-us/contact.html/contactus وهي صفحات مختلفة).
      final contactOpens = opened
          .where((u) =>
              SiteScanner.normalizeTargetKey(u) == 'https://y.com/contact')
          .toList();
      expect(contactOpens, hasLength(1), reason: opened.join(', '));
    });
  });

  group('مراجعة 2 (2026-12) — #4 منافذ التنقّل', () {
    test('المنافذ 80/443 والافتراضي فقط مسموحة', () {
      expect(MapsBrowser.hasAllowedNavPort(Uri.parse('https://a.com/x')), isTrue);
      expect(MapsBrowser.hasAllowedNavPort(Uri.parse('http://a.com:80/x')), isTrue);
      expect(MapsBrowser.hasAllowedNavPort(Uri.parse('https://a.com:443/x')), isTrue);
      expect(MapsBrowser.hasAllowedNavPort(Uri.parse('https://a.com:8080/x')),
          isFalse);
      expect(MapsBrowser.hasAllowedNavPort(Uri.parse('https://google.com:22/')),
          isFalse);
    });
  });

  group('مراجعة 2 (2026-12) — #6/#10 التحليل خارج الخيط الرئيسي', () {
    test('parseHtmlLinksAsync = parseHtmlLinks (compute لا يغيّر النتيجة)', () async {
      const html = '<html><a href="https://www.google.com/maps/place/My+Shop/data=!1s0x1:0x2">x</a></html>';
      final maps = MapsClient();
      final sync = maps.parseHtmlLinks(html);
      final fromIsolate = await maps.parseHtmlLinksAsync(html);
      expect(fromIsolate.map((l) => l.title).toList(),
          sync.map((l) => l.title).toList());
      expect(fromIsolate, hasLength(1));
    });

    test('liteLinksFromHtmlAsync = liteLinksFromHtml', () async {
      const html =
          '"0x1234abcd:0x5678efgh" "My Nice Cafe Name" "other"';
      final maps = MapsClient();
      expect(await maps.liteLinksFromHtmlAsync(html),
          maps.liteLinksFromHtml(html));
    });

    test('المحللات المجمّعة static لا تغيّر مخرجات placeKey', () {
      expect(
          MapsClient.placeKey('https://x/maps/place/a/data=!1s0xABC:0xDEF', 'n'),
          '0xabc:0xdef');
    });
  });
}
