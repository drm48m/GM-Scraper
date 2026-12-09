import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../models/lead.dart';

/// يُرمى عندما تعيد جوجل صفحة حظر مؤقت (rate limit / CAPTCHA).
class RateLimitedException implements Exception {
  final String message;

  const RateLimitedException([
    this.message = 'Google returned a rate-limit page. Slow down and retry later.',
  ]);

  @override
  String toString() => message;
}

/// نتيجة البحث + معلومات تشخيصية (للتصحيح عند صفر نتائج).
class ScrapeOutcome {
  final List<Lead> leads;
  final String pageType;
  final String debugSummary;

  const ScrapeOutcome({
    required this.leads,
    required this.pageType,
    required this.debugSummary,
  });
}

/// قلب التطبيق: يجلب نتائج البحث من واجهة Google Maps الويب
/// ويحوّلها إلى قائمة Leads بدون أي API key.
class MapsClient {
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  final Dio _dio;
  final Duration delay;

  MapsClient({this.delay = const Duration(milliseconds: 900)})
      : _dio = Dio(
          BaseOptions(
            headers: {
              'User-Agent': _userAgent,
              'Accept-Language': 'en-US,en;q=0.9',
              'Accept':
                  'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
              'Cookie':
                  'CONSENT=YES+cb.20240301-08-p0.en+FX+667; SOCS=CAI',
            },
            responseType: ResponseType.plain,
            followRedirects: true,
            connectTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(seconds: 35),
          ),
        );

