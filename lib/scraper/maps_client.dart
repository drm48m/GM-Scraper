import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show compute;

import 'package:dio/dio.dart';

import '../core/selectors.dart';
import '../models/lead.dart';

/// Helpers around Google Maps: city geocoding, search URLs and parsing the
/// list of places found on a search page. Phone / website / address are NOT
/// taken from the search page (they get mixed between neighbouring places);
/// they come from each place's own details page.
class MapsClient {
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 15),
    headers: {
      // Nominatim's usage policy asks for an identifiable client; a browser UA
      // here would be dishonest and gets the IP blocked instead.
      'User-Agent': 'GM-Scraper/1.3.5 (Flutter Android application)',
      'Accept-Language': 'en',
    },
  ));

  /// City name -> [lat, lng] using OpenStreetMap Nominatim. Null on failure.
  Future<List<double>?> geocode(String city) async {
    final place = city.trim();
    if (place.isEmpty) return null;
    try {
      final r = await _dio.get(
        'https://nominatim.openstreetmap.org/search',
        queryParameters: {'q': place, 'format': 'jsonv2', 'limit': 1},
        options: Options(
          receiveTimeout: const Duration(seconds: 12),
          sendTimeout: const Duration(seconds: 8),
        ),
      );
      final data = r.data;
      if (r.statusCode != 200 ||
          data is! List ||
          data.isEmpty ||
          data.first is! Map) {
        return null;
      }
      final lat = double.tryParse(data.first['lat']?.toString() ?? '');
      final lng = double.tryParse(data.first['lon']?.toString() ?? '');
      if (lat == null ||
          lng == null ||
          !lat.isFinite ||
          !lng.isFinite ||
          lat < -90 ||
          lat > 90 ||
          lng < -180 ||
          lng > 180) {
        return null;
      }
      return [lat, lng];
    } catch (_) {
      return null;
    }
  }

  /// Builds the Maps search URL.
  ///
  /// No `hl`/`gl` is forced: the IP address already says where the phone is,
  /// so pinning `gl=us&hl=en` creates a mismatch (Syrian IP + US region +
  /// English UI) that Google treats as a scraping signal. [hl] is only used
  /// when the caller explicitly wants a language (it must then match the
  /// consent-screen handler, which understands several languages).
  static String buildSearchUrl(String query,
      {double? lat, double? lng, String hl = ''}) {
    final q = Uri.encodeComponent(query);
    final at = (lat != null && lng != null) ? '/@$lat,$lng,13z' : '';
    final lang = hl.trim().isEmpty ? '' : '&hl=${Uri.encodeComponent(hl)}';
    return 'https://www.google.com/maps/search/$q$at?entry=ttu$lang';
  }

  // مراجعة (2026-12) [F-04]: كل التعبيرات النمطية مبنية static مرة واحدة —
  // لا إعادة بناء مع كل استدعاء (كان يصل إلى 14 بناءً لكل صفحة).
  static final RegExp _fidRe = RegExp(r'!1s(0x[0-9a-fA-F]+:0x[0-9a-fA-F]+)');
  static final RegExp _latLngRe = RegExp(r'!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)');
  static final RegExp _phoneRe = RegExp(r'\+\d[\d \s()\-]{8,}\d');
  static final RegExp _wsRe = RegExp(r'\s');
  static final RegExp _wsPlusRe = RegExp(r'\s+');
  static final RegExp _placeHrefRe = RegExp(r'href="([^"]*/maps/place/[^"]+)"');
  static final RegExp _placeNameRe = RegExp(r'/maps/place/([^/?@]+)');
  static final RegExp _fidBareRe = RegExp(r'0x[0-9a-fA-F]+:0x[0-9a-fA-F]+');
  static final RegExp _quotedRe = RegExp(r'"([^"]{3,90})"');
  static final RegExp _letterRe = RegExp(r'\p{L}', unicode: true);
  static final RegExp _pctRe = RegExp(r'%[0-9A-Fa-f]{2}');
  static final RegExp _cssDashRe =
      RegExp(r'^[A-Za-z][A-Za-z0-9]*-[A-Za-z0-9]*\d[A-Za-z0-9]*$');
  static final RegExp _cssCamelRe =
      RegExp(r'^(font|text|section|header|title|button)[A-Z][A-Za-z]+$');
  static final RegExp _tokenRe = RegExp(r'^[A-Za-z0-9_-]+$');

  /// Stable identity of a place. Prefers Google's feature id (0x..:0x..),
  /// then the place coordinates, then the normalized name.
  static String placeKey(String href, String name) {
    final f = _fidRe.firstMatch(href);
    if (f != null) return f.group(1)!.toLowerCase();
    final n = name.toLowerCase().trim();
    final c = _latLngRe.firstMatch(href);
    if (c != null) return '$n|${c.group(1)},${c.group(2)}';
    return n;
  }

  /// R4b: الإحداثيات من رابط المكان (!3d<lat>!4d<lng>) — [lat, lng] أو null.
  static List<String>? coordsFromHref(String href) {
    final c = _latLngRe.firstMatch(href);
    if (c == null) return null;
    return [c.group(1)!, c.group(2)!];
  }

  /// Parses the JSON produced by the links script in the WebView.
  /// رقم هاتف دولي من نص حر.
  String _phoneFromText(String text) {
    final m = _phoneRe.firstMatch(text);
    return m == null ? '' : m.group(0)!.replaceAll(_wsRe, '');
  }

  /// النص العربي لسبب وقف تمرير قائمة النتائج (بند 7.1).
  static String stopReasonText(String r) {
    switch (r) {
      case 'end-of-list':
        return 'وصلت نهاية القائمة';
      case 'bottom-stable':
        return 'القاع بلا جديد';
      case 'stable-5':
        return '5 جولات بلا جديد';
      case 'cancelled':
        return 'أُلغي';
      case 'max-rounds':
        return 'الحد الأقصى 60 جولة';
      default:
        return r;
    }
  }

  List<Lead> parseLinks(String linksJson) {
    dynamic decoded;
    try {
      decoded = jsonDecode(linksJson);
    } catch (_) {
      return [];
    }
    if (decoded is! List) return [];
    final out = <String, Lead>{};
    for (final item in decoded) {
      if (item is! Map) continue;
      final href = (item['href'] ?? '').toString().trim();
      final uri = Uri.tryParse(href);
      // روابط الأماكن + روابط البحث الآتية من liteLinksFromHtml (مسارا
      // الاعتماد state وlite) — مقبولة أيضاً.
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          !(uri.host == 'google.com' || uri.host.endsWith('.google.com')) ||
          !(uri.path.contains('/maps/place/') ||
              uri.path.contains('/maps/search/'))) {
        continue;
      }
      final card = (item['card'] ?? '').toString();
      var name = (item['aria'] ?? '').toString().trim();
      if (name.isEmpty) name = _nameFromHref(href);
      if (!_isRealName(name)) continue;
      final key = placeKey(href, name);
      if (out.containsKey(key)) continue;
      // `parentElement.innerText` often wraps two cards on the current Google
      // layout, so a category taken from it may belong to a neighbouring
      // place. Only trust the card when it actually contains this place name.
      final cardOk = card.isEmpty ||
          card.toLowerCase().contains(name.toLowerCase()) ||
          name.toLowerCase().contains(_firstLine(card).toLowerCase());
      final lead = Lead(
        title: name,
        placeId: key,
        mapsUrl: href,
        category: cardOk ? _categoryFromCard(card, name) : '',
      );
      // M7/الخطأ 9: الهاتف لا يُؤخذ من نص البطاقة — النص قد يضم بطاقتين
      // متجاورتين فيصبح الرقم لجار. الهاتف المعتمد من صفحة التفاصيل.
      final ph = (item['phone'] ?? '').toString().trim();
      if (ph.isNotEmpty) lead.phone = ph;
      final rt2 = (item['rating'] ?? '').toString().trim();
      if (rt2.isNotEmpty) lead.rating = rt2;
      final rv = (item['reviews'] ?? '').toString().trim();
      if (rv.isNotEmpty) lead.reviewCount = rv;
      final co = coordsFromHref(href);
      if (co != null) {
        lead.lat = co[0];
        lead.lng = co[1];
      }
      out[key] = lead;
    }
    return out.values.toList();
  }

  /// Fallback: pull place links straight from raw page HTML.
  List<Lead> parseHtmlLinks(String html) => rowsToLeads(parseHtmlLinkRows(html));

  /// نفس parseHtmlLinks لكن على isolate منفصل (F-02) — لا تحجب الواجهة.
  Future<List<Lead>> parseHtmlLinksAsync(String html) async =>
      rowsToLeads(await compute<String, List<Map<String, String>>>(
          parseHtmlLinkRows, html));

  /// صفوف خام {id,title,url} — تصلح للإرسال بين العزلات.
  static List<Map<String, String>> parseHtmlLinkRows(String html) {
    final out = <String, Map<String, String>>{};
    final re = _placeHrefRe;
    for (final m in re.allMatches(html)) {
      final rawHref = m.group(1)!.replaceAll('&amp;', '&');
      final uri = Uri.tryParse(rawHref);
      if (uri == null) continue;
      final resolved = Uri.https('www.google.com', '/').resolveUri(uri);
      if (resolved.scheme != 'https' ||
          resolved.userInfo.isNotEmpty ||
          !(resolved.host == 'google.com' ||
              resolved.host.endsWith('.google.com')) ||
          !resolved.path.contains('/maps/place/')) {
        continue;
      }
      final href = resolved.toString();
      final name = _nameFromHref(href);
      if (!_isRealName(name)) continue;
      final key = placeKey(href, name);
      final co = coordsFromHref(href);
      out.putIfAbsent(key, () => {
            'id': key,
            'title': name,
            'url': href,
            if (co != null) 'lat': co[0],
            if (co != null) 'lng': co[1],
          });
    }
    return out.values.toList();
  }

  /// يبني Lead من الصفوف على الخيط الرئيسي.
  static List<Lead> rowsToLeads(List<Map<String, String>> rows) => [
        for (final r in rows)
          Lead(
              title: r['title']!,
              placeId: r['id']!,
              mapsUrl: r['url']!,
              lat: r['lat'] ?? '',
              lng: r['lng'] ?? ''),
      ];

  static String _nameFromHref(String href) {
    final m = _placeNameRe.firstMatch(href);
    if (m == null) return '';
    var n = m.group(1)!.replaceAll('+', ' ');
    try {
      n = Uri.decodeComponent(n);
    } catch (_) {}
    return n.trim().replaceAll(_wsPlusRe, ' ');
  }

  /// خطة قوية لصفحة "lite map-search": تستخرج الأسماء قرب معرفات
  /// الميزات (0x..:0x..) حتى لو لم توجد روابط /maps/place/ — تعمل
  /// حتى عندما تُخفي جوجل قائمة النتائج على الجوال.
  String liteLinksFromHtml(String html) => liteLinksFromHtmlStatic(html);

  /// نفس liteLinksFromHtml على isolate منفصل (F-02).
  Future<String> liteLinksFromHtmlAsync(String html) =>
      compute<String, String>(liteLinksFromHtmlStatic, html);

  static String liteLinksFromHtmlStatic(String html) {
    var text = html;
    text = text.replaceAll(r'\/', '/').replaceAll(r'\"', '"');
    final out = <Map<String, String>>[];
    final seen = <String>{};
    final fidRe = _fidBareRe;
    final nameRe = _quotedRe;
    for (final m in fidRe.allMatches(text)) {
      final fid = m.group(0)!;
      if (!seen.add(fid.toLowerCase())) continue;
      final start = max(0, m.start - 400);
      final end = min(text.length, m.end + 400);
      if (end <= start) continue; // حارس دفاعي: start <= end دائماً
      // اختر أقرب اسم حقيقي للـ fid (ليس أول اسم بالنافذة).
      var name = '';
      var bestDist = 1 << 30;
      for (final nm in nameRe.allMatches(text.substring(start, end))) {
        final cand = nm.group(1)!;
        // لا تقبل معرف الميزة أو النصوص الشبيهة بالروابط كاسم.
        if (cand.contains(':') || cand.startsWith('0x')) continue;
        if (!_isRealName(cand) || _looksLikeCssClass(cand)) continue;
        // الاسم يأتي بعد الـ fid مباشرة في حمولة جوجل؛ فضّل ما بعده
        // (والمرشح السابق يُعاقَب حتى لا يُنسب اسم الـ fid السابق).
        final pos = start + nm.start;
        final dist = pos >= m.end ? pos - m.end : (m.start - pos) + 100000;
        if (dist < bestDist) {
          bestDist = dist;
          name = cand;
        }
      }
      if (name.isEmpty) continue;
      out.add({
        'href': 'https://www.google.com/maps/search/' +
            Uri.encodeComponent(fid),
        'aria': name,
        'card': '',
      });
      if (out.length >= 120) break;
    }
    return jsonEncode(out);
  }

  static bool _isRealName(String s) {
    if (s.length < 2 || s.length > 90) return false;
    if (!_letterRe.hasMatch(s)) return false;
    final low = s.toLowerCase();
    if (low == 'null' ||
        low == 'undefined' ||
        low == 'true' ||
        low == 'false') {
      return false;
    }
    if (low.contains('http') || s.contains('@') || s.contains('ChIJ')) {
      return false;
    }
    if (s.contains('=') || low.contains('function') || low.contains('window.')) {
      return false;
    }
    if (_pctRe.hasMatch(s)) return false;
    if (_looksLikeCssClass(s)) return false;
    return true;
  }

  /// Rejects things like "VfPpkd-Djsh7e" or "fontBodyMedium" but keeps real
  /// names such as "KFC", "IKEA", "7-Eleven", "PlayStation".
  static bool _looksLikeCssClass(String s) {
    if (s.contains(' ')) return false;
    if (s.length >= 8 &&
        _cssDashRe.hasMatch(s)) {
      return true;
    }
    if (_cssCamelRe.hasMatch(s)) {
      return true;
    }
    var transitions = 0;
    for (var i = 1; i < s.length; i++) {
      final a = s.codeUnitAt(i - 1);
      final b = s.codeUnitAt(i);
      final lower = a >= 97 && a <= 122;
      final upper = b >= 65 && b <= 90;
      if (lower && upper) transitions++;
    }
    return transitions >= 3 && _tokenRe.hasMatch(s);
  }

  /// The category line is the first short line of the card that is not the
  /// name, a rating, or open/closed info.
  String _categoryFromCard(String card, String name) {
    if (card.isEmpty) return '';
    for (var line in card.split('\n')) {
      line = line.trim();
      if (line.isEmpty || line == name) continue;
      final first = line[0];
      if (first.compareTo('0') >= 0 && first.compareTo('9') <= 0) continue;
      if (isOpenClosedLine(line)) continue;
      if (line.contains('·') || line.length > 40) {
        final part = line.split('·').first.trim();
        if (part.isNotEmpty && part.length <= 40) return part;
        continue;
      }
      return line;
    }
    return '';
  }

  String _firstLine(String s) => s.split('\n').first.trim();
}
