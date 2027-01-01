import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/scraper/maps_client.dart';
import 'package:maps_lead_kit/scraper/site_scanner.dart';

String big(String b) => '<html><body>' + b + '<br>' + ('x' * 400) + '</body></html>';

void main() {
  test('مراجعة 2 — normalizeTargetKey: صيغ مختلفة = مفتاح واحد', () {
    final k = SiteScanner.normalizeTargetKey;
    final a = k('https://www.x.com/contact/');
    expect(k('http://x.com/contact'), a);
    expect(k('https://x.com/contact/'), a);
    expect(k('https://X.com/contact'), a);
    expect(k('https://x.com//contact'), a); // من البناء القديم //
    expect(k('https://x.com'), k('https://www.x.com/'));
  });

  test('مراجعة 2 — الصفحة نفسها بروابط مختلفة تُفحص مرة واحدة', () async {
    final fetched = <String>[];
    final pages = <String, String>{
      'x.com': big(
          '<a href="/contact">a</a><a href="/contact/">b</a>'
          '<a href="https://www.x.com/contact">c</a>'),
      'x.com/contact': big('تواصل info@x.com'),
    };
    final scanner = SiteScanner(fetcher: (url) async {
      fetched.add(url);
      final p = Uri.parse(url);
      final key = p.host + p.path.replaceAll(RegExp(r'/+$'), '');
      return (pages[key] ?? '', '');
    });
    final lead = Lead(title: 't', website: 'https://x.com');
    await scanner.scan(lead);
    final contactFetches = fetched.where((u) => u.contains('contact')).length;
    print('::notice title=FETCHED::' + fetched.join(' || ').replaceAll('|', '/'));
    print('::notice title=KEYS::' +
        fetched.map(SiteScanner.normalizeTargetKey).toSet().join(' || ').replaceAll('|', '/'));
    expect(contactFetches, 1, reason: 'fetched=' + fetched.join(', '));
    expect(lead.emails, contains('info@x.com'));
  });

  test('مراجعة 1 — liteLinksFromHtmlStatic: نافذة النهاية لا ترمي', () {
    final text = '0x2abc:0x2def ' + ('z' * 30) + ' 0x2abc:0x2def';
    expect(() => MapsClient.liteLinksFromHtmlStatic(text), returnsNormally);
  });
}
