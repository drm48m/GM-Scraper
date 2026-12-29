import 'package:shared_preferences/shared_preferences.dart';

import '../models/lead.dart';

/// أعمدة التصدير — وحدة مستقلة (R4b): كل الأعمدة موجودة دائماً،
/// والمستخدم **يُخفي** ما لا يريد (بلا حذف نهائي — «ما تُلغي حاجة»).
class ExportColumns {
  /// مفتاح التفضيلات بالتخزين (الأعمدة المخفية).
  static const String _prefsKey = 'export_columns_hidden';

  /// كل الأعمدة بترتيب التصدير — مرادف [Lead.csvHeaders] (يُختبر التطابق).
  static List<String> get all => Lead.csvHeaders;

  /// التسميات العربية للواجهة.
  static String label(String id) {
    switch (id) {
      case 'title':
        return 'اسم المنشأة';
      case 'phone':
        return 'الهاتف';
      case 'emails':
        return 'الإيميلات';
      case 'website':
        return 'الموقع';
      case 'category':
        return 'التصنيف';
      case 'address':
        return 'العنوان';
      case 'review_rating':
        return 'التقييم';
      case 'review_count':
        return 'عدد المراجعات';
      case 'instagram':
        return 'إنستغرام';
      case 'facebook':
        return 'فيسبوك';
      case 'linkedin':
        return 'لينكدإن';
      case 'tiktok':
        return 'تيك توك';
      case 'youtube':
        return 'يوتيوب';
      case 'x':
        return 'X';
      case 'data_score':
        return 'درجة الاكتمال';
      case 'website_fetch_status':
        return 'حالة فحص الموقع';
      case 'place_id':
        return 'معرف المكان';
      case 'maps_url':
        return 'رابط الخرائط';
      case 'email_confidence':
        return 'ثقة الإيميل';
      case 'email_source':
        return 'مصدر الإيميل';
      case 'source_keyword':
        return 'كلمة الاكتشاف';
      case 'email_primary':
        return 'الإيميل الأساسي';
      case 'phone2':
        return 'هاتف ثاني';
      case 'whatsapp':
        return 'واتساب';
      case 'hours':
        return 'ساعات العمل';
      case 'plus_code':
        return 'Plus Code';
      case 'lat':
        return 'خط العرض';
      case 'lng':
        return 'خط الطول';
      case 'collected_date':
        return 'تاريخ الجمع';
      case 'source_city':
        return 'مدينة المصدر';
    }
    return id;
  }

  /// يُسقط الأعمدة المخفية من صف كامل (headers أو row بنفس الترتيب).
  static List<String> filterRow(List<String> row, Set<String> hidden) {
    final out = <String>[];
    for (var i = 0; i < row.length && i < all.length; i++) {
      if (!hidden.contains(all[i])) out.add(row[i]);
    }
    return out;
  }

  /// ربط كل عمود بمفتاح JSON المقابل (لتصدير JSON المفلتر).
  static String jsonKey(String id) {
    const map = {
      'review_rating': 'rating',
      'review_count': 'reviewCount',
      'data_score': 'score',
      'website_fetch_status': 'fetchStatus',
      'place_id': 'placeId',
      'maps_url': 'mapsUrl',
      'email_confidence': 'emailConfidence',
      'email_source': 'emailSource',
      'source_keyword': 'sourceKeywords',
      'email_primary': 'emailPrimary',
      'plus_code': 'plusCode',
      'collected_date': 'collectedAt',
      'source_city': 'sourceCity',
    };
    return map[id] ?? id;
  }

  /// الأعمدة المخفية (فارغة = الكل ظاهر).
  static Future<Set<String>> loadHidden() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return Set<String>.from(prefs.getStringList(_prefsKey) ?? const []);
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> saveHidden(Set<String> hidden) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, hidden.toList()..sort());
    } catch (_) {}
  }
}