  /// تحويل اسم مدينة إلى إحداثيات عبر Nominatim (مجاني وبدون مفتاح).
  Future<List<double>?> geocode(String city) async {
    final dio = Dio(
      BaseOptions(
        headers: {'User-Agent': 'MapsLeadKit/1.0 (Flutter lead app)'},
        responseType: ResponseType.json,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    final resp = await dio.get(
      'https://nominatim.openstreetmap.org/search',
      queryParameters: {'q': city, 'format': 'json', 'limit': 1},
    );
    final list = resp.data as List;
    if (list.isEmpty) return null;
    return [
      double.parse(list[0]['lat'].toString()),
      double.parse(list[0]['lon'].toString()),
    ];
  }

  static String buildSearchUrl(String query, {double? lat, double? lng}) {
    final q = Uri.encodeComponent(query);
    var url = 'https://www.google.com/maps/search/' + q + '?hl=en&gl=us';
    if (lat != null && lng != null) {
      url = url +
          '&center=' +
          lat.toString() +
          '%2C' +
          lng.toString() +
          '&z=13';
    }
    return url;
  }

  /// صفحة نتائج بحث واحدة -> نتائج + تشخيص.
  Future<ScrapeOutcome> search(String query, {double? lat, double? lng}) async {
    final url = buildSearchUrl(query, lat: lat, lng: lng);
    final resp = await _dio.get(url);
    final html = resp.data.toString();

    if (html.contains('unusual traffic') ||
        html.contains('/sorry/') ||
        html.contains('CAPTCHA')) {
      throw const RateLimitedException();
    }

    await Future.delayed(delay);

    if (html.contains('Before you continue') ||
        html.contains('consent.google.com')) {
      return ScrapeOutcome(
        leads: const [],
        pageType: 'consent',
        debugSummary: 'consent page | length=' + html.length.toString(),
      );
    }

    if (html.contains('must be an empty page') ||
        html.contains('no_javascript')) {
      return const ScrapeOutcome(
        leads: [],
        pageType: 'no-js',
        debugSummary:
            'Google returned a no-JavaScript shell page (HTTP search cannot work)',
      );
    }

    final leads = parseHtml(html);
    final normalized = _normalizeEscapes(html);
    final chij = RegExp(r'ChIJ[\w\-]{8,}').allMatches(normalized).length;
    final placeUrls = RegExp(r'/maps/place/').allMatches(normalized).length;
    final tailLen = normalized.length < 400 ? 0 : normalized.length - 400;
    final summary = 'length=' +
        html.length.toString() +
        ' | ChIJ=' +
        chij.toString() +
        ' | placeUrls=' +
        placeUrls.toString() +
        ' | leads=' +
        leads.length.toString() +
        '\n tail: ' +
        normalized.substring(tailLen);
    return ScrapeOutcome(
      leads: leads,
      pageType: leads.isEmpty ? 'no-data' : 'ok',
      debugSummary: summary,
    );
  }

  String _normalizeEscapes(String s) {
    return s
        .replaceAll(r'\/', '/')
        .replaceAll(r'\"', '"')
        .replaceAll(r'\u0022', '"')
        .replaceAll(r'\x22', '"')
        .replaceAll(r'\u0027', "'")
        .replaceAll(r'\x27', "'")
        .replaceAll(r'\u003d', '=')
        .replaceAll(r'\x3d', '=')
        .replaceAll(r'\u0026', '&')
        .replaceAll(r'\x26', '&');
  }

  /// يستخرج الأماكن من صفحة النتائج المحمّلة.
  /// المصدر الأساسي: روابط /maps/place/ (أسماء حقيقية من جوجل)،
  /// والمساعد: معرفات ChIJ مع فلترة صارمة ضد الرموز العشوائية.
  List<Lead> parseHtml(String html) {
    final text = _normalizeEscapes(html);
    final out = <String, Lead>{};

    final urlRe = RegExp(r'/maps/place/([^/?]+)/@(-?\d+\.\d+),(-?\d+\.\d+)');
    for (final m in urlRe.allMatches(text)) {
      var name = m.group(1)!.replaceAll('+', ' ').replaceAll('%20', ' ');
      try {
        name = Uri.decodeComponent(name);
      } catch (_) {}
      name = name.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (!_isRealName(name)) continue;
      final key = name.toLowerCase() + '|' + m.group(2)! + ',' + m.group(3)!;
      if (out.containsKey(key)) continue;
      final start = max(0, m.start - 2500);
      final end = min(text.length, m.end + 2500);
      final lead = _fromWindow(text.substring(start, end));
      if (lead == null) continue;
      lead.title = name;
      lead.placeId = key;
      out[key] = lead;
    }

    if (out.isEmpty) {
      // خطة بديلة: روابط الأماكن في HTML الخام (تعمل حتى لو فشل جافاسكربت)
      final rawRe = RegExp(r'href="([^"]*/maps/place/[^"]+)"');
      final slugRe = RegExp(r'/maps/place/([^/?"]+)');
      for (final m in rawRe.allMatches(text)) {
        final href = m.group(1)!;
        final sm = slugRe.firstMatch(href);
        if (sm == null) continue;
        var name = sm.group(1)!.replaceAll('+', ' ');
        try {
          name = Uri.decodeComponent(name);
        } catch (_) {}
        name = name.trim().replaceAll(RegExp(r'\s+'), ' ');
        if (!_isRealName(name)) continue;
        final key = name.toLowerCase() + '|' + href;
        if (out.containsKey(key)) continue;
        out[key] = Lead(title: name, placeId: href);
      }
    }

    if (out.isEmpty) {
      final idRe = RegExp(r'ChIJ[\w\-]{8,}');
      for (final m in idRe.allMatches(text)) {
        final id = m.group(0)!;
        if (out.containsKey(id)) continue;
        final start = max(0, m.start - 5000);
        final end = min(text.length, m.end + 3000);
        final lead = _fromWindow(text.substring(start, end));
        if (lead != null && _isRealName(lead.title)) {
          lead.placeId = id;
          out[id] = lead;
        }
      }
    }

    return out.values.where((l) => l.title.isNotEmpty).toList();
  }

  /// المصدر الموثوق الوحيد للأسماء: روابط الأماكن + aria-label من الصفحة المحمّلة.
  List<Lead> parseLinks(String linksJson, String html) {
    List<dynamic> list;
    try {
      list = jsonDecode(linksJson) as List<dynamic>;
    } catch (_) {
      return const [];
    }
    final text = _normalizeEscapes(html);
    final out = <String, Lead>{};

    for (final item in list) {
      final map = item is Map ? item : const {};
      final href = map['href'].toString();
      final card = map['card'].toString();
      var name = map['aria'].toString().trim();
      double? lat;
      double? lng;
      final m = RegExp(r'/maps/place/([^/?]+)/@(-?\d+\.\d+),(-?\d+\.\d+)')
          .firstMatch(href);
      if (m != null) {
        lat = double.tryParse(m.group(2)!);
        lng = double.tryParse(m.group(3)!);
        if (name.isEmpty) {
          name = m.group(1)!.replaceAll('+', ' ');
          try {
            name = Uri.decodeComponent(name);
          } catch (_) {}
          name = name.trim().replaceAll(RegExp(r'\s+'), ' ');
        }
      }
      if (!_isRealName(name)) continue;
      final key = name.toLowerCase() +
          '|' +
          (lat == null ? href : lat.toString() + ',' + lng.toString());
      if (out.containsKey(key)) continue;

      // إثراء الحقول من محيط الاسم في الصفحة
      var lead = Lead();
      final idx = text.indexOf(name);
      if (idx >= 0) {
        final start = max(0, idx - 2500);
        final end = min(text.length, idx + 2500);
        lead = _fromWindow(text.substring(start, end)) ?? Lead();
      }
      lead.title = name;
      lead.placeId = href;
      final cardCat = _categoryFromCard(card, name);
      if (cardCat.isNotEmpty) lead.category = cardCat;
      out[key] = lead;
    }
    return out.values.toList();
  }

  /// كشف أسماء كلاسات CSS مثل VfPpkd-Djsh7e / MFHMle.
  bool _looksLikeCssClass(String s) {
    if (s.contains(' ')) return false;
    if (s.contains('-') && RegExp(r'\d').hasMatch(s)) return true;
    var upper = 0;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch.toUpperCase() == ch && ch.toLowerCase() != ch) upper++;
    }
    return upper >= 3;
  }

