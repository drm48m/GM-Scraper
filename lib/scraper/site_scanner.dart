import 'package:dio/dio.dart';

import '../models/lead.dart';

/// يزور موقع الشركة ويستخرج الإيميلات وروابط السوشال
/// ومؤشرات إعلانات Meta/Google (مثل خيار --tech بالنسخة الأصلية).
class SiteScanner {
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  static final RegExp _emailRe =
      RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}');

  static const List<String> _junk = [
    'example.com',
    'domain.com',
    'sentry',
    'wixpress',
    'schema.org',
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
    '.svg',
    '@2x',
    'no-reply',
    'noreply',
    'godaddy',
    'protection',
  ];

  final Dio _dio;

  SiteScanner()
      : _dio = Dio(
          BaseOptions(
            headers: {
              'User-Agent': _userAgent,
              'Accept': 'text/html,application/xhtml+xml',
            },
            responseType: ResponseType.plain,
            followRedirects: true,
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 25),
          ),
        );

  /// فحص موقع شركة واحدة وملء حقول الـ Lead.
  Future<void> scan(Lead lead,
      {bool withSocials = true, bool withTech = true}) async {
    if (lead.website.trim().isEmpty) {
      lead.fetchStatus = 'no_website';
      return;
    }
    var url = lead.website.trim();
    if (!url.startsWith('http')) {
      url = 'https://' + url;
    }

    try {
      final resp = await _dio.get(url);
      final html = resp.data.toString();
      if (html.length < 300) {
        lead.fetchStatus = 'empty';
        return;
      }
      lead.fetchStatus = 'http';

      final emails = <String>{};
      for (final m in _emailRe.allMatches(html)) {
        final e = m.group(0)!.toLowerCase();
        if (_isOkEmail(e)) emails.add(e);
      }
      lead.emails = emails.take(3).join('; ');

      if (withSocials) {
        lead.instagram = _first(html, r'instagram\.com/[\w.\-]+');
        lead.facebook = _first(html, r'facebook\.com/[\w.\-]+');
        lead.linkedin =
            _first(html, r'linkedin\.com/(?:company|in)/[\w.\-]+');
        lead.tiktok = _first(html, r'tiktok\.com/@[\w.\-]+');
        lead.youtube =
            _first(html, r'youtube\.com/(?:@|c/|channel/)[\w.\-]+');
        lead.x = _first(html, r'(?:twitter|x)\.com/[\w.\-]+');
      }

      if (withTech) {
        lead.fbPixel =
            _yes(html.contains('fbq(') || html.contains('facebook.com/tr'));
        lead.googleAdsTag = _yes(html.contains('googletagmanager.com') ||
            html.contains('gtag(') ||
            html.contains('google_ads'));
        lead.analytics = _yes(html.contains('google-analytics.com') ||
            html.contains('analytics.js') ||
            html.contains('gtag('));
        lead.cms = html.contains('wp-content')
            ? 'WordPress'
            : (html.contains('cdn.shopify.com')
                ? 'Shopify'
                : (html.contains('wix.com') ? 'Wix' : 'other'));
        lead.mobileFriendly = _yes(html.contains('name="viewport"'));
        _score(lead);
      }
    } catch (_) {
      lead.fetchStatus = 'error';
    }
  }

  String _first(String html, String pattern) {
    final m = RegExp(pattern).firstMatch(html);
    return m == null ? '' : m.group(0)!;
  }

  bool _isOkEmail(String e) {
    if (e.length < 6 || e.length > 80) return false;
    for (final j in _junk) {
      if (e.contains(j)) return false;
    }
    return true;
  }

  String _yes(bool b) => b ? 'yes' : 'no';

  /// درجة "السخونة": كلما زادت، احتمال إغلاق الصفقة أعلى.
  void _score(Lead l) {
    var s = 0;
    if (l.emails.isNotEmpty) s += 40;
    if (l.phone.isNotEmpty) s += 15;
    if (l.fbPixel == 'no' && l.googleAdsTag == 'no') s += 25;
    if (l.mobileFriendly == 'no') s += 20;
    l.intentScore = s > 100 ? 100 : s;
  }
}
