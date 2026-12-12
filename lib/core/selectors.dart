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
