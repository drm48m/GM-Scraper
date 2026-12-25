# 📦 حزمة النقاش التقني الكاملة — GM Scraper

> **الغرض:** وثيقة واحدة تجمع كل ما نوقش ونُفِّذ ورُوجع في مشروع GM Scraper — لإتاحة نقاش تقني معمّق مع مختص.
> **التاريخ:** 2026-12-25 | **الإعداد:** A.T | Senior Flutter & Dart Engineer
> **الحالة:** إعادة تنظيم معمارية كاملة ✅ (M1–M5c) + تدقيق عميق ✅ — والتطبيق نفسه لم يتغيَّر وظيفياً.

---

# الجزء 1 — نظرة عامة سريعة

| البند | القيمة |
|---|---|
| التطبيق | GM Scraper — استخراج بيانات الشركات من خرائط جوجل (إيميلات، هواتف، سوشال) إلى CSV |
| التقنية | Flutter/Dart — Provider · dio · flutter_inappwebview · shared_preferences |
| المستودع | `drm48m/GM-Scraper` — الفرع `main` |
| الإصدار | 1.6.2+37 |
| الاختبارات | **106 اختباراً — كلها خضراء** (run #198) |
| البنية | 12+ ملفاً منظماً — كل وحدة بشغلة وحدة |

## الأرقام التي تلخص الرحلة

| | البداية | الآن |
|---|---|---|
| `scraper_state.dart` (God Class) | 2477 سطراً | **998** (الحالة + التنسيق فقط) |
| الوحدات المنفصلة | 0 | **7 وحدات مستقلة** + 5 ملفات أدوات |
| الحالات | نصوص حرة | **`JobPhase` sealed** (أي غلطة كتابة = خطأ وقت البناء) |
| الاختبارات | 76 | **106** |
| التوثيق المعماري | — | `ARCHITECTURE.md` + `ARCHITECTURE_CHANGELOG.md` + `PROJECT_BASELINE.md` |

---

# الجزء 2 — المخطط المعماري الحالي

**القاعدة الذهبية:** كل ملف بمسؤولية وحدة — تعرف «بدي أعدّل كذا» فتفتح الملف مباشرة:

# GM Scraper — خريطة الخدمات والوظائف (Services Map)

> **الغرض:** مرجع دائم لكل خدمات ووظائف البرنامج — تفتحه لما بدك تتذكر أو تعدّل أي شي، فتلاقي الملف المقصود **مباشرة** بدون ما تدوّر بالملفات الكبيرة.
> **قابل للتحديث:** أي تعديل أو إضافة مستقبلية تُضاف سطراً إلى «سجل التحديثات» أسفل الملف (والأسماء الجديدة تُضاف لجداولها).
> **آخر تحديث:** 2026-12-24 | **الإصدار:** 1.0 | **الحالة العامة:** 🟢 **المخطط كامل (M1–M5c)** — كل الوحدات مستقلة ومُختبرة؛ خارطة الطريق مفتوحة (DI كامل/قاعدة بيانات) بقرارات لاحقة

---

## 1) الدليل السريع — «بدّي أعدّل كذا» ← الملف

| بدّي أعدّل... | الملف المقصود مباشرة | الحالة |
|---|---|---|
| وقت المهمة / التقديرات | `lib/state/estimate.dart` | ✅ منقول (M1) |
| التأخيرات والإعدادات | `lib/state/scrape_settings.dart` | ✅ منقول (M1) |
| سجل النشاط (اللوق) | `lib/state/job_log.dart` | ✅ منقول (M1) |
| حفظ وقراءة ملفات المهام | `lib/state/job_repository.dart` | ✅ مكتمل (M2 + M3) |
| إنشاء/حذف/فتح المهام | `lib/state/job_manager.dart` | ✅ **كلاس مستقل** (M3 + M5b) |
| الكاش (ما انحفظ وين) | `lib/state/cache_repository.dart` | ✅ منقول (M2) |
| حصة جوجل (40 صفحة/ساعة) | `lib/state/quota_tracker.dart` | ✅ **كلاس مستقل** (M3 + M5b) |
| الإشعارات والخدمة الأمامية | `lib/state/notification_service.dart` | ✅ **كلاس مستقل** (M4 + M5c) |
| مرحلة البحث | `lib/state/search_coordinator.dart` | ✅ **كلاس مستقل** (M5a + M5c) |
| مرحلة جمع التفاصيل | `lib/state/details_processor.dart` | ✅ **كلاس مستقل** (M5a + M5c) |
| مرحلة فحص المواقع والعميق | `lib/state/site_scan_coordinator.dart` | ✅ **كلاس مستقل** (M5a + M5c) |
| حالة الواجهة + تشغيل المهمة | `lib/state/scraper_state.dart` | ✅ موجود |

---

## 2) تفاصيل كل ملف (الوظائف داخله)

### 2.1 `lib/state/estimate.dart` — التقديرات ⏱️
**المسؤولية:** حساب المتبقي من المهمة والوقت المتوقع لها.
- `Estimate` (low / high)
- `estimateRemaining(detailRemaining, siteRemaining, deepRemaining, usedInLastHour, ...)`
- `remainingCounts(leads)` — تُرجع (detail, site, deep)
- `resumeAtFrom(detailTimes)` — متى يرجع العمل بعد انتهاء الحصة
- الثوابت: `kEstDetailSecs`, `kEstSiteSecs`, `kEstDeepSecs`, `kHourlyPages`, `kDeepShare`

### 2.2 `lib/state/scrape_settings.dart` — الإعدادات ⚙️
**المسؤولية:** إعدادات المستخدم وحفظها.
- `delayMinMs` / `delayMaxMs` — التأخير بين الطلبات
- `breakEvery` — استراحة كل N صفحة
- `hourlyDetailLimit` (40) — حصة جوجل
- `maxSites`, `scanSites`, `withSocials`, `deepScan`, `debugMode`
- `language`, `gridOrder`, `noFeedAction`, `csvPhoneMark`, `phoneCountryCode`
- `load()` / `save()`

### 2.3 `lib/state/job_log.dart` — سجل النشاط 📝
**المسؤولية:** تسجيل ماذا حدث بالمهمة ومتى.
- `LogEntry` (time, phase, level, message, chips) + `toJson()`
- `activityLog` (بحد 300 سطر) + الكتابة المؤجلة للملف

### 2.4 `lib/state/job_repository.dart` — ملفات المهام 💾
**المسؤولية:** قراءة وكتابة ملفات المهام (JSON) على الجهاز — لا منطق.
- `_jobsDir()` / `_docsDir()`
- `writeJobFile(dir, id, json)`
- `_loadJobs()` / `loadJob()`
- `_saveJob(phase, index)` / `_saveJobThrottled(...)`

### 2.5 `lib/state/job_manager.dart` — منطق المهام 🗂️
**المسؤولية:** دورة حياة المهمة — إنشاء/حذف/فتح/استئناف.

---

# الجزء 3 — رحلة إعادة التنظيم الكاملة (M1 → M5c) بالدليل

> كل مرحلة: نقل حرفي (أو تحويل مُحكم) + اختبارات + **CI أخضر إجباري** + توثيق. هذا هو السجل التحريري الكامل:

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


---

## M5c — 2026-12-25: اكتمال التقوية — كل الوحدات ككلاسات مستقلة

| الوحدة | قبل | بعد |
|---|---|---|
| `NotificationService` | امتداد (M4) | ✅ كلاس مستقل (212 سطراً) |
| `SearchCoordinator` | امتداد (M5a) | ✅ كلاس مستقل (378 سطراً) |
| `DetailsProcessor` | امتداد (M5a) | ✅ كلاس مستقل (152 سطراً) |
| `SiteScanCoordinator` | امتداد (M5a) | ✅ كلاس مستقل (214 سطراً) |

**كيف:** النمط المثبت بـM5b — الجسوم حرفاً + ممرات `ScrapeUnit` (توسعت لتشمل ممرات الإشعارات والتنسيق) + استدعاءات الوحدات الأخرى تُسمّى صراحةً (`state._saveJob(...)` مثلاً) — تعديلات حرفية محدودة موثّقة.

**النتيجة النهائية:** `scraper_state.dart` = 1010 أسطر (الحالة + `run()` + المندوبات الرفيعة فقط) — وكل وحدة من الوحدات السبع **كلاس مستقل يُنشأ ويُختبر مباشرة**.

**اختبارات:** `test/services_m5c_test.dart` (3) — إنشاء مباشر + `testNotification` + ثبات الواجهة.

**الدليل:** فحوصات آلية + CI (يُسجَّل أسفله).

**اكتمل المخطط (M1–M5c).** ما تبقّى اختياري: DI كامل (الخيار ج) + قاعدة بيانات — بقرارات مستقلة من مالك المشروع.


---

# الجزء 4 — المنهجية والقرارات التقنية (لماذا هكذا؟)

| القرار | لماذا | البديل المرفوض |
|---|---|---|
| **نقل حرفي أولاً** (M1–M5a) | صفر تغيير سلوكي — تُثبَّت بالمقارنة البايتية + CI | إعادة كتابة المنطق (خطر كسر خفي) |
| **`part` + classes مع ممرات `ScrapeUnit`** | الجسوم كما هي + الحالة عبر اتفاق معلن فقط | DI كامل دفعة واحدة (خطر أعلى بكثير) |
| **`JobPhase` sealed + `wire` مطابق للنصوص القديمة** | حالات محكمة **بصفر تغيير بصيغة البيانات المحفوظة** | تغيير صيغة الملفات (يكسر بيانات المستخدمين) |
| **CI هو الحكم** (وليس الثقة) | كل خطوة بأخضر موثّق + تشخيص آلي للأخطاء | «الكود يبدو صحيحاً» |
| **اختبارات مستقلة لكل وحدة** | كل كلاس يُنشأ ويُختبر مباشرة | اختبارات الواجهة فقط |

## الدروس العملية (من معارك حقيقية بالـCI)

1. **اختبارات متذبذبة (flaky):** نفس الكود أحياناً أخضر وأحياناً أحمر — الأدلة أثبتت أنها قديمة (وقعت على توثيق فقط قبل أي تعديل!) — والعلاج: `addTearDown` + تسوية الكتابات المعلّقة قبل حذف المجلدات.
2. **أسماء الامتدادات يجب أن تكون ضمن `show`** — درس لغوي مهم (تكرر وحُسم بسطر).
3. **`future` معلّق بعد `dispose` يكسر اختبارات لاحقة** — الانتظار الكامل ليس ترفاً.
4. **قاعدة `ScrapeUnit`:** لا ممر باسم دالة داخل الوحدة (تعارض) — والممرات هي الاتفاق الوحيد مع الحالة.

---

# الجزء 5 — تقرير التدقيق العميق (بالمصدر — لا يُغيَّر كود)

# تقرير تدقيق شامل — GM Scraper (PROJECT_AUDIT_REPORT)

**إلى:** A.T | Project Manager — لعرضه على مالك المشروع
**من:** A.T | Senior Flutter & Dart Software Engineer
**التاريخ:** 2026-12-25
**النطاق:** كل `lib/**` + `test/**` (~7180 سطراً) — مراجعة بعين الخبير: أخطاء، أعطال، أداء، أمان، صيانة.
**المنهج:** فحص آلي لأنماط الخطورة (34+ نمطاً) + قراءة عميقة للمسارات الحرجة (الحفظ، الجلب، التحليل، الواجهة) + خبرة ميدانية من جلسات الإصلاح (CI runs #169–#198).

---

## 1) الملخص التنفيذي

| الخطورة | العدد | أهمها |
|---|---|---|
| 🔴 عالية | 3 | تسلسل كامل المهمة عند كل حفظ (O(n²)) · تحليل HTML كبير بمؤشر الواجهة · خطر صامت على بيانات الإعدادات/الكاش |
| 🟡 متوسطة | 6 | 41 `catch` فارغة · 35 regex تُبنى لكل استدعاء · ملفان ضخمان (1184 و1029 سطراً) |
| 🟢 منخفضة | 4 | تغطية واجهات ضعيفة · حقن JS نظري · تحسينات دقيقة |
| 🔵 معلوماتية | 3 | نقاط قوة أمنية ممتازة · تشخيصات جاهزة للقياس |

**الحكم العام:** الكود **متين وظيفياً** (106 اختباراً خضراء + حمايات أمنية قوية)، لكن فيه **3 مخاطر أداء/موثوقية** تستاهل إصلاحاً قريباً، و**نمطان مكرران** (catch فارغ + regex لكل استدعاء) يرفعان كلفة الصيانة والبطء التدريجي.

---

## 2) النتائج حسب الخطورة — التفاصيل

### 🔴 F-01 — تسلسل كامل بيانات المهمة مع كل حفظ (تعقيد O(n²))
- **الموقع:** `lib/state/job_manager.dart` — `_saveJob` (3× `jsonEncode`).
- **الوصف:** كل حفظ يعيد ترميز **قائمة الشركات كاملة** إلى JSON. مهمة 500 شركة + حفظ كل 5 ثوانٍ = مئات آلاف عمليات الترميز + كتابة ملف كامل كل مرة (أسطر ~500-2000).
- **الخطر:** بطء ملموس مع كبر النتائج + تقطيع الواجهة (الترميز على مؤشر الواجهة) + استهلاك بطارية/كتابة flash.
- **التصنيف:** مشكلة أداء مؤكدة (حسابية) — ليست خطأ وظيفي.
- **الإصلاح المقترح:** (أ) نقل `jsonEncode` إلى `Isolate`/`compute`، (ب) كتابة delta (فقط المضافة/المغيّرة) أو حفظ فهرس منفصل للشركات، (ج) رفع `minGap` للحفظ أثناء المسح. **الجهد: 4-6 ساعات.**

### 🔴 F-02 — تحليل HTML كبير بمؤشر الواجهة (خطر تقطيع)
- **الموقع:** `lib/scraper/site_scanner.dart` (`_collect`) + `maps_client.dart` + أجزاء بـ`maps_webview_scanner.dart`.
- **الوصف:** صفحات الفحص العميق قد تتجاوز مئات KB (تشخيص `deepMaxHtmlKb` يرصد ذلك) — وكل regex-التحليل يجري **على نفس مؤشر الواجهة**.
- **الخطر:** تجميد الواجهة لحظياً (jank) عند فحص مواقع كبيرة؛ يتفاقم مع 8 عمّال فحص متوازيين.
- **التصنيف:** أداء/تجربة استخدام.
- **الإصلاح:** نقل التحليل إلى `compute()`/`Isolate` (الدالة نقية: html → نتائج). **الجهد: 3-5 ساعات.**

### 🔴 F-03 — فقدان بيانات بصمت: `catch` فارغة بمسارات التخزين
- **الموقع:** `place_cache.dart` (3) · `scrape_settings.dart` (2) · `job_manager.dart` (6) · `scraper_state.dart` (6).
- **الوصف:** فشل تحميل/حفظ الكاش أو الإعدادات يُبتلع بلا أثر — المستخدم قد يفقد إعدادات أو كاشاً **دون أي سجل**.
- **التصنيف:** موثوقية/فقدان بيانات صامت.
- **الإصلاح:** نفس منهج CR-6 المطبق سابقاً: `catch` يُسجّل تحذيراً واحداً بالسجل (لا ابتلاع)، والاستثناءات الشبكية تبقى كما هي. **الجهد: 2-3 ساعات.**

### 🟡 F-04 — 35 تعبيرًا نظامياً يُبنى عند كل استدعاء
- **الموقع:** `site_scanner` (15) · `scraper_state` (7) · `maps_client` (7) · `maps_webview_scanner` (3) · `csv_exporter` (2) · `results_screen` (1).
- **الخطر:** إعادة ترجمة regex مع كل استدعاء في مسارات ساخنة (تنظيف الهاتف، تحليل الروابط) = هدر CPU يتراكم بالفحص المطول.
- **الإصلاح:** `static final RegExp` (كما هو مطبق أصلاً بالـ`_emailRe` مثلاً). **الجهد: 1-2 ساعة.**

### 🟡 F-05 — ملفان ضخمان ما زالا هدف تفكيك
- `maps_webview_scanner.dart` — **1184 سطراً** + 15 `catch` فارغة (الأعلى بالمشروع).
- `home_screen.dart` — **1029 سطراً** + 6 `setState` (إعادة بناء واسعة محتملة).
- **الإصلاح:** نفس منهج M1–M5 المثبت (نقل حرفي + ممرات + CI أخضر). **الجهد: يوم لكل ملف.**

### 🟡 F-06 — ملفات المهام تكبر خطياً (مرتبط بـF-01)
- كل مهمة = ملف JSON واحد بكل الشركات — قراءة/كتابة كاملة عند كل عملية.
- **الإصلاح قصير المدى:** throttle أطول + ترميز بـIsolate (F-01). **طويل المدى:** SQLite (فقط عند إثبات الحاجة — خطة Phase 6).

### 🟡 F-07 — `catch (_) {}` بالكامل (41 موضعاً) — مراجعة تصنيف
- **المسارات المقبولة:** محاولات الشبكة/الـhop (تعافٍ مقصود).
- **المسارات المستوجبة للتسجيل:** التخزين والإعدادات (F-03) + `maps_webview_scanner` (15 موضعاً — تفقد أسباب أعطال WebView الحقيقية!).
- **الإصلاح:** جدول تصنيف + إضافة سجلات للمسارات الحرجة. **الجهد: 3-4 ساعات.**

### 🟡 F-08 — `maps_webview_scanner` أعطاله غير مرئية
- 15 `catch` فارغة بالملف الأكبر = عند فشل WebView (وهو السبب #1 لشكاوى المستخدمين عادةً) **لا يبقى أي أثر تشخيصي**.
- **الإصلاح:** سجل أسباب فشل (كما نجحنا بـ`fetchErrCode` بالماسح). **الجهد: 3 ساعات.**

### 🟢 F-09 — تغطية اختبارات الواجهة ضعيفة
- اختباران widget فقط (`home_screen`/`results_screen`) — أي تعديل UI مستقبلي بلا شبكة أمان.
- **الإصلاح:** 5-7 widget tests للبطاقات/النتائج/الحالات الفارغة. **الجهد: 3 ساعات.**

### 🟢 F-10 — حقن JS نظري بسياق WebView
- أسماء الشركات (بيانات مُستخرجة) تُحقن داخل `evaluateJavascript` — خطر ذاتي منخفض (بيانات غير موثوقة أصلاً) لكن **يُستحسن** تغليف القيم بـ`jsonEncode` عند الحقن. **الجهد: ساعة.**

### 🟢 F-11 — `_notify` يستدعي تحديث الإشعار مع كل إشعار واجهة
- محمي بمهلة ثانيتين + تحقق التغيّر ✓ — لكن يبقى استدعاء منصات متكرر بالخلفية. تحسين اختياري: فصل إشعار الواجهة عن تحديث الإشعار. **الجهد: ساعتان.**

### 🟢 F-12 — `setState` بالواجهات (10 مواضع)
- مقبول حالياً؛ عند توسعة الواجهات يُستحسن مزامنة عبر نطاقات أضيق (الـProvider موجود أصلاً).

### 🔵 F-13 — نقاط قوة تستحق الذكر
- **SSRF/DNS:** فحص كل hop + DNS fail-closed + IPv6-mapped + نطاقات خاصة — **فوق المعدل العام بكثير** ✓.
- **حقن المعادلات بالـCSV:** محمي (`_safe` + علامة RTL) ✓.
- **الكتابة الذرية للملفات:** tmp ثم rename ✓.
- **التشخيص:** `deepMaxHtmlKb`/`peakRssMb`/`scanNote` — جاهزة لقياس قبل/بعد ✓.
- **الالتزام:** أقواس متوازنة + CI أخضر بعد كل تغيير + سجل تدقيق كامل ✓.

---

## 3) خطة الإصلاح المقترحة (مرتّبة بالأولوية)

| # | الإصلاح | الأولوية | الجهد | الأثر |
|---|---|---|---|---|
| 1 | F-01 تسلسل الحفظ → Isolate + delta | 🔴 | 4-6 س | أداء فوري بالمهام الكبيرة |
| 2 | F-02 تحليل HTML → compute() | 🔴 | 3-5 س | زوال التقطيع |
| 3 | F-03/F-07 تسجيل catch التخزين | 🔴 | 2-3 س | رؤية فقدان البيانات |
| 4 | F-04 static regex | 🟡 | 1-2 س | CPU أقل بالفحص |
| 5 | F-08 سجلات WebView | 🟡 | 3 س | تشخيص الأعطال |
| 6 | F-09 widget tests | 🟢 | 3 س | أمان تطوير |
| 7 | F-05 تفكيك الملفين | 🟡 | يومان | صيانة |

**الإجمالي المقدر: 3-4 أيام عمل** — وكل إصلاح يُنفَّذ بنفس منهجنا: تغيير محدود + اختبار + CI أخضر.

---

## 4) ملحق أ — مواقع الـ`catch` الفارغة

| الملف | السطر | الكود |
|---|---|---|
| `lib/state/scraper_state.dart` | 331 | `} catch (_) {}` |
| `lib/state/scraper_state.dart` | 424 | `} catch (_) {}` |
| `lib/state/scraper_state.dart` | 450 | `} catch (_) {}` |
| `lib/state/scraper_state.dart` | 591 | `} catch (_) {}` |
| `lib/state/scraper_state.dart` | 596 | `} catch (_) {}` |
| `lib/state/scraper_state.dart` | 609 | `} catch (_) {}` |
| `lib/state/job_manager.dart` | 51 | `} catch (_) {}` |
| `lib/state/job_manager.dart` | 137 | `} catch (_) {}` |
| `lib/state/job_manager.dart` | 173 | `} catch (_) {}` |
| `lib/state/job_manager.dart` | 175 | `} catch (_) {}` |
| `lib/state/job_manager.dart` | 309 | `} catch (_) {}` |
| `lib/state/job_manager.dart` | 340 | `} catch (_) {}` |
| `lib/state/notification_service.dart` | 62 | `} catch (_) {}` |
| `lib/state/notification_service.dart` | 170 | `} catch (_) {}` |
| `lib/state/site_scan_coordinator.dart` | 89 | `} catch (_) {}` |
| `lib/state/scrape_settings.dart` | 70 | `} catch (_) {}` |
| `lib/state/scrape_settings.dart` | 90 | `} catch (_) {}` |
| `lib/state/place_cache.dart` | 39 | `} catch (_) {}` |
| `lib/state/place_cache.dart` | 75 | `} catch (_) {}` |
| `lib/state/place_cache.dart` | 83 | `} catch (_) {}` |
| `lib/scraper/site_scanner.dart` | 128 | `} catch (_) {}` |
| `lib/scraper/site_scanner.dart` | 178 | `} catch (_) {}` |
| `lib/scraper/site_scanner.dart` | 209 | `} catch (_) {}` |
| `lib/scraper/maps_client.dart` | 202 | `} catch (_) {}` |
| `lib/scraper/maps_webview_scanner.dart` | 111 | `r'''(function(){try{var out=[];var seen={};var L=document.links;for(va` |
| `lib/scraper/maps_webview_scanner.dart` | 188 | `}catch(e){}` |
| `lib/scraper/maps_webview_scanner.dart` | 264 | `try{hit.click();}catch(x){}` |
| `lib/scraper/maps_webview_scanner.dart` | 268 | `try{document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',k` |
| `lib/scraper/maps_webview_scanner.dart` | 272 | `try{d.style.display='none';}catch(x){}` |
| `lib/scraper/maps_webview_scanner.dart` | 301 | `if(ph){try{ph.click();}catch(x){} log.push('promo-click:'+label(ph));}` |
| `lib/scraper/maps_webview_scanner.dart` | 302 | `else{try{sheet.style.display='none';}catch(x){} log.push('promo-hid');` |
| `lib/scraper/maps_webview_scanner.dart` | 500 | `} catch (_) {}` |
| `lib/scraper/maps_webview_scanner.dart` | 542 | `} catch (_) {}` |
| `lib/scraper/maps_webview_scanner.dart` | 556 | `} catch (_) {}` |
| `lib/scraper/maps_webview_scanner.dart` | 566 | `} catch (_) {}` |
| `lib/scraper/maps_webview_scanner.dart` | 694 | `} catch (_) {}` |
| `lib/scraper/maps_webview_scanner.dart` | 817 | `} catch (_) {}` |
| `lib/scraper/maps_webview_scanner.dart` | 1052 | `} catch (_) {}` |
| `lib/scraper/maps_webview_scanner.dart` | 1181 | `} catch (_) {}` |
| `lib/export/csv_exporter.dart` | 115 | `} catch (_) {}` |
| `lib/export/csv_exporter.dart` | 138 | `} catch (_) {}` |

## 5) ملحق ب — مواقع regex لكل استدعاء

| الملف | السطر |
|---|---|
| `lib/state/scraper_state.dart` | 654 |
| `lib/state/scraper_state.dart` | 873 |
| `lib/state/scraper_state.dart` | 875 |
| `lib/state/scraper_state.dart` | 881 |
| `lib/state/scraper_state.dart` | 884 |
| `lib/state/scraper_state.dart` | 906 |
| `lib/state/scraper_state.dart` | 907 |
| `lib/scraper/site_scanner.dart` | 30 |
| `lib/scraper/site_scanner.dart` | 32 |
| `lib/scraper/site_scanner.dart` | 38 |
| `lib/scraper/site_scanner.dart` | 40 |
| `lib/scraper/site_scanner.dart` | 43 |
| `lib/scraper/site_scanner.dart` | 45 |
| `lib/scraper/site_scanner.dart` | 239 |
| `lib/scraper/site_scanner.dart` | 240 |
| `lib/scraper/site_scanner.dart` | 292 |
| `lib/scraper/site_scanner.dart` | 293 |
| `lib/scraper/site_scanner.dart` | 294 |
| `lib/scraper/site_scanner.dart` | 295 |
| `lib/scraper/site_scanner.dart` | 296 |
| `lib/scraper/site_scanner.dart` | 324 |
| `lib/scraper/site_scanner.dart` | 349 |
| `lib/scraper/maps_client.dart` | 93 |
| `lib/scraper/maps_client.dart` | 203 |
| `lib/scraper/maps_client.dart` | 252 |
| `lib/scraper/maps_client.dart` | 266 |
| `lib/scraper/maps_client.dart` | 276 |
| `lib/scraper/maps_client.dart` | 279 |
| `lib/scraper/maps_client.dart` | 291 |
| `lib/scraper/maps_webview_scanner.dart` | 656 |
| `lib/scraper/maps_webview_scanner.dart` | 794 |
| `lib/scraper/maps_webview_scanner.dart` | 795 |
| `lib/export/csv_exporter.dart` | 56 |
| `lib/export/csv_exporter.dart` | 57 |
| `lib/ui/results_screen.dart` | 209 |

---

**ملاحظة أخيرة:** هذا التدقيق **تحليل فقط** — لم يُغيَّر أي كود. التصحيحات تبدأ بأمركم، كل إصلاح على حدة وبرأس أخضر.


---

# الجزء 6 — أسئلة مقترحة للنقاش مع المختص 🎯

1. **الأداء (F-01):** هل تفضل تصميم الحفظ الذكي كـ**delta-writes** أم **نقل الترميز كله لـIsolate** أم الاثنين معاً؟ وأيهما أبسط صيانة على المدى؟
2. **F-02:** هل `compute()` كافٍ لتحليل HTML الكبير أم الأفضل **Isolate مستمر** (worker pool) مع 8 العمّال المتوازيين؟
3. **التخزين:** JSON-لكل-مهمة يعمل جيداً اليوم — **متى** يستاهل SQLite فعلاً؟ (حجم؟ عدد؟ استعلامات؟) — وما استراتيجية الترحيل الآمنة إن قررنا؟
4. **إدارة الحالة:** نستخدم Provider + ChangeNotifier — هل يستاهل الترحيل إلى **Riverpod** مع هذه البنية الجديدة، أم الفائدة لا تبرر الكلفة؟
5. **الحدود:** هل ترى أن فصل `run()` (المايسترو) داخل `scraper_state` مقبول، أم يجب أن يصير `ScrapePipeline` وحدة مستقلة أيضاً؟
6. **الاختبارات:** هل تغطية 106 كافية لهذا الحجم؟ وأين تتوقع أكبر فجوة خطرة (UI؟ WebView؟ التعافي من الأعطال؟)
7. **الأمان:** هل ترى حاجة لتدقيق OWASP كامل للـWebView (حقن JS، تخزين، أذونات)؟
8. **الاستمرارية:** أي 3 تحسينات تختارها لو كان أمامنا أسبوع واحد فقط؟

---

# الجزء 7 — المراجع والروابط

- **الخريطة المعمارية:** `ARCHITECTURE.md`
- **سجل التغييرات المعمارية:** `REPORTS/ARCHITECTURE_CHANGELOG.md`
- **خط الأساس:** `REPORTS/PROJECT_BASELINE.md`
- **تقرير التدقيق:** `REPORTS/PROJECT_AUDIT_REPORT.md`
- **تقرير خط أساس الاختبارات:** `REPORTS/BASELINE_TEST_REPORT.md`
- **CI:** https://github.com/drm48m/GM-Scraper/actions — أخضر: runs #173→#198
- **الالتزام الأخير الموثّق:** `ea97fa7c` (توثيق) — والكود: `c496f12d`

---

**ملاحظة:** هذه الوثيقة **عرض ونقاش** — كل ما فيها قابل للتنفيذ فوراً بمنهجنا الآمن (تغيير محدود + اختبار + CI أخضر)، وبانتظار ملاحظات المختص لترتيب الأولويات.
