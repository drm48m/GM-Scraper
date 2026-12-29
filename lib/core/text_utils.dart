/// Arabic-Indic (٠-٩) and Persian (۰-۹) digits become ASCII digits, and the
/// Arabic decimal / thousands separators become "." and ",". Google shows the
/// page in the device language, so numbers may arrive in either form.
String normalizeDigits(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      b.writeCharCode(0x30 + r - 0x0660);
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      b.writeCharCode(0x30 + r - 0x06F0);
    } else if (r == 0x066B) {
      b.write('.');
    } else if (r == 0x066C) {
      b.write(',');
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

const List<String> _knownLabels = [
  'address',
  'phone',
  'website',
  'العنوان',
  'الهاتف',
  'رقم الهاتف',
  'الموقع الإلكتروني',
  'موقع الويب',
  'الموقع',
];

/// Removes a leading known label such as "Address:" or "العنوان:".
/// Only known labels are removed, so an address like "Gaza: Al-Rimal" is kept.
String stripLabel(String s) {
  final t = s.trim();
  final i = t.indexOf(':');
  if (i <= 0) return t;
  final head = t.substring(0, i).trim().toLowerCase();
  if (_knownLabels.contains(head)) return t.substring(i + 1).trim();
  return t;
}

bool _isTechnicalSocialPath(String path) {
  final p = path.toLowerCase();
  return p.contains('2008/fbml') ||
      p.contains('/plugins/') ||
      p.contains('/sharer/') ||
      p.contains('/intent/') ||
      p.contains('/tr?');
}

class SocialMatch {
  /// facebook | instagram | tiktok | linkedin | youtube | x | skip
  final String field;

  /// Clean profile URL, or '' when the link has no profile path.
  final String url;
  const SocialMatch(this.field, this.url);
}

const Map<String, String> _socialHosts = {
  'facebook.com': 'facebook',
  'fb.com': 'facebook',
  'fb.me': 'facebook',
  'instagram.com': 'instagram',
  'tiktok.com': 'tiktok',
  'linkedin.com': 'linkedin',
  'youtube.com': 'youtube',
  'youtu.be': 'youtube',
  'x.com': 'x',
  'twitter.com': 'x',
  'wa.me': 'whatsapp',
  'whatsapp.com': 'skip',
  't.me': 'skip',
};

/// A place's "website" is often just its Facebook / Instagram page.
/// Returns null for a normal website.
SocialMatch? classifySocialUrl(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (!s.startsWith('http')) s = 'https://$s';
  Uri u;
  try {
    u = Uri.parse(s);
  } catch (_) {
    return null;
  }
  final host = u.host.toLowerCase();
  if (host.isEmpty) return null;
  String? key;
  for (final k in _socialHosts.keys) {
    if (host == k || host.endsWith('.$k')) {
      key = k;
      break;
    }
  }
  if (key == null) return null;
  final field = _socialHosts[key]!;
  if (field == 'skip' || field == 'whatsapp') {
    if (_isTechnicalSocialPath(u.path)) return const SocialMatch('skip', '');
    if (field == 'whatsapp') {
      final digits = u.path.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length >= 7) return SocialMatch('phone', '+' + digits);
    }
    return const SocialMatch('skip', '');
  }
  var path = u.path;
  if (_isTechnicalSocialPath(path)) return const SocialMatch('skip', '');
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path.isEmpty) return SocialMatch(field, '');
  var url = 'https://$key$path';
  if (field == 'facebook' && path.toLowerCase().endsWith('profile.php')) {
    final id = u.queryParameters['id'];
    if (id == null || id.isEmpty) return SocialMatch(field, '');
    url = '$url?id=$id';
  }
  return SocialMatch(field, url);
}


/// يحذف علامات الاتجاه والأحرف غير المرئية التي تلصق من الحافظة
/// (مثل U+200E/U+200F/U+200C/U+200D/U+FEFF) وتعطل استعلامات جوجل.
/// R4 «الكلمات المتعددة»: يفصل استعلام البحث لكلمات عند الفاصلة
/// (العربية «،» أو الإنجليزية «،») — بلا تكرار وبلا كلمات فارغة.
/// كلمة واحدة تبقى كما هي (لا تغيير للوظيفة الحالية).
List<String> parseKeywords(String query) {
  final raw = stripInvisible(query);
  final out = <String>[];
  final seen = <String>{};
  for (final part in raw.split(RegExp(r'[،,]'))) {
    final k = part.trim();
    if (k.isEmpty) continue;
    if (seen.add(k.toLowerCase())) out.add(k);
  }
  return out.isEmpty ? [raw.trim()] : out;
}

String stripInvisible(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    // كل محارف التحكم بالاتجاه والمسافات غير المرئية.
    if ((r >= 0x200B && r <= 0x200F) ||
        (r >= 0x202A && r <= 0x202E) ||
        (r >= 0x2066 && r <= 0x2069) ||
        r == 0x061C ||
        r == 0xFEFF ||
        r == 0x2060 ||
        r == 0x00AD) {
      continue;
    }
    b.writeCharCode(r);
  }
  return b.toString().trim();
}
