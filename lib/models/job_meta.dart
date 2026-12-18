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
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  bool get isDone => phase == 'done';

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
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };
}
