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


---

## M2 — 2026-12-24: استخراج الكاش و I/O المهام

| ماذا نُقل | من | إلى |
|---|---|---|
| `identityFor`, `applyCache`, `cacheLeads`, `put/get/load/save/clear/size` | `scraper_state.dart` | `lib/state/cache_repository.dart` (53 سطراً) |
| `docsDir`, `jobsDir`, `writeJobFile` (كتابة ذرية: tmp ثم rename) | `scraper_state.dart` | `lib/state/job_repository.dart` (32 سطراً) |

**كيف:** المنطق نُقل كما هو؛ `scraper_state.dart` احتفظ **بمندوبات رفيعة بنفس الأسماء القديمة** (`_applyCache`, `_cacheLeads`, `_docsDir`, `writeJobFile` static...) فصفر تغيير بأي نقطة استدعاء (Facade).

**نطاق مُعدَّل بقرار مهني (يُسجَّل بصراحة):** `_saveJob` و`_saveJobThrottled` و`_loadJobs` **لم تنتقل الآن** — لأنها ذات حالة عميقة (jobPhase/activeJobId/سلاسل الكتابة/السجل)؛ نقلها قبل تصميم واجهات JobManager = مخاطرة مجانية. تنتقل فعلياً مع **M3** (JobManager) حيث تصمم لها واجهة سليمة. I/O الأوراق وحدها (وهو أصل المخاطرة على البيانات) نُقلت الآن.

**النتيجة:** `scraper_state.dart`: **2301 ← 2270 سطراً**.

**الدليل:**
- فحوصات آلية: **الملف بعد M2 يساوي بالحرف ملف M1 مع التعديلات الـ13 المقصودة فقط** (تحقّق مقارنة byte-for-byte) — صفر ضرر جانبي.
- اختبارات `test/services_m2_test.dart` (5 اختبارات).
- **run #179 (التزام `21262c25`): 87 ناجح / 1 فاشل** — الاختبار الفاشل: `smoke_test.dart: بند 1: كتابة المهام — حد المهام: يُرفض عند الحد ويُسمح بعد حذف واحدة`.

### ⚠️ تذبذب CI (flaky) — موثّق تاريخياً + إعادة تشغيل للحسم
- هذا الاختبار **قديم ومعروف بالتذبذب** — التقرير `GM_Scraper_Task4_Flaky_Test_Report.md` يوثّق: **نفس الكود ينجح أحياناً كاملاً ويفشل أحياناً باختبار واحد** (توقيت/بيئة CI، لا منطق).
- تعديلات M2 **مُثبتة byte-for-byte** كونها delegates مطابقة سلوكياً — لا يمكنها منطقياً كسر الاختبار (كلتا الدالتين القديمة والجديدة ترجعان نفس القيم بنفس الترتيب).
- **الإجراء:** إعادة تشغيل CI على نفس الكود (هذا التوثيق يشغّل run جديد). إن كان أخضر ⇒ التذبذب مؤكد ويُسجَّل؛ وإن تكرر الفشل بنفس الاختبار ⇒ يُحصَّن الاختبار بنفس منهج بطاقة #4 (settle + addTearDown) ويُوثَّق.

**لم يُمس:** `_saveJob`/`_loadJobs` ومنطق المهام والإشعارات والمراحل والواجهة.

**الخطوة التالية:** M3 — `job_manager.dart` + `quota_tracker.dart` (يشمل النقل الفعلي لـ`_saveJob`/`_loadJobs`).
