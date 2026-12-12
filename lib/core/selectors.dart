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
  'sentry',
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
  'protection',
];

bool isJunkEmail(String e) {
  for (final j in kJunkEmailTokens) {
    final d = j.toLowerCase();
    if (d.startsWith('.')) {
      if (e.contains(d)) return true;
    } else if (d.contains('.')) {
      final host = e.split('@').last.toLowerCase();
      if (host == d || host.endsWith('.' + d)) return true;
    } else if (e.contains(d)) {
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
