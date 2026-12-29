/// بيانات البطاقة (metadata) لكل مهمة محفوظة — تكفي لعرض البطاقة
/// بدون تحميل كل النتائج. الملف الكامل: jobs/<id>.json.
class JobMeta {
  String id;
  String query;
  String city;
  int grid;

  /// search | enrich | scan | done
  String phase;
  int index;
  int totalLeads;
  int withPhone;
  int withEmail;
  int freshCount;
  int cachedCount;
  bool cancelled;
  DateTime createdAt;
  DateTime updatedAt;

  /// ما "فهمتها" جوجل من الاستعلام — يظهر بالبطاقة (بند 1.3).
  String googleInterpretedAs;

  /// سبب آخر توقف: quota (الحصة) | blocked | cancelled | error | '' (بند 1.2).
  String stopReason;

  /// المناطق المنجزة من areasTotal (شبكة grid × grid) (بند 1.1).
  int areasDone;
  int areasTotal;

  /// R4 «الكلمات المتعددة»: الكلمة الجارية (0 = الأولى) + عدد الكلمات —
  /// لعرض «كلمة 2 من 4» بالبطاقة. الملفات القديمة = 0/1.
  int keywordIndex;
  int keywordCount;

  /// أعداد التقدير المتبقية لهذه المهمة (R2.3) — تُحدَّث بـ _saveJob.
  /// الملفات القديمة بدونها تُعامل كـ0 (لا تقدير قبل أول حفظ).
  int detailRemaining;
  int siteRemaining;
  int deepRemaining;

  JobMeta({
    required this.id,
    this.query = '',
    this.city = '',
    this.grid = 1,
    this.phase = 'search',
    this.index = 0,
    this.totalLeads = 0,
    this.withPhone = 0,
    this.withEmail = 0,
    this.freshCount = 0,
    this.cachedCount = 0,
    this.cancelled = false,
    this.googleInterpretedAs = '',
    this.stopReason = '',
    this.areasDone = 0,
    this.areasTotal = 1,
    this.keywordIndex = 0,
    this.keywordCount = 1,
    this.detailRemaining = 0,
    this.siteRemaining = 0,
    this.deepRemaining = 0,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  bool get isDone => phase == 'done';

  /// R4c: عدّادات «ناقص» — الشركات بلا إيميل/هاتف (مشتقة من العدادات).
  int get missingEmail => totalLeads - withEmail;
  int get missingPhone => totalLeads - withPhone;

  factory JobMeta.fromJson(Map<String, dynamic> j) => JobMeta(
        id: (j['id'] ?? '').toString(),
        query: (j['query'] ?? '').toString(),
        city: (j['city'] ?? '').toString(),
        grid: j['grid'] is int ? j['grid'] as int : 1,
        phase: (j['phase'] ?? 'search').toString(),
        index: j['index'] is int ? j['index'] as int : 0,
        totalLeads: j['totalLeads'] is int ? j['totalLeads'] as int : 0,
        withPhone: j['withPhone'] is int ? j['withPhone'] as int : 0,
        withEmail: j['withEmail'] is int ? j['withEmail'] as int : 0,
        freshCount: j['freshCount'] is int ? j['freshCount'] as int : 0,
        cachedCount: j['cachedCount'] is int ? j['cachedCount'] as int : 0,
        cancelled: j['cancelled'] == true,
        googleInterpretedAs: (j['googleInterpretedAs'] ?? '').toString(),
        stopReason: (j['stopReason'] ?? '').toString(),
        areasDone: j['areasDone'] is int ? j['areasDone'] as int : 0,
        // الملفات القديمة بدون areasTotal = شبكة grid × grid (بند 1.2).
        keywordIndex:
            j['keywordIndex'] is int ? j['keywordIndex'] as int : 0,
        keywordCount:
            j['keywordCount'] is int ? j['keywordCount'] as int : 1,
        areasTotal: j['areasTotal'] is int
            ? j['areasTotal'] as int
            : (j['grid'] is int ? (j['grid'] as int) * (j['grid'] as int) : 1),
        detailRemaining:
            j['detailRemaining'] is int ? j['detailRemaining'] as int : 0,
        siteRemaining:
            j['siteRemaining'] is int ? j['siteRemaining'] as int : 0,
        deepRemaining:
            j['deepRemaining'] is int ? j['deepRemaining'] as int : 0,
        createdAt:
            DateTime.tryParse((j['createdAt'] ?? '').toString()) ?? DateTime.now(),
        updatedAt:
            DateTime.tryParse((j['updatedAt'] ?? '').toString()) ?? DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'query': query,
        'city': city,
        'grid': grid,
        'phase': phase,
        'index': index,
        'totalLeads': totalLeads,
        'withPhone': withPhone,
        'withEmail': withEmail,
        'freshCount': freshCount,
        'cachedCount': cachedCount,
        'cancelled': cancelled,
        'googleInterpretedAs': googleInterpretedAs,
        'stopReason': stopReason,
        'areasDone': areasDone,
        'areasTotal': areasTotal,
        'keywordIndex': keywordIndex,
        'keywordCount': keywordCount,
        'detailRemaining': detailRemaining,
        'siteRemaining': siteRemaining,
        'deepRemaining': deepRemaining,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };
}

/// استخراج ما "فهمته" جوجل من عنوان صفحة النتائج (بند 1.3):
/// '"مستشار تعليمي" in Riyadh...' → 'مستشار تعليمي'؛ عنوان بلا اقتباسات → ''.
String extractInterpretedAs(String pageTitle) {
  final m = RegExp(r'^"([^"]+)"\s+in\s+').firstMatch(pageTitle.trim());
  return m?.group(1) ?? '';
}
