import 'package:dio/dio.dart';

import '../models/lead.dart';

/// Reads a business website and extracts emails and social links.
class SiteScanner {
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 12),
    receiveTimeout: const Duration(seconds: 12),
    followRedirects: true,
    maxRedirects: 4,
    headers: {
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/138.0.0.0 Mobile Safari/537.36',
      'Accept': 'text/html,application/xhtml+xml',
      'Accept-Language': 'en,ar;q=0.8',
    },
  ));

  static final RegExp _emailRe =
      RegExp(r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}');
  static final RegExp _mailtoRe =
      RegExp(r'mailto:([^"\x27?\s<>]+)', caseSensitive: false);
  static final RegExp _cfAttrRe = RegExp(r'data-cfemail="([0-9a-fA-F]+)"');
  static final RegExp _cfHrefRe = RegExp(r'email-protection#([0-9a-fA-F]+)');

  static final RegExp _instaRe = RegExp(r'instagram\.com/([\w.\-]+)');
  static final RegExp _fbRe =
      RegExp(r'facebook\.com/(profile\.php\?id=\d+|[\w.\-]+)');
  static final RegExp _inRe =
      RegExp(r'linkedin\.com/((?:company|in|school)/[\w.\-%]+)');
  static final RegExp _tiktokRe = RegExp(r'tiktok\.com/(@[\w.\-]+)');
  static final RegExp _ytRe =
      RegExp(r'youtube\.com/((?:@|c/|channel/|user/)[\w.\-]+)');
  static final RegExp _xRe =
      RegExp(r'(?:(?<![\w.\-])|(?<=www\.))(?:twitter|x)\.com/(\w+)');

  static const Set<String> _instaBlocked = {
    'p', 'explore', 'reel', 'reels', 'accounts', 'about', 'legal',
    'developer', 'stories', 'tv', 'directory', 'web', 'privacy', 'direct',
  };
  static const Set<String> _fbBlocked = {
    'tr', 'sharer', 'sharer.php', 'share', 'share.php', 'plugins', 'dialog',
    'login', 'login.php', 'policy', 'privacy', 'help', 'about', 'ads',
    'business', 'events', 'watch', 'marketplace', 'pages', 'people', 'public',
  };
  static const Set<String> _xBlocked = {
    'intent', 'share', 'home', 'search', 'hashtag', 'i', 'widgets', 'login',
    'privacy', 'tos', 'settings', 'explore', 'sharer', 'status',
  };

  static const List<String> _junkEmail = [
    'sentry', 'wixpress', '@wix.com', 'squarespace', '@shopify.com',
    '@wordpress', '@godaddy', 'example.', 'domain.com', 'yourdomain',
    'youremail', 'your@', 'email@email', 'mysite', 'u003e', 'protection',
    'noreply', 'no-reply', 'donotreply', 'test@', '.png', '.jpg', '.jpeg',
    '.gif', '.svg', '.webp',
  ];
  static const Set<String> _badTlds = {
    'png', 'jpg', 'jpeg', 'gif', 'svg', 'webp', 'js', 'css', 'ico', 'woff',
    'woff2', 'ttf', 'otf', 'eot', 'map', 'json', 'html', 'php', 'pdf', 'mp4',
    'avif',
  };

  /// Scans the lead's website (home + contact/about pages).
  Future<void> scan(Lead lead, {bool withSocials = true}) async {
    var site = lead.website.trim();
    if (site.isEmpty) {
      lead.fetchStatus = 'no_website';
      return;
    }
    while (site.endsWith('/')) {
      site = site.substring(0, site.length - 1);
    }
    final hasScheme = site.startsWith('http://') || site.startsWith('https://');
    final bases = hasScheme ? [site] : ['https://$site', 'http://$site'];
    final host = _hostOf(site);
    if (_isPrivateHost(host)) {
      // A redirect chain or a bad scrape can point at localhost / the LAN.
      // Fetching it wastes 12s per place and can hit the router's admin page.
      lead.fetchStatus = 'error';
      return;
    }
    final emails = <String, bool>{};

    String? working;
    for (final b in bases) {
      if (!_isSafeUrl(b)) continue;
      try {
        final resp = await _dio.get(
          b,
          options: Options(
            followRedirects: true,
            maxRedirects: 4,
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        final html = resp.data.toString();
        if (html.length < 300) continue;
        working = b;
        _collect(html, lead, emails, withSocials: withSocials);
        break;
      } catch (_) {}
    }
    if (working == null) {
      lead.fetchStatus = 'error';
      return;
    }
    lead.fetchStatus = 'http';

    if (emails.length < 2) {
      for (final p in const ['/contact', '/contact-us', '/about', '/about-us']) {
        if (!_isSafeUrl('$working$p')) continue;
        try {
          final resp = await _dio.get(
            '$working$p',
            options: Options(
              followRedirects: true,
              maxRedirects: 4,
              validateStatus: (s) => s != null && s < 400,
            ),
          );
          final html = resp.data.toString();
          if (html.length >= 300) {
            _collect(html, lead, emails, withSocials: withSocials);
          }
          if (emails.length >= 2) break;
        } catch (_) {}
        await Future.delayed(const Duration(milliseconds: 300));
      }
    }
    lead.emails = _pick(emails, host);
    lead.updateScore();
  }

  /// Used for HTML coming from a rendered (JavaScript) page.
  void collectFromHtml(String html, Lead lead, {bool withSocials = true}) {
    final emails = <String, bool>{};
    for (final e in lead.emails.split(';')) {
      final t = e.trim().toLowerCase();
      if (t.isNotEmpty) emails[t] = false;
    }
    _collect(html, lead, emails, withSocials: withSocials);
    lead.emails = _pick(emails, _hostOf(lead.website));
  }

  // ----------------------------------------------------------- internals ----

  void _collect(String html, Lead lead, Map<String, bool> emails,
      {required bool withSocials}) {
    final prepared = _prep(html);

    for (final m in _mailtoRe.allMatches(prepared)) {
      var e = m.group(1)!;
      try {
        e = Uri.decodeComponent(e);
      } catch (_) {}
      e = e.toLowerCase().trim();
      if (_isOkEmail(e)) emails[e] = true;
    }
    for (final re in [_cfAttrRe, _cfHrefRe]) {
      for (final m in re.allMatches(html)) {
        final e = _decodeCf(m.group(1)!)?.toLowerCase().trim();
        if (e != null && _isOkEmail(e)) emails[e] = true;
      }
    }
    for (final m in _emailRe.allMatches(prepared)) {
      final e = m.group(0)!.toLowerCase();
      if (_isOkEmail(e) && !emails.containsKey(e)) emails[e] = false;
    }

    if (!withSocials) return;
    if (lead.instagram.isEmpty) {
      lead.instagram = _first(html, _instaRe, _instaBlocked);
    }
    if (lead.facebook.isEmpty) {
      lead.facebook = _first(html, _fbRe, _fbBlocked);
    }
    if (lead.linkedin.isEmpty) lead.linkedin = _first(html, _inRe, const {});
    if (lead.tiktok.isEmpty) lead.tiktok = _first(html, _tiktokRe, const {});
    if (lead.youtube.isEmpty) lead.youtube = _first(html, _ytRe, const {});
    if (lead.x.isEmpty) lead.x = _first(html, _xRe, _xBlocked);
  }

  String _prep(String html) {
    return html
        .replaceAll(RegExp(r'\\u[0-9a-fA-F]{4}'), ' ')
        .replaceAll(RegExp(r'\\x[0-9a-fA-F]{2}'), ' ')
        .replaceAll('&#64;', '@')
        .replaceAll('&#x40;', '@')
        .replaceAll('&commat;', '@')
        .replaceAll('%40', '@');
  }

  String? _decodeCf(String hex) {
    if (hex.length < 4 || hex.length.isOdd) return null;
    try {
      final key = int.parse(hex.substring(0, 2), radix: 16);
      final sb = StringBuffer();
      for (var i = 2; i < hex.length; i += 2) {
        sb.writeCharCode(int.parse(hex.substring(i, i + 2), radix: 16) ^ key);
      }
      return sb.toString();
    } catch (_) {
      return null;
    }
  }

  bool _isOkEmail(String e) {
    if (e.length < 6 || e.length > 80) return false;
    if (!e.contains('@')) return false;
    for (final j in _junkEmail) {
      if (e.contains(j)) return false;
    }
    final tld = e.split('.').last;
    if (_badTlds.contains(tld)) return false;
    return true;
  }

  String _first(String html, RegExp re, Set<String> blocked) {
    for (final m in re.allMatches(html)) {
      final full = m.group(0)!;
      if (_isTemplateLink(full)) continue;
      final seg = (m.groupCount >= 1 ? (m.group(1) ?? '') : '').toLowerCase();
      if (blocked.contains(seg)) continue;
      return 'https://$full';
    }
    return '';
  }

  bool _isTemplateLink(String s) {
    final l = s.toLowerCase();
    const bad = [
      'wix.com', 'wordpress', 'squarespace', 'shopify', 'template', 'theme',
      'yourpage', 'yourname', 'username', 'example', 'author', 'developer',
    ];
    for (final b in bad) {
      if (l.contains(b)) return true;
    }
    return false;
  }

  String _hostOf(String site) {
    var s = site.toLowerCase().replaceFirst(RegExp(r'^https?://'), '');
    s = s.split('/').first.split('?').first;
    if (s.contains('@')) s = s.split('@').last;
    if (s.startsWith('www.')) s = s.substring(4);
    return s;
  }

  /// Blocks localhost, private ranges and link-local addresses (SSRF guard).
  /// A company site that redirects to `192.168.1.1` would otherwise hang for
  /// 12 seconds per lead.
  bool _isPrivateHost(String host) {
    if (host.isEmpty) return true;
    final h = host.toLowerCase();
    if (h == 'localhost' || h == '127.0.0.1' || h.endsWith('.localhost')) {
      return true;
    }
    if (h == '0.0.0.0' || h == '[::1]' || h == '::1') return true;
    final parts = h.split('.');
    if (parts.length == 4) {
      final n = parts.map(int.tryParse).toList();
      if (n.every((e) => e != null)) {
        final a = n[0]!, b = n[1]!;
        if (a == 10) return true;
        if (a == 127) return true;
        if (a == 192 && b == 168) return true;
        if (a == 172 && b >= 16 && b <= 31) return true;
        if (a == 169 && b == 254) return true;
        if (a == 0) return true;
        if (a >= 224) return true;
      }
    }
    return false;
  }

  bool _isSafeUrl(String url) {
    try {
      final u = Uri.parse(url);
      if (u.scheme != 'http' && u.scheme != 'https') return false;
      return !_isPrivateHost(u.host);
    } catch (_) {
      return false;
    }
  }

  /// Best 3 emails: mailto links and same-domain addresses first.
  String _pick(Map<String, bool> emails, String host) {
    final list = emails.entries.toList();
    final idx = <String, int>{
      for (var i = 0; i < list.length; i++) list[i].key: i,
    };
    int rank(MapEntry<String, bool> e) {
      final domain = e.key.split('@').last;
      final same = host.isNotEmpty &&
          (domain.endsWith(host) || host.endsWith(domain));
      return (same ? 0 : 2) + (e.value ? 0 : 1);
    }

    list.sort((a, b) {
      final c = rank(a).compareTo(rank(b));
      return c != 0 ? c : idx[a.key]!.compareTo(idx[b.key]!);
    });
    return list.take(3).map((e) => e.key).join('; ');
  }
}
