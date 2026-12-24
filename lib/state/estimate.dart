// M1 — استُخرج حرفاً بحرف من scraper_state.dart (لا تغيير سلوكي).
// المسؤولية: تقدير وقت المهمة والأعداد المتبقية — دوال نقية بلا حالة.
import '../models/lead.dart';

/// ثوابت التقدير (بند 3.1) — مكان واحد.
const double kEstDetailSecs = 18;
const double kEstSiteSecs = 1.3;
const double kEstDeepSecs = 20;
const int kHourlyPages = 40;

/// R2.2: نسبة المواقع بانتظار الفحص التي ستحتاج لاحقاً فحصاً عميقاً.
const double kDeepShare = 0.4;

/// R2.2: أعداد التقدير المتبقية — بلا عدّ مزدوج: الشركة بانتظار الفحص
/// تُحسب بالمواقع فقط (مع حصة [kDeepShare] للعميق)، والشركة التي خلص
/// فحصها وبلا إيميل تُحسب بالعميق فقط (fetchStatus = deep خلصت).
({int detail, int site, int deep}) remainingCounts(List<Lead> leads) {
  final detail =
      leads.where((l) => !l.detailsDone && l.mapsUrl.isNotEmpty).length;
  final site =
      leads.where((l) => l.website.isNotEmpty && l.fetchStatus.isEmpty).length;
  final deepBase = leads
      .where((l) =>
          l.website.isNotEmpty &&
          l.emails.isEmpty &&
          (l.fetchStatus == 'http' || l.fetchStatus == 'error'))
      .length;
  return (detail: detail, site: site, deep: deepBase + (site * kDeepShare).ceil());
}

/// نطاق تقدير الوقت (بند 3.2): low ≤ high دائماً.
class Estimate {
  final Duration low;
  final Duration high;
  const Estimate(this.low, this.high);
}

/// وقت جاهزية الاستئناف بعد حصة التفاصيل (بند 2.3).
/// [detailTimes] بالمللي ثانية — نفس وحدة _recordDetail.
DateTime resumeAtFrom(List<int> detailTimes) =>
    DateTime.fromMillisecondsSinceEpoch(
        (detailTimes.isEmpty ? 0 : detailTimes.reduce((a, b) => a > b ? a : b)) +
            60 * 60 * 1000);

/// تقدير الوقت المتبقي (بند 3.2) — دالة نقية قابلة للاختبار.
/// ترجع null قبل معرفة عدد الشركات ([leadsCount] ≤ 0).
/// القيم المعايَرة ([detailSecs] و[siteSecs] و[deepSecs]) تُمرَّر من
/// المتوسط المتحرك بعد 5 عينات، وإلا تُستخدم الثوابت.
Estimate? estimateRemaining({
  required int leadsCount,
  int detailRemaining = 0,
  int siteRemaining = 0,
  int deepRemaining = 0,
  int usedInLastHour = 0,
  double detailSecs = kEstDetailSecs,
  double siteSecs = kEstSiteSecs,
  double deepSecs = kEstDeepSecs,
  int hourlyPages = kHourlyPages,
}) {
  if (leadsCount <= 0) return null;
  final pages = hourlyPages <= 0 ? 1 : hourlyPages;
  // R2.1: انتظار الحصة — لا تحسب أول [pages] صفحة (الحصة الفاضية الآن)،
  // بل الصفحات الزائدة فقط: كل [pages] صفحة ≈ 60 دقيقة انتظار.
  final freeSlots = (pages - usedInLastHour).clamp(0, pages);
  final waitingPages = (detailRemaining - freeSlots).clamp(0, detailRemaining);
  final quotaWaitSecs = (waitingPages / pages) * 3600;
  final totalSecs = detailRemaining * detailSecs +
      quotaWaitSecs +
      siteRemaining * siteSecs +
      deepRemaining * deepSecs;
  return Estimate(
    Duration(milliseconds: (totalSecs * 0.7 * 1000).round()),
    Duration(milliseconds: (totalSecs * 1.3 * 1000).round()),
  );
}
