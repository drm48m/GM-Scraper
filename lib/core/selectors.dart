/// Central selectors and word lists used by the parsers.
///
/// When Google changes its page layout, this is the first (and often only)
/// file to touch. The unit tests in test/smoke_test.dart exercise these
/// against saved HTML/JSON samples so a broken change is caught by
/// `flutter test` instead of by a silent zero-results run.
library;

/// E-mail addresses; the same pattern is used for site scanning and for
/// the pre-export validation.
const String kEmailPattern =
    r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}';

/// Opening-hours lines (English and Arabic) are never categories.
const List<String> kOpenClosedWords = [
  'open',
  'opens',
  'closes',
  'closed',
  'مفتوح',
  'مفتوح الآن',
  'مغلق',
  'يغلق',
  'يفتح',
  'إغلاق',
];

/// Phrases that describe place attributes, never the business category.
const List<String> kAttributePhrases = [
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
  'in-store',
  'pickup',
];

/// Template / theme / developer links are not the business's own accounts.
const List<String> kTemplateLinkWords = [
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

bool isOpenClosedLine(String s) {
  final lower = s.toLowerCase();
  for (final w in kOpenClosedWords) {
    if (lower == w || lower.startsWith(w + ' ') || lower.contains(' ' + w)) {
      return true;
    }
  }
  return false;
}

bool isAttributePhrase(String s) {
  final lower = s.toLowerCase();
  for (final w in kAttributePhrases) {
    if (lower.contains(w)) return true;
  }
  return false;
}

bool isTemplateLink(String s) {
  final lower = s.toLowerCase();
  for (final w in kTemplateLinkWords) {
    if (lower.contains(w)) return true;
  }
  return false;
}


/// Junk e-mail tokens. Tokens with a dot are matched against the e-mail
/// domain with dot-boundaries (so info@mydomain.com survives 'domain.com'),
/// dotted tokens starting with a dot are substrings ('.png'), and plain
/// tokens are substrings anywhere ('no-reply').
const List<String> kJunkEmailTokens = [
  'example.com',
  'domain.com',
  'sentry.io',
  'wixpress',
  'schema.org',
  'godaddy',
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
  '.gif',
  '.svg',
  '@2x',
  'no-reply',
  'noreply',
  // إصلاح (2026-12-29): 'protection' كانت تقتل info@fireprotection.com —
  // صارت فقط بأسماء حماية البريد المعروفة (email-protection).
  'email-protection',
  'email_protection',
  'emailprotection',
];

/// مطابقة اسمية: الرمز محاط بغير حرف/رقم أو طرفي النص —
/// fireprotection.com لا تطابق protection (إصلاح 2026-12-29).
bool _wordishContains(String haystack, String needle) {
  var i = haystack.indexOf(needle);
  while (i >= 0) {
    final before = i == 0 ? '' : haystack[i - 1];
    final afterI = i + needle.length;
    final after = afterI >= haystack.length ? '' : haystack[afterI];
    bool alnum(String c) {
      if (c.isEmpty) return false;
      final u = c.codeUnitAt(0);
      return (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122);
    }
    if (!alnum(before) && !alnum(after)) return true;
    i = haystack.indexOf(needle, i + 1);
  }
  return false;
}

bool isJunkEmail(String e) {
  final at = e.indexOf('@');
  if (at <= 0) return true;
  final local = e.substring(0, at).toLowerCase();
  final host = e.substring(at + 1).toLowerCase();
  for (final j in kJunkEmailTokens) {
    final d = j.toLowerCase();
    if (d.startsWith('.')) {
      // امتدادات الملفات: بالمحلّي (logo.png@x.com) أو كنطاق وهمي (x.png).
      if (local.contains(d) || host.endsWith(d)) return true;
    } else if (d.contains('.')) {
      // نطاقات المنصات: بالمضيف فقط (dot-boundaries كما هي).
      if (host == d || host.endsWith('.' + d)) return true;
    } else if (_wordishContains(local, d)) {
      // رموز اسمية: بالمحلّي وبالحدود اللفظية فقط — لا تُمس النطاقات
      // الحقيقية (fireprotection.com ليست نفاية).
      return true;
    }
  }
  return false;
}

/// Technical Facebook paths (social plugins, sharer) are never the
/// company's own page.
bool isTechnicalSocialPath(String path) {
  final p = path.toLowerCase();
  return p.contains('2008/fbml') ||
      p.contains('/plugins/') ||
      p.contains('/sharer/') ||
      p.contains('/intent/') ||
      p.contains('/tr?') ||
      p == '/facebook' ||
      p == '/home.php';
}
