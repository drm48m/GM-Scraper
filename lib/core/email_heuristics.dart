/// قواعد الإيميلات — وحدة مستقلة (R4b).
///
/// **طلب المستخدم:** لا نعتمد على نطاق الشركة ولا على الأسماء
/// المتعارف عليها (contact/sales/support) — في عملاء لا يمشون
/// بالقواعد المألوفة ولا بد من الوصول لهم. لذلك:
/// - الفلترة تزيل **النفايات المؤكدة** فقط (رسائل نظام، نماذج، ملفات).
/// - الإيميل الأساسي = أول إيميل غير نفاية **بالترتيب الظاهر** —
///   بلا تفضيل اسم أو نطاق.

/// نفايات مؤكدة: لا بشري خلفها.
bool isConfirmedJunkEmail(String e) {
  final s = e.toLowerCase().trim();
  if (s.length < 6 || s.length > 80 || !s.contains('@')) return true;
  final local = s.split('@').first;
  if (local.isEmpty) return true;
  const systems = [
    'noreply',
    'no-reply',
    'no_reply',
    'donotreply',
    'do-not-reply',
    'do_not_reply',
    'mailer-daemon',
    'postmaster',
    'auto-reply',
    'autoresponder',
  ];
  for (final j in systems) {
    if (local == j || local.startsWith(j + '+') || local.startsWith(j + '.')) {
      return true;
    }
  }
  const templates = [
    'example',
    'yourname',
    'youremail',
    'your_email',
    'domain.com',
    'email@email',
    'your@',
    'mysite',
    'sentry',
    'wixpress',
  ];
  for (final j in templates) {
    if (local == j || local.contains(j)) return true;
  }
  // إيميلات ملفات (logo.png@x.com) — ناتج regex على ملفات.
  final dot = local.lastIndexOf('.');
  if (dot > 0) {
    const fileExt = [
      'png',
      'jpg',
      'jpeg',
      'gif',
      'svg',
      'webp',
      'js',
      'css',
      'ico',
      'woff',
      'woff2',
      'ttf',
      'otf',
      'eot',
      'map',
      'json',
      'mp4',
      'avif',
    ];
    if (fileExt.contains(local.substring(dot + 1))) return true;
  }
  return false;
}

/// الإيميل الأساسي: أول إيميل غير نفاية بالترتيب المُجمَّع —
/// بلا تفضيل اسم أو نطاق (طلب المستخدم).
String pickPrimaryEmail(List<String> ordered) {
  for (final e in ordered) {
    final t = e.trim();
    if (t.isEmpty) continue;
    if (!isConfirmedJunkEmail(t)) return t;
  }
  return '';
}
