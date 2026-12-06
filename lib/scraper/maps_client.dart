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

  /// صفحة نتائج بحث واحدة -> قائمة Leads.
  Future<List<Lead>> search(String query, {double? lat, double? lng}) async {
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

    final resp = await _dio.get(url);
    final html = resp.data.toString();

    if (html.contains('unusual traffic') ||
        html.contains('/sorry/') ||
        html.contains('CAPTCHA')) {
      throw const RateLimitedException();
    }

    await Future.delayed(delay);
    return _parse(html);
  }

  String _unescape(String s) {
    return s
        .replaceAll(r'\/', '/')
        .replaceAll(r'\"', '"')
        .replaceAll(r'\u003d', '=')
        .replaceAll(r'\u0026', '&');
  }

  /// يبني القائمة عبر البحث عن معرفات الأماكن (ChIJ...) في صفحة النتائج،
  /// ثم يستخرج حقول كل مكان من محيطه النصي.
  List<Lead> _parse(String html) {
    final text = _unescape(html);
    final idRe = RegExp(r'"(ChIJ[\w\-]{8,})"');
    final out = <String, Lead>{};

    for (final m in idRe.allMatches(text)) {
      final id = m.group(1)!;
      if (out.containsKey(id)) continue;
      final start = max(0, m.start - 5000);
      final end = min(text.length, m.end + 3000);
      final lead = _fromWindow(text.substring(start, end));
      if (lead != null) {
        lead.placeId = id;
        out[id] = lead;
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
          (s.startsWith('http') || s.startsWith('//')) &&
          !s.contains('google') &&
          !s.contains('gstatic') &&
          !s.contains('ggpht') &&
          !s.contains('schema.org'),
    );

    final phoneMatch = RegExp(r'"(\+\d{6,15})"').firstMatch(w);
    final phone = phoneMatch == null ? '' : phoneMatch.group(1)!;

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
