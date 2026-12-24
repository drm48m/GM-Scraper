# ARCHITECTURE_CHANGELOG — سجل تغييرات البنية

**القاعدة:** كل تغيير بالبنية يُسجَّل هنا (القديم vs الجديد + السبب + الدليل).

---

## M1 — 2026-12-24: استخراج الخدمات النظيفة (الأولى)

**الهدف:** تقليل `scraper_state.dart` (God Class) بنقل الأقسام المستقلة — بلا أي تغيير سلوكي.

| ماذا نُقل | من | إلى | الأسطر |
|---|---|---|---|
| التقديرات: `Estimate`, `estimateRemaining`, `remainingCounts`, `resumeAtFrom`, `kEst*`, `kHourlyPages`, `kDeepShare` | `scraper_state.dart` (24-95) | `lib/state/estimate.dart` | 76 |
| سجل النشاط: `LogEntry` (+ fromJson) | `scraper_state.dart` (129-153) | `lib/state/job_log.dart` | 29 |
| الإعدادات: `ScrapeSettings` (load/save + تحصين القيم) | `scraper_state.dart` (155-240) | `lib/state/scrape_settings.dart` | 93 |

**كيف:** النقل حرفاً بحرف — لا تعديل ولا إعادة صياغة. `scraper_state.dart` صار يستورد الملفات الثلاثة **ويصدّرها** (`export`) حتى تبقى كل استدعاءات الواجهة والاختبارات القديمة تعمل بلا أي تعديل (مبدأ الـFacade).

**النتيجة:** `scraper_state.dart`: **2477 ← 2301 سطراً** (−176 سطراً، −7.1%).

**الدليل:**
- فحوصات آلية قبل الرفع: لا أثر للمقاطع القديمة بالملف الكبير، وكل الأسماء المستخدمة موجودة، والأقواس متوازنة.
- اختبارات جديدة `test/services_m1_test.dart` (7 اختبارات) — تُستورد مباشرة من الملفات الجديدة.
- كل الاختبارات السابقة كما هي (لم يُحذف ولا يُعدَّل اختبار).
- **CI: run #177 — ✅ success (كل الخطوات، منها Unit tests)** — https://github.com/drm48m/GM-Scraper/actions/runs/51663834989

**الملفات المتأثرة:**
- جديد: `lib/state/estimate.dart`, `lib/state/job_log.dart`, `lib/state/scrape_settings.dart`, `test/services_m1_test.dart`
- معدَّل: `lib/state/scraper_state.dart` (استيراد/تصدير + حذف المقاطع المنقولة)
- معدَّل: `ARCHITECTURE.md`, `REPORTS/PROJECT_BASELINE.md` (تصحيح عدد الأسطر)

**لم يُمس إطلاقاً:** التأخيرات، `breakEvery`، حد التفاصيل (40)، سياسة المتصفح، منطق استخراج الإيميل، المهام، الإشعارات، الواجهة.

**الخطوة التالية:** M2 — `job_repository.dart` + `cache_repository.dart`.
