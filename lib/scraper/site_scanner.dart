import 'dart:io';

import 'package:dio/dio.dart';

import '../core/email_heuristics.dart';
import '../core/selectors.dart';
import '../core/whatsapp_utils.dart';
import '../models/lead.dart';

/// Reads a business website and extracts emails and social links.
class SiteScanner {
  SiteScanner({Future<(String?, String)> Function(String url)? fetcher})
      : _fetcher = fetcher;

  /// بديل الجلب للاختبارات بدون شبكة؛ إن كان null يُستخدم الجلب الحقيقي.
  final Future<(String?, String)> Function(String url)? _fetcher;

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

  /// مفتاح موحّد للرابط (مراجعة 2026-12) #2: يمنع فتح نفس الصفحة مرتين
  /// بصيغ مختلفة (www، شرطة أخيرة، http مقابل https).
  static String normalizeTargetKey(String url) {
    var u = url.trim();
    try {
      final uri = Uri.parse(u);
      if (uri.hasScheme) {
        final host =
            uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
        var path = uri.path.replaceAll(RegExp(r'/+'), '/');
        while (path.endsWith('/')) {
          path = path.substring(0, path.length - 1);
        }
        return 'https://' + host + path + (uri.hasQuery ? '?' + uri.query : '');
      }
    } catch (_) {}
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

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
  static final RegExp _waMeRe = RegExp(r'wa\.me/(\d{7,15})');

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

  /// إيميلات معروفة مسبقاً تُزرع قبل الجمع حتى لا تُمسح عند إعادة الفحص
  /// (بند 3 — قابلة للاختبار بدون شبكة).
  static Map<String, bool> seedEmails(String existing) {
    final out = <String, bool>{};
    for (final e in existing.split(';')) {
      final t = e.trim().toLowerCase();
      if (t.isNotEmpty) out[t] = false;
    }
    return out;
  }

  Future<void> scan(Lead lead, {bool withSocials = true}) async {
    lead.scanNote = '';
    var site = lead.website.trim();
    if (site.isEmpty) {
      // M7/الخطأ 2: لا تُعلَّم "بدون موقع" إلا إذا جُمعت تفاصيلها فعلاً —
      // وإلا تبقى فارغة لتُفحص لاحقاً عند وصول الموقع.
      if (lead.detailsDone) lead.fetchStatus = 'no_website';
      return;
    }
    while (site.endsWith('/')) {
      site = site.substring(0, site.length - 1);
    }
    final hasScheme = site.startsWith('http://') || site.startsWith('https://');
    final bases = hasScheme ? [site] : ['https://$site', 'http://$site'];
    final host = _hostOf(site);
    if (isPrivateHost(host)) {
      // A redirect chain or a bad scrape can point at localhost / the LAN.
      // Fetching it wastes 12s per place and can hit the router's admin page.
      lead.fetchStatus = 'error';
      lead.scanNote = 'host-خاص';
      return;
    }
    // إيميلات معروفة مسبقاً لا تُمسح عند إعادة الفحص (بند 5.2) — نفس
    // منطق collectFromHtml (بند 3: seedEmails قابلة للاختبار).
    final emails = seedEmails(lead.emails);
    final pinned = emails.keys.toSet();

    String? working;
    String homepage = '';
    var homeErr = 'خطأ';
    for (final b in bases) {
      try {
        final res = await _fetch(b);
        final html = res.$1;
        if (res.$2.isNotEmpty) homeErr = res.$2;
        if (html == null || html.length < 300) {
          if (html != null) homeErr = 'قصيرة';
          continue;
        }
        working = b;
        homepage = html;
        _collect(html, lead, emails, withSocials: withSocials);
        break;
      } catch (_) {}
    }
    if (working == null) {
      lead.fetchStatus = 'error';
      lead.scanNote = homeErr;
      return;
    }

    var pagesTried = 1;
    var pagesOk = 1;
    // TASK CARD #12 + أمر المستخدم: تُفتح كل صفحات التواصل المرشحة
    // وتُجمع منها كل الإيميلات — بلا شرط وبلا break.
    {
      final candidates = <String>[];
      // M7/الخطأ 11: يُفحص نص الزر + الرابط بعد فك الترميز (الروابط العربية
      // مرمّزة بالمئة) + صيغة Uri.resolve للروابط النسبية.
      final linkRe = RegExp(
          r'<a\b[^>]*?href="([^"]+)"[^>]*?>([\s\S]{0,120}?)</a>',
          caseSensitive: false);
      for (final m in linkRe.allMatches(homepage)) {
        final href = m.group(1)!;
        final text = m.groupCount >= 2 ? (m.group(2) ?? '') : '';
        final decoded = _decodeHref(href);
        final hay = (decoded + ' ' + href + ' ' + text).toLowerCase();
        // المطابقة تشمل الصيغ المرمّزة بالمئة مباشرة — فلا يفوتنا رابط
        // عربي حتى لو اختلف سلوك فك الترميز.
        final encoded = (href + ' ' + text).toLowerCase();
        if (hay.contains('contact') ||
            hay.contains('اتصل') ||
            hay.contains('تواصل') ||
            encoded.contains('%d8%aa%d9%88%d8%a7%d8%b5%d9%84') ||
            encoded.contains('%d8%a7%d8%aa%d8%b5%d9%84')) {
          if (href.startsWith('http') || href.startsWith('/')) {
            candidates.add(href);
          } else {
            // إصلاح (2026-12-29): مسار نسبي — resolve فقط. اللصق المباشر
            // كان يكرر المسار (clinic.com/ar + ar/contact ← ar/ar/ar = 404).
            try {
              candidates.add(
                  Uri.parse(working ?? '').resolve(href).toString());
            } catch (_) {
              candidates.add(href);
            }
          }
        }
      }
      candidates.addAll(const [
        '/contact',
        '/contact-us',
        '/about',
        '/about-us',
        '/contact.html',
        '/contactus',
        '/%D8%A7%D8%AA%D8%B5%D9%84-%D8%A8%D9%86%D8%A7',
        '/%D8%AA%D9%88%D8%A7%D8%B5%D9%84-%D9%85%D8%B9%D9%86%D8%A7',
      ]);
      final openedTargets = <String>{};
      for (final p in candidates) {
        final target = p.startsWith('http')
            ? p
            : (Uri.tryParse(working)?.resolve(p)?.toString() ??
                (p.startsWith('/') ? '$working$p' : '$working/' + p));
        // مراجعة (2026-12) #2: مفتاح موحّد — نفس الصفحة بروابط مختلفة
        // (www / شرطة أخيرة / http مقابل https) تُفتح مرة واحدة فقط.
        if (!openedTargets.add(normalizeTargetKey(target))) {
          continue;
        }
        try {
          final res = await _fetch(target);
          pagesTried++;
          final html = res.$1;
          if (html != null && html.length >= 300) {
            pagesOk++;
            _collect(html, lead, emails, withSocials: withSocials);
          }
          // TASK CARD #12: لا توقف — تُجمع كل الإيميلات من كل الصفحات
        } catch (_) {}
        await Future.delayed(const Duration(milliseconds: 300));
      }
    }
    // M7/الخطأ 13: تُكتب الحالة بعد الفحص كاملاً — إغلاق مفاجئ لا يعلّم
    // شركة "فُحصت" وهي لم تكتمل بعد.
    lead.fetchStatus = 'http';
    lead.scanNote =
        'صفحات: ' + pagesOk.toString() + '/' + pagesTried.toString();
    lead.emails = _pick(emails, host, pinned);
    if (lead.whatsapp.isEmpty) lead.whatsapp = whatsappDigits(lead.phone);
    _setEmailMeta(lead);
    lead.updateScore();
  }

  /// Used for HTML coming from a rendered (JavaScript) page.
  void collectFromHtml(String html, Lead lead, {bool withSocials = true}) {
    final emails = seedEmails(lead.emails);
    final pinned = emails.keys.toSet();
    _collect(html, lead, emails, withSocials: withSocials);
    lead.emails = _pick(emails, _hostOf(lead.website), pinned);
    if (lead.whatsapp.isEmpty) lead.whatsapp = whatsappDigits(lead.phone);
    _setEmailMeta(lead);
  }

  // ----------------------------------------------------------- internals ----

  void _collect(String html, Lead lead, Map<String, bool> emails,
      {required bool withSocials}) {
    html = _deobfuscate(html);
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
    // R4b: رقم واتساب من روابط wa.me بموقع الشركة.
    if (lead.whatsapp.isEmpty) {
      final w = _waMeRe.firstMatch(html);
      if (w != null) lead.whatsapp = w.group(1)!;
    }
  }

  String _prep(String html) {
    var out = html
        .replaceAll('&#64;', '@')
        .replaceAll('&#x40;', '@')
        .replaceAll('&commat;', '@')
        .replaceAll('%40', '@');
    // إصلاح (2026-12-29): \uXXXX و\xXX تُفكّ لا تُمحى — إيميل الصفحة
    // المكتوب بصيغة \u0040 كان يضيع (كان الاستبدال يحوّله لفراغ).
    out = out.replaceAllMapped(RegExp(r'\\+u([0-9a-fA-F]{4})'), (m) {
      return String.fromCharCode(int.parse(m.group(1)!, radix: 16));
    });
    out = out.replaceAllMapped(RegExp(r'\\+x([0-9a-fA-F]{2})'), (m) {
      return String.fromCharCode(int.parse(m.group(1)!, radix: 16));
    });
    return out;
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
    if (isJunkEmail(e)) return false;
    // R4b: نفايات مؤكدة فقط (نظام/نموذج/ملف) — لا حكم على الأسماء أو النطاق.
    if (isConfirmedJunkEmail(e)) return false;
    final tld = e.split('.').last;
    if (_badTlds.contains(tld)) return false;
    return true;
  }

  void _setEmailMeta(Lead lead) {
    if (lead.emails.isEmpty) {
      lead.emailConfidence = 0;
      return;
    }
    var conf = 70;
    final host = _hostOf(lead.website);
    final same = lead.emails.split(';').any((e) {
      final d = e.trim().split('@').last;
      return host.isNotEmpty && (d == host || d.endsWith('.' + host));
    });
    if (same) conf += 20;
    if (lead.emails.contains(';')) conf += 10;
    lead.emailConfidence = conf > 100 ? 100 : conf;
    if (lead.emailSource.isEmpty && lead.website.isNotEmpty) {
      lead.emailSource = lead.website;
    }
  }

  /// فك الإيميلات المموّهة: info [at] school.com -> info@school.com
  String _deobfuscate(String html) {
    // M7/الخطأ 10: "info [at] clinic [dot] com" — تُحذف المسافات حول
    // الرموز وقت الاستبدال وإلا تبقى "info @ clinic . com" غير مطابقة.
    return html
        .replaceAll(RegExp(r'\s*\[(at|AT)\]\s*'), '@')
        .replaceAll(RegExp(r'\s*\((at|AT)\)\s*'), '@')
        .replaceAll(RegExp(r'\s*\{(at|AT)\}\s*'), '@')
        .replaceAll(RegExp(r'\s*\[(dot|DOT)\]\s*'), '.')
        .replaceAll(RegExp(r'\s*\((dot|DOT)\)\s*'), '.')
        .replaceAll(RegExp(r'\s*\{(dot|DOT)\}\s*'), '.');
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
    if (isTemplateLink(s)) return true;
    final l = s.toLowerCase();
    const bad = [
      'wix.com', 'wordpress', 'squarespace', 'shopify', 'yourpage',
      'yourname', 'username', 'example',
    ];
    for (final b in bad) {
      if (l.contains(b)) return true;
    }
    return false;
  }

  /// فك ترميز الرابط (الروابط العربية مرمّزة بالمئة) — بلا خطأ إن تعذّر.
  String _decodeHref(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  String _hostOf(String site) {
    var s = site.toLowerCase().replaceFirst(RegExp(r'^https?://'), '');
    s = s.split('/').first.split('?').first;
    if (s.contains('@')) s = s.split('@').last;
    if (s.startsWith('www.')) s = s.substring(4);
    return s;
  }

  /// Plain host-name / IP-literal check (no DNS).
  static bool isPrivateHost(String host) {
    final h = host.toLowerCase().replaceAll('[', '').replaceAll(']', '');
    if (h.isEmpty) return true;
    if (h == 'localhost' || h.endsWith('.localhost') || h.endsWith('.local')) {
      return true;
    }
    if (h.endsWith('.internal') || h.endsWith('.lan') || h.endsWith('.home')) {
      return true;
    }
    final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(h);
    if (v4 != null) {
      final octets = [for (var i = 1; i <= 4; i++) int.parse(v4.group(i)!)];
      // Invalid dotted-quad literals must not be treated as public hostnames.
      if (octets.any((value) => value > 255)) return true;
      return _privateV4(octets);
    }
    // Reject non-standard numeric IPv4 forms (for example 127.1 or integer IPs).
    if (RegExp(r'^[0-9.]+$').hasMatch(h)) return true;
    if (h.contains(':')) {
      final address = InternetAddress.tryParse(h);
      if (address == null) return true;
      return _privateAddress(address);
    }
    return false;
  }

  static bool _privateV4(List<int> b) {
    final a = b[0];
    final c = b[1];
    if (a == 10 || a == 127 || a == 0) return true;
    if (a == 169 && c == 254) return true;
    if (a == 192 && c == 0) return true;
    if (a == 192 && c == 2) return true;
    if (a == 198 && (c == 18 || c == 19)) return true;
    if (a == 198 && c == 51) return true;
    if (a == 203 && c == 0) return true;
    if (a == 172 && c >= 16 && c <= 31) return true;
    if (a == 192 && c == 168) return true;
    if (a == 100 && c >= 64 && c <= 127) return true;
    if (a >= 224) return true;
    return false;
  }

  static bool _privateAddress(InternetAddress a) {
    if (a.isLoopback || a.isLinkLocal || a.isMulticast) return true;
    final raw = a.rawAddress;
    if (a.type == InternetAddressType.IPv4 && raw.length == 4) {
      return _privateV4(raw);
    }
    if (a.type == InternetAddressType.IPv6 && raw.length == 16) {
      // IPv4-mapped IPv6 addresses must be checked using their embedded IPv4.
      final isMapped = raw.take(10).every((b) => b == 0) &&
          raw[10] == 0xff && raw[11] == 0xff;
      if (isMapped) return _privateV4(raw.sublist(12));
      return (raw[0] & 0xfe) == 0xfc || // unique local fc00::/7
          (raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80) || // link-local fe80::/10
          raw.every((b) => b == 0); // unspecified ::
    }
    return false;
  }

  /// http(s) only, and neither the host name nor what it resolves to may be a
  /// private / local address.
  Future<bool> _isSafeUrl(String url) async {
    Uri u;
    try {
      u = Uri.parse(url);
    } catch (_) {
      return false;
    }
    if ((u.scheme != 'http' && u.scheme != 'https') ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty) {
      return false;
    }
    if (isPrivateHost(u.host)) return false;
    // Fail closed: if DNS cannot be verified, do not make the request.
    // This avoids treating DNS errors/timeouts as permission to connect.
    try {
      final addrs = await InternetAddress.lookup(u.host)
          .timeout(const Duration(seconds: 4));
      if (addrs.isEmpty) return false;
      for (final address in addrs) {
        if (_privateAddress(address)) return false;
      }
    } catch (_) {
      return false;
    }
    return true;
  }

  /// GET that follows redirects by hand so EVERY hop is checked.
  /// يجلب الصفحة ويرجّع (HTML أو null، سبب الفشل التشخيصي).
  /// التشخيص لا يغيّر النتيجة: ما زال يرجع null عند الفشل.
  Future<(String?, String)> _fetch(String url) {
    final injected = _fetcher;
    return injected != null ? injected(url) : _fetchChecked(url);
  }

  Future<(String?, String)> _fetchChecked(String url) async {
    var current = url;
    for (var hop = 0; hop <= 4; hop++) {
      if (!await _isSafeUrl(current)) return (null, 'host-خاص');
      try {
        final resp = await _dio.get<String>(
          current,
          options: Options(
            followRedirects: false,
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        final code = resp.statusCode ?? 0;
        if (code >= 300 && code < 400) {
          final loc = resp.headers.value('location');
          if (loc == null || loc.isEmpty) {
            return (null, 'http-' + code.toString());
          }
          current = Uri.parse(current).resolve(loc).toString();
          continue;
        }
        return (resp.data ?? '', '');
      } catch (e) {
        // فشل الجلب = محاولة وحدة فقط لكل رابط (بدون إعادة محاولة).
        return (null, fetchErrCode(e));
      }
    }
    // تجاوز عدد التحويلات المسموح.
    return (null, 'http-redirect');
  }

  /// سبب فشل الجلب (للتشخيص فقط) — timeout | ssl | dns | http-<code> | خطأ.
  /// ثابتة عامة ليتسنى اختبارها.
  static String fetchErrCode(Object e) {
    if (e is DioException) {
      final type = e.type;
      if (type == DioExceptionType.connectionTimeout ||
          type == DioExceptionType.receiveTimeout ||
          type == DioExceptionType.sendTimeout) {
        return 'timeout';
      }
      if (type == DioExceptionType.badCertificate) return 'ssl';
      final code = e.response?.statusCode;
      if (code != null) return 'http-' + code.toString();
    }
    final msg = e.toString().toLowerCase();
    if (msg.contains('certificate')) return 'ssl';
    if (msg.contains('failed host lookup') ||
        msg.contains('socketexception') ||
        msg.contains('no address associated')) {
      return 'dns';
    }
    return 'خطأ';
  }

  /// أفضل 3 إيميلات: روابط mailto ونفس النطاق أولاً — لكن الإيميلات
  /// المحفوظة (المزروعة من [seedEmails]) لا تُسقط أبداً مهما كثر الجديد؛
  /// لا يقل العدد النهائي عن 3 ولا عن عدد الإيميلات المحفوظة (بند 5.2).
  String _pick(Map<String, bool> emails, String host, Set<String> pinned) {
    final list = emails.entries.toList();
    final idx = <String, int>{
      for (var i = 0; i < list.length; i++) list[i].key: i,
    };
    int rank(MapEntry<String, bool> e) {
      // محفوظة = بيانات المستخدم: تبقى أولاً وخارج الترتيب.
      if (pinned.contains(e.key)) return -1;
      // R4b (طلب المستخدم): لا تفضيل للنطاق أو الاسم — المصداقية الوحيدة
      // هي رابط mailto (الموقع صرّح به)، والباقي بالترتيب الظاهر.
      return e.value ? 0 : 1;
    }

    list.sort((a, b) {
      final c = rank(a).compareTo(rank(b));
      return c != 0 ? c : idx[a.key]!.compareTo(idx[b.key]!);
    });
    // TASK CARD #12: لا قص — كل الإيميلات المُجمّعة تُرجَع.
    return list.map((e) => e.key).join('; ');
  }
}
