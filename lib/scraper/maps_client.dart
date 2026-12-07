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

  /// يبني القائمة عبر البحث عن معرفات الأماكن (ChIJ...) في صفحة النتائج،
  /// ثم يستخرج حقول كل مكان من محيطه النصي.
  List<Lead> parseHtml(String html) {
    final text = _normalizeEscapes(html);
    final idRe = RegExp(r'ChIJ[\w\-]{8,}');
    final out = <String, Lead>{};

    for (final m in idRe.allMatches(text)) {
      final id = m.group(0)!;
      if (out.containsKey(id)) continue;
      final start = max(0, m.start - 5000);
      final end = min(text.length, m.end + 3000);
      final lead = _fromWindow(text.substring(start, end));
      if (lead != null) {
        lead.placeId = id;
        out[id] = lead;
      }
    }
    if (out.isEmpty) {
      // خطة بديلة: استخراج الأسماء من روابط الأماكن /maps/place/
      final urlRe =
          RegExp(r'/maps/place/([^/]+)/@(-?\d+\.\d+),(-?\d+\.\d+)');
      for (final m in urlRe.allMatches(text)) {
        final name = Uri.decodeComponent(m.group(1)!.replaceAll('+', ' '));
        out[m.group(0)!] = Lead(title: name);
      }
    }
    return out.values.where((l) => l.title.isNotEmpty).toList();
  }

  Lead? _fromWindow(String w) {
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

    var phone = '';
    final pm1 = RegExp(r'"\+(\d{6,15})"').firstMatch(w);
    if (pm1 != null) {
      phone = '+' + pm1.group(1)!;
    } else {
      final pm2 = RegExp(r'[^\d]\+(\d{8,15})[^\d]').firstMatch(w);
      if (pm2 != null) phone = '+' + pm2.group(1)!;
    }

    bool looksLikeName(String s) {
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
      return true;
    }

    final title = pick(looksLikeName);

    final ratingMatch = RegExp(r'([1-5]\.\d{1,2})').firstMatch(w);
    final rating = ratingMatch == null ? '' : ratingMatch.group(1)!;

    final address = pick(
      (s) =>
          RegExp(r'^\d+\s+\S+').hasMatch(s) &&
          s.length > 8 &&
          s.length < 120 &&
          !s.contains('http'),
    );

    final category = pick(
      (s) =>
          s != title &&
          !s.contains('http') &&
          !s.contains('@') &&
          s.length > 3 &&
          s.split(' ').length <= 4 &&
          RegExp(r'^[A-Z][A-Za-z&\- ]+$').hasMatch(s),
    );

    if (title.isEmpty && phone.isEmpty && website.isEmpty) return null;

    return Lead(
      title: title,
      phone: phone,
      website: website,
      category: category,
      address: address,
      rating: rating,
    );
  }
}
