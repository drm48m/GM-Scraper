// M5b — حالات المراحل محكمة: أربع مراحل + قيمة مخصصة تحفظ التوافق مع
// الملفات المحفوظة (نفس النصوص القديمة تماماً — لا تغيير بصيغة البيانات).

/// مراحل المهمة — قيم محكمة تمنع الحالات المستحيلة كتابةً.
sealed class JobPhase {
  const JobPhase();

  /// القيمة المحفوظة بالملفات — نفس النصوص القديمة حرفياً.
  String get wire;

  /// هل انتهت المهمة؟
  bool get isDone => this is JobPhaseDone;

  factory JobPhase.parse(String raw) => switch (raw) {
        'search' => const JobPhaseSearch(),
        'enrich' => const JobPhaseEnrich(),
        'scan' => const JobPhaseScan(),
        'done' => const JobPhaseDone(),
        _ => JobPhaseCustom(raw),
      };
}

/// مرحلة البحث.
class JobPhaseSearch extends JobPhase {
  const JobPhaseSearch();
  @override
  String get wire => 'search';
}

/// مرحلة جمع التفاصيل.
class JobPhaseEnrich extends JobPhase {
  const JobPhaseEnrich();
  @override
  String get wire => 'enrich';
}

/// مرحلة فحص المواقع.
class JobPhaseScan extends JobPhase {
  const JobPhaseScan();
  @override
  String get wire => 'scan';
}

/// المهمة منتهية.
class JobPhaseDone extends JobPhase {
  const JobPhaseDone();
  @override
  String get wire => 'done';
}

/// قيمة قديمة/غير معروفة — تُحفظ كما هي (توافق الملفات المحفوظة).
class JobPhaseCustom extends JobPhase {
  const JobPhaseCustom(this.raw);
  final String raw;
  @override
  String get wire => raw;
}