  /// التصنيف الحقيقي من نص بطاقة النتيجة (سطر بعد الاسم).
  String _categoryFromCard(String card, String name) {
    final lines = card.split('\n');
    for (final raw in lines) {
      final s = raw.trim();
      if (s.isEmpty || s == name) continue;
      if (s.startsWith('(') || s.startsWith('+')) continue;
      final first = s[0];
      if (first.compareTo('0') >= 0 && first.compareTo('9') <= 0) continue;
      if (s.contains('Open') || s.contains('Closes') || s.contains('⋅')) continue;
      if (s.length < 3 || s.length > 40) continue;
      return s;
    }
    return '';
  }

  /// فلترة الأسماء الوهمية: الرموز العشوائية والقيم المنطقية والنصوص المولدة.
  bool _isRealName(String s) {
    if (s.length < 3 || s.length > 90) return false;
    if (s.contains('http') || s.contains('@') || s.contains('ChIJ')) {
      return false;
    }
    if (RegExp(r'^\d').hasMatch(s)) return false;
    if (!RegExp(r'[A-Za-z\u0600-\u06FF]').hasMatch(s)) return false;
    if (s.contains('=') || s.contains('%') || s.contains('function')) {
      return false;
    }
    if (s.contains('window.') || s.contains('null')) return false;
    if (_looksLikeCssClass(s)) return false;
    if (s.contains('fontBody') || s.contains('BodyMedium')) return false;
    final lower = s.toLowerCase();
    const junk = ['true', 'false', 'undefined', 'not available'];
    for (final j in junk) {
      if (lower == j) return false;
    }
    return true;
  }

  Lead? _fromWindow(String w) {
    var phone = '';
    final ph = RegExp(r'\+\d[\d\s\-()]{7,20}\d').firstMatch(w);
    if (ph != null) phone = ph.group(0)!.trim();

    var rating = '';
    var reviews = '';
    final rr = RegExp(r'([0-5]\.\d)\s*stars?\s*([\d,]+)\s*Reviews?',
            caseSensitive: false)
        .firstMatch(w);
    if (rr != null) {
      rating = rr.group(1)!;
      reviews = rr.group(2)!;
    } else {
      final r2 = RegExp(r'[^0-9.]([0-5]\.\d)[^0-9]').firstMatch(w);
      if (r2 != null) {
        final val = double.tryParse(r2.group(1)!);
        if (val != null && val <= 5.0) rating = r2.group(1)!;
      }
    }

    final strings = RegExp(r'"([^"\\]{2,160})"')
        .allMatches(w)
        .map((m) => m.group(1)!)
        .toList();

    String pick(bool Function(String) test) {
      for (final s in strings) {
        if (test(s)) return s;
      }
      return '';
    }

    final website = pick(
      (s) =>
          (s.startsWith('http') ||
              s.startsWith('//') ||
              s.startsWith('www.')) &&
          !s.contains('google') &&
          !s.contains('gstatic') &&
          !s.contains('ggpht') &&
          !s.contains('schema.org'),
    );

    final address = pick(
      (s) =>
          RegExp(r'^\d+\s+\S+').hasMatch(s) &&
          s.length > 8 &&
          s.length < 120 &&
          !s.contains('http'),
    );

    final title = pick((s) => _isRealName(s));

    bool notAttribute(String s) {
      const blocked = [
        'wheelchair',
        'accessible',
        'entrance',
        'identifies',
        'delivery',
        'takeout',
        'dine-in',
        'curbside',
        'appointment',
        'women-owned',
        'online estimates',
        'accepts',
        'payments',
      ];
      final l = s.toLowerCase();
      for (final b in blocked) {
        if (l.contains(b)) return false;
      }
      return true;
    }

    final category = pick(
      (s) =>
          _isRealName(s) &&
          notAttribute(s) &&
          s != title &&
          !s.contains('http') &&
          s.split(' ').length <= 4 &&
          RegExp(r'^[A-Z][A-Za-z&\- ]+$').hasMatch(s),
    );

    return Lead(
      title: title,
      phone: phone,
      website: website,
      category: category,
      address: address,
      rating: rating,
      reviewCount: reviews,
    );
  }
}