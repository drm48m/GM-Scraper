import 'package:dio/dio.dart';

import '../models/lead.dart';

/// يزور مواقع الشركات ويستخرج الإيميلات وروابط السوشال
/// ومؤشرات إعلانات Meta/Google — فحص عميق بصفحات متعددة.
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

  /// فحص عميق: الصفحة الرئيسية + صفحات الاتصال و"عن الشركة".
  Future<void> scan(Lead lead,
      {bool withSocials = true, bool withTech = true}) async {
    if (lead.website.trim().isEmpty) {
      lead.fetchStatus = 'no_website';
      return;
    }
    var base = lead.website.trim();
    if (!base.startsWith('http')) base = 'https://' + base;
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }

    final emails = <String>{};
    var anyPage = false;
    const paths = ['', '/contact', '/contact-us', '/about', '/about-us'];
    for (final p in paths) {
      try {
        final resp = await _dio.get(base + p);
        final html = resp.data.toString();
        if (html.length < 300) continue;
        anyPage = true;
        lead.fetchStatus = 'http';
        _collect(html, lead, emails,
            withSocials: withSocials, withTech: withTech);
        if (emails.length >= 2) break;
        await Future.delayed(const Duration(milliseconds: 400));
      } catch (_) {}
    }
    if (!anyPage) lead.fetchStatus = 'error';
    if (emails.isNotEmpty) {
      lead.emails = emails.take(3).join('; ');
    }
    if (withTech) _score(lead);
  }

  /// استخراج من HTML جاهز (يُستخدم مع محرك WebView أيضاً).
  void collectFromHtml(String html, Lead lead,
      {bool withSocials = true, bool withTech = true}) {
    final emails = <String>{};
    if (lead.emails.isNotEmpty) {
      for (final e in lead.emails.split(';')) {
        final v = e.trim();
        if (v.isNotEmpty) emails.add(v);
      }
    }
    _collect(html, lead, emails,
        withSocials: withSocials, withTech: withTech);
    lead.emails = emails.take(3).join('; ');
    if (withTech) _score(lead);
  }

  void _collect(String html, Lead lead, Set<String> emails,
      {bool withSocials = true, bool withTech = true}) {
    for (final m in _emailRe.allMatches(html)) {
      final e = m.group(0)!.toLowerCase();
      if (_isOkEmail(e)) emails.add(e);
    }
    if (withSocials) {
      if (lead.instagram.isEmpty) {
        lead.instagram = _first(html, r'instagram\.com/[\w.\-]+');
      }
      if (lead.facebook.isEmpty) {
        lead.facebook = _first(html, r'facebook\.com/[\w.\-]+');
      }
      if (lead.linkedin.isEmpty) {
        lead.linkedin =
            _first(html, r'linkedin\.com/(?:company|in)/[\w.\-]+');
      }
      if (lead.tiktok.isEmpty) {
        lead.tiktok = _first(html, r'tiktok\.com/@[\w.\-]+');
      }
      if (lead.youtube.isEmpty) {
        lead.youtube =
            _first(html, r'youtube\.com/(?:@|c/|channel/)[\w.\-]+');
      }
      if (lead.x.isEmpty) {
        lead.x = _first(html, r'(?:twitter|x)\.com/[\w.\-]+');
      }
    }
    if (withTech) {
      if (lead.fbPixel.isEmpty || lead.fbPixel == 'no') {
        lead.fbPixel =
            _yes(html.contains('fbq(') || html.contains('facebook.com/tr'));
      }
      if (lead.googleAdsTag.isEmpty || lead.googleAdsTag == 'no') {
        lead.googleAdsTag = _yes(html.contains('googletagmanager.com') ||
            html.contains('gtag(') ||
            html.contains('google_ads'));
      }
      if (lead.analytics.isEmpty || lead.analytics == 'no') {
        lead.analytics = _yes(html.contains('google-analytics.com') ||
            html.contains('analytics.js') ||
            html.contains('gtag('));
      }
      if (lead.cms.isEmpty || lead.cms == 'other') {
        lead.cms = html.contains('wp-content')
            ? 'WordPress'
            : (html.contains('cdn.shopify.com')
                ? 'Shopify'
                : (html.contains('wix.com') ? 'Wix' : 'other'));
      }
      if (lead.mobileFriendly.isEmpty || lead.mobileFriendly == 'no') {
        lead.mobileFriendly = _yes(html.contains('name="viewport"'));
      }
    }
  }

  String _first(String html, String pattern) {
    for (final m in RegExp(pattern).allMatches(html)) {
      final v = m.group(0)!;
      if (_isTemplateLink(v)) continue;
      return v;
    }
    return '';
  }

  /// استبعاد روابط القوالب والمطورين (ليست حسابات الشركة).
  bool _isTemplateLink(String u) {
    const bad = [
      'theme',
      'author',
      'developer',
      'wordpress.org',
      'wix.com',
      'godaddy',
      'template',
      '/plugins/',
      '/users/',
    ];
    final l = u.toLowerCase();
    for (final b in bad) {
      if (l.contains(b)) return true;
    }
    return false;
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
