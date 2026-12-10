import 'package:flutter_test/flutter_test.dart';
import 'package:maps_lead_kit/export/csv_exporter.dart';
import 'package:maps_lead_kit/models/lead.dart';
import 'package:maps_lead_kit/scraper/maps_client.dart';

void main() {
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
}
