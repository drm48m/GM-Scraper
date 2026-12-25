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
- **الدليل الحاسم على التذبذب (ليس من M1/M2):**
  - **run #175 و#176 (توثيق فقط — قبل M1 إطلاقاً): فشلا باختبار واحد** — `حد المهام: يُرفض عند الحد...` (75 ناجح/1 فاشل). إذن العطل **قائم مسبقاً** ولا علاقة له ببنية M1/M2.
  - **run #180 (إعادة تشغيل نفس كود M2): فشل باختبار آخر** — `ترحيل job_state.json: مهمة واحدة ولا يبقى الملف القديم` (87/1). **الهدف يتغيّر بين التشغيلات** = توقيت/بيئة، لا منطق.
  - كلا الاختبارين من المجموعة نفسها `بند 1: كتابة المهام` — مجموعة العمليات غير المتزامنة على ملفات المهام + حذف المجلد المؤقت، وهي العائلة نفسها الموثّقة بتقرير بطاقة #4.
- **الإجراء المُنفَّذ (تحصين اختباري فقط — بلا أثر إنتاج):** `addTearDown(s.dispose)` + مهلة تسوية 400ms قبل `dir.delete` لكل اختبارات المجموعة التي تخلق `ScraperState` بمجلد مؤقت (6 مواضع) — نفس منهج بطاقة #4 حرفاً. التأكيدات لم تُمس ولم يُحذف اختبار.
- **النتيجة: run #181 (التزام `81566a15`) — ✅ `🎉 88 tests passed.` — كل الاختبارات خضراء.** التحصين أزال التذبذب، وM2 مُعتمدة.

**لم يُمس:** `_saveJob`/`_loadJobs` ومنطق المهام والإشعارات والمراحل والواجهة.


---

## M3 — 2026-12-24: استخراج منطق المهام والحصة (المنطقة الحمراء)

| ماذا نُقل | من | إلى | الأسطر |
|---|---|---|---|
| `createJob`, `deleteJob`, `openJob`, `loadJob`, `_loadJobs`, `_saveJob`, `_saveJobThrottled`, `_migrateLegacyJob`, `_loadJobLog`, `_flushLog`, `findIncompleteJob`, `jobById`, `sortedJobs`, `incompleteJobs`, `savedResultsJobs` | `scraper_state.dart` | `lib/state/job_manager.dart` (409 أسطر) | ~344 |
| `_detailQuotaOk`, `_recordDetail`, `_loadDetailTimes`, `_sampleTime`, `calibrated`, `estimateNow`, `quotaResumeAt`, `_avg` | `scraper_state.dart` | `lib/state/quota_tracker.dart` (82 سطراً) | ~63 |

**المنهج (قرار مهني موثّق):** كود المهام هو الأخطر (حالة + I/O + سلاسل كتابة غير متزامنة) — لذلك نُقل بأسلوب **`part` + `extension JobManager on ScraperState`**: الجسوم **حرف حرف** مع بقاء الحالة والواجهة كما هي تماماً. هذا فصل **فيزيائي كامل** (كل ملف بمسؤولية وحدة + مسار مباشر للتعديل) بصفر تغيير سلوكي. التعليقات التوثيقية سافرت مع كل دالة.

**تعديل حرفي وحيد:** `writeJobFile(...)` ← `ScraperState.writeJobFile(...)` داخل `_saveJob` — لأن أعضاء `static` لا تُحلّ من داخل extension. لا أثر سلوكي.

**النتيجة:** `scraper_state.dart`: **2270 ← 1823 سطراً** (−447). إجمالي ما تبقّى بالكلاس: الحالة + `run()` + التنسيق + المؤقتات + الإشعارات.

**حدود موثّقة (بصراحة):** الـ`extension` تعطي فصل الملفات والمسؤوليات الآن؛ أما **الاستقلال الكامل (صناديق DI + اختبار مستقل بلا ScraperState)** فيتحقق بالترقية إلى كلاسات حقيقية بمرحلة M5/الخيار ج — وهو قرار معلن لا مخفي.

**الدليل:**
- فحوصات آلية (الأقواس متوازنة + لا أثر للجسوم المنقولة بالمفهرس + كل استدعاءات الواجهة كما هي).
- اختبارات `test/services_m3_test.dart` (4 اختبارات).
- **run #184 (التزام `9a29f0b7`) — ✅ `🎉 92 tests passed.`** (88 سابقة + 4 جديدة) — كل الخطوات خضراء.

**درس مُوثَّق (شفافية):** run #183 (أول رفع) فشل بالتحليل — لأن **أسماء الامتدادات يجب أن تكون ضمن النطاق**: ملف اختبار يستورد `scraper_state.dart` بنمط `show ...` كان يخفي الامتدادات فيظهر `undefined_method`. **الإصلاح:** إضافة `JobManager, QuotaTracker` لقائمة `show` بسطر واحد (التزام `9a29f0b7`). القاعدة الآن موثّقة: أي `import` بنمط `show` يجب أن يشمل أسماء الامتدادات.


---

