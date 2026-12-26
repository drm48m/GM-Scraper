// الدفعة 3 (الدقة والإيميل) — اختبارات الأخطاء 9، 10، 11 (+12 سلوكياً).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/scraper/maps_client.dart';
import 'package:maps_lead_kit/scraper/site_scanner.dart';

void main() {
  test('M7/10: الإيميل المموّه بمسافات يُقرأ صحيحاً', () {
    final lead = Lead(title: 'a', website: 'https://x.com');
    SiteScanner().collectFromHtml(
        '<p>info [at] clinic [dot] com</p><p>sales (at) shop (dot) net</p>', lead);
    expect(lead.emails, contains('info@clinic.com'));
    expect(lead.emails, contains('sales@shop.net'));
  });

  test('M7/11: روابط التواصل — نص الزر + الرابط المرمّز يُكتشفان', () async {
    final opened = <String>[];
    String big(String b) => '<html><body>$b${'x' * 400}</body></html>';
    final scanner = SiteScanner(fetcher: (url) async {
      opened.add(url);
      return (big('<p>page</p>'), '');
    });
    final lead = Lead(title: 't', website: 'https://y.com');
    final home = big('<a href="/%D8%AA%D9%88%D8%A7%D8%B5%D9%84">زر</a>'
        '<a href="/about-us">تواصل معنا</a>');
    await scanner.scan(lead);
    // الرئيسية + رابطان مكتشفان (نص الزر/فك الترميز) + 8 مسارات شائعة = 11
    expect(opened.length, 11);
    expect(opened.any((u) => u.contains('%D8%AA%D9%88%D8%A7%D8%B5%D9%84')), isTrue);
    expect(opened.any((u) => u.endsWith('/about-us')), isTrue);
  });

  test('M7/9: الهاتف لا يُؤخذ من نص البطاقة (قد يكون لجار)', () {
    final maps = MapsClient();
    final leads = maps.parseLinks(jsonEncode([
      {
        'href':
            'https://www.google.com/maps/place/Neighbour+Clinic/data=!1s0xabc:0x1',
        'aria': 'Neighbour Clinic',
        'card':
            'Neighbour Clinic\\n+970 59 111 222\\nOther Place\\n+970 59 333 444',
      },
    ]));
    expect(leads, hasLength(1));
    expect(leads.single.phone, ''); // لا رقم من النص الغامض
  });
}
