part of 'scraper_state.dart';

// M5b — وحدة الحصة والقياس ككلاس حقيقي (كانت M3 امتداداً): الجسوم كما هي
// حرفاً، والحالة عبر ممرات [ScrapeUnit] فقط.

/// حصة جوجل (تفاصيل/ساعة) + قياسات المعايرة والتقدير المتبقي.
class QuotaTracker extends ScrapeUnit {
  QuotaTracker(super.state);

  bool _detailQuotaOk() {
    final limit = settings.hourlyDetailLimit;
    if (limit <= 0) return true;
    final now = DateTime.now().millisecondsSinceEpoch;
    _detailTimes.removeWhere((t) => now - t > 3600000);
    if (_detailTimes.length < limit) return true;
    final waitMin = ((_detailTimes.first + 3600000 - now) / 60000).ceil();
    status =
        'وصلنا حد $limit صفحة تفاصيل بالساعة — استأنف المهمة بعد $waitMin دقيقة تقريباً';
    lastError =
        'وصلنا حد $limit صفحة تفاصيل بالساعة (حماية من الحظر). النتائج محفوظة — اضغط استئناف بعد $waitMin دقيقة.';
    return false;
  }

  void _recordDetail() {
    _detailTimes.add(DateTime.now().millisecondsSinceEpoch);
    SharedPreferences.getInstance().then((p) {
      p.setStringList('detail_times', _detailTimes.map((e) => '$e').toList());
    }).catchError((_) {});
  }

  Future<void> _loadDetailTimes() async {
    try {
      final p = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      _detailTimes = (p.getStringList('detail_times') ?? [])
          .map((e) => int.tryParse(e) ?? 0)
          .where((t) => now - t <= 3600000)
          .toList();
    } catch (e) {
      // CR-6: فشل قراءة سجل الحصص يُسجَّل ولا يُبتلع.
      _log('تحذير: فشل قراءة سجل الحصص: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  void _sampleTime(List<double> bucket, double secs) {
    if (secs <= 0) return;
    bucket.add(secs);
    if (bucket.length > 20) bucket.removeAt(0);
  }

  /// "بعد المعايرة فقط" (بند 3.4): 5 عينات على الأقل في أي قناعة.
  bool get calibrated =>
      _detailSecSamples.length >= 5 ||
      _siteSecSamples.length >= 5 ||
      _deepSecSamples.length >= 5;

  /// تقدير الوقت المتبقي للواجهة (بند 3.4) — null قبل معرفة الشركات.
  Estimate? get estimateNow {
    // R2.2: بلا عدّ مزدوج بين الفحص والفحص العميق.
    final c = remainingCounts(leads);
    // R2.1: عدد صفحات التفاصيل المستهلكة خلال آخر 60 دقيقة.
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final usedInLastHour =
        _detailTimes.where((t) => nowMs - t <= 3600000).length;
    return estimateRemaining(
      leadsCount: leads.length,
      detailRemaining: c.detail,
      siteRemaining: c.site,
      deepRemaining: c.deep,
      usedInLastHour: usedInLastHour,
      detailSecs: _detailSecSamples.length >= 5 ? _avg(_detailSecSamples) : kEstDetailSecs,
      siteSecs: _siteSecSamples.length >= 5 ? _avg(_siteSecSamples) : kEstSiteSecs,
      deepSecs: _deepSecSamples.length >= 5 ? _avg(_deepSecSamples) : kEstDeepSecs,
    );
  }

  /// وقت جاهزية الاستئناف بعد الحصة — للواجهة (بند 2.3).
  DateTime get quotaResumeAt => resumeAtFrom(_detailTimes);
}

/// متوسط العينات — كانت static داخل الكلاس.
double _avg(List<double> s) =>
      s.isEmpty ? 0 : s.reduce((a, b) => a + b) / s.length;