## M4 — 2026-12-24: استخراج خدمة الإشعارات

| ماذا نُقل | من | إلى | الأسطر |
|---|---|---|---|
| `_pushNotification`, `_startForeground`, `testNotification`, `_schedulePush`, `_pushTitle`, `_pushBody` | `scraper_state.dart` | `lib/state/notification_service.dart` (213 سطراً) | ~189 |

**كيف:** نفس أسلوب M3 (`part` + `extension NotificationService on ScraperState`) — الجسوم حرفاً حرفاً. تعديلان حرفيان فقط: `ScraperState.pushTitleFor(...)` و`ScraperState.pushBodyFor(...)` بالاسم الصريح (static لا يُحلّ من الامتدادات). **الدوال الثابتة** (`pushTitleFor`, `pushBodyFor`, `describeServiceResult`) **تبقى بالكلاس** للتوافق مع الاختبارات والواجهة.

**النتيجة:** `scraper_state.dart`: **1823 ← 1628 سطراً**.

**الدليل:** فحوصات آلية + اختبارات `test/services_m4_test.dart` (3 اختبارات) + **run #186 (التزام `c4b08214`) — ✅ `🎉 95 tests passed.` من المحاولة الأولى**.


---

## M5a — 2026-12-24: استخراج تنسيق المراحل (النقل الأخير)

| ماذا نُقل | من | إلى | الأسطر |
|---|---|---|---|
| `_phaseSearch`, `_noFeedMessage`, `_searchWithRetry`, `_afterGooglePage`, `_handleBlock`, `_usable`, `_pageStatusMessage` | `scraper_state.dart` | `lib/state/search_coordinator.dart` (376 سطراً) | ~357 |
| `_phaseEnrich`, `_applyDetails`, `_applySocialWebsite` | `scraper_state.dart` | `lib/state/details_processor.dart` (150 سطراً) | ~138 |
| `_phaseScan`, `_memLog`, `_scanStatusDebug`, `_scanErrorsDebug` | `scraper_state.dart` | `lib/state/site_scan_coordinator.dart` (212 سطراً) | ~199 |

**كيف:** نقل حرفي **بلا أي تعديل حتى على استدعاءات static** (الجسوم كما هي — تحقّق آلي). `run()` (المايسترو) والمؤقتات ودورة الحياة تبقى بالكلاس كما هو مخطط.

**النتيجة النهائية للنقل:** `scraper_state.dart`: **2477 سطراً في البداية ← 925 سطراً الآن (−63%)** — وبقي فيه: الحالة + `run()` + التنسيق العام + المؤقتات + الواجهة.

**الدليل:** فحوصات آلية + اختبارات حارسة `test/services_m5_test.dart` (3) + CI (يُسجَّل أسفله).

**ملاحظة صريحة:** وظائف التنسيق **خاصة بالحالة** (private) وتُختبر عبر `run()` والاختبارات السلوكية القائمة + اختبار الجهاز الفعلي؛ اختباراتها المستقلة المباشرة تأتي مع **M5b** حيث تصير الوحدات مستقلة فعلاً (كلاسات + واجهات + اختبار لكل وحدة).


---

## M5b — 2026-12-25: التقوية — وحدات مستقلة + حالات محكمة

| ماذا أُنجز | التفاصيل |
|---|---|
| **`lib/state/state_unit.dart`** (76 سطراً) | `abstract class ScrapeUnit` — **الاتفاق الواضح**: كل وحدة ترى الحالة عبر ممرات معلنة فقط (قراءة/كتابة/استدعاء tear-offs) — لا وصول آخر. |
| **`JobManager` ككلاس حقيقي** (409 أسطر) | كان امتداد M3 — صار `class JobManager extends ScrapeUnit` — **يُنشأ ويُختبر مباشرة**: `JobManager(state)` — الجسوم كما هي حرفاً. |
| **`QuotaTracker` ككلاس حقيقي** (85 سطراً) | بالنمط نفسه. |
| **`lib/models/job_phase.dart`** | `sealed class JobPhase` (search/enrich/scan/done + custom للتوافق) — **حالات محكمة**: أي غلطة كتابة تُكتشف وقت البناء. الـ`wire` يحفظ النصوص القديمة حرفياً = **صفر تغيير بصيغة البيانات المحفوظة**. |
| **اختبارات مستقلة** `test/services_m5b_test.dart` (6) | وحدات تُختبر لحالها + دورة حالات كاملة + توافق القيم القديمة. |

**النتيجة:** `scraper_state.dart`: 966 سطراً (الحالة + `run()` + المندوبات الرفيعة فقط).

**النمط المتبقي (M5c):** تحويل الوحدات الأربع الباقية (`NotificationService` + المنسقون الثلاثة) بالنمط المثبت نفسه.

**الدليل:** فحوصات آلية (أقواس + لا امتدادات قديمة) + CI (يُسجَّل أسفله).

**الخطوة التالية:** M5c — تحويل الوحدات الأربع الباقية بالنمط نفسه (NotificationService + المنسقون الثلاثة).
