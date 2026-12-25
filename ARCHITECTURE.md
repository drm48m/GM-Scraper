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
- `createJob(query, city, grid)`
- `deleteJob(id)` / `openJob(id)`
- `findIncompleteJob(query, city)`
- `jobById(id)` / `sortedJobs` / `incompleteJobs` / `savedResultsJobs`
- الثابت: `kMaxSavedJobs` (20)

### 2.6 `lib/state/cache_repository.dart` — الكاش 📦
**المسؤولية:** تذكّر ما جُمع سابقاً حتى لا يُعاد العمل.
- `PlaceCache` (موجود اليوم بـ`lib/state/place_cache.dart`)
- `_identityFor(lead)` / `_applyCache(l)` / `_cacheLeads()` / `clearCache()`
- `cacheSize`

### 2.7 `lib/state/quota_tracker.dart` — الحصة والقياس 📊
**المسؤولية:** حصة جوجل (40 صفحة/ساعة) + قياسات المعايرة.
- `_detailTimes`, `_detailQuotaOk()`, `_recordDetail()`, `_loadDetailTimes()`
- `quotaResumeAt`
- `_detailSecSamples` / `_siteSecSamples` / `_deepSecSamples`, `calibrated`, `estimateNow`

### 2.8 `lib/state/notification_service.dart` — الإشعارات 🔔
**المسؤولية:** الإشعار الأمامي والخدمة الدائمة.
- `pushTitleFor(...)` / `pushBodyFor(...)` (ثابتتان)
- `_pushTitle()` / `_pushBody()` / `_pushNotification()`
- `_startForeground()` / `testNotification()` / `describeServiceResult()`
- `_schedulePush()` / `notificationState`

### 2.9 `lib/state/search_coordinator.dart` — مرحلة البحث 🔍
**المسؤولية:** التنقل بالخرائط وجمع بطاقات الشركات.
- `_phaseSearch(...)` / `_searchWithRetry(...)`
- `_noFeedMessage()` / `_afterGooglePage()` / `_handleBlock(...)`

### 2.10 `lib/state/details_processor.dart` — مرحلة التفاصيل 📋
**المسؤولية:** فتح صفحة كل شركة وجمع بياناتها.
- `_phaseEnrich(...)` / `_applyDetails(l, d)` / `_applySocialWebsite(l, raw)`

### 2.11 `lib/state/site_scan_coordinator.dart` — مرحلة المواقع 🌐
**المسؤولية:** فحص موقع كل شركة (إيميلات + سوشال) والفحص العميق.
- `_phaseScan(scanner, siteBrowser)`

### 2.12 `lib/state/scraper_state.dart` — الوجه المألوف 🎛️ (يبقى)
**المسؤولية:** حالة الواجهة + بدء المهمة + التنسيق العام.
- الحالة: `leads`, `running`, `status`, `phaseLabel`, `progress`, `lastError`
- `run(query, city, ...)` — المايسترو الذي يرتّب المراحل
- `init()` / `dispose()` / `refresh()`
- المؤقتات ودورة الحياة: `_startHeartbeat()`, `_beat()`, `onAppResumed()`, `onAppPaused()`
- الواجهة العامة (delegates): كل دالة قديمة تبقى بنفس الاسم وتحيل للخدمة الجديدة

### ملفات موجودة أصلاً (لا تُنقل)
`lib/models/lead.dart` · `lib/models/job_meta.dart` · `lib/export/csv_exporter.dart` · `lib/scraper/site_scanner.dart` · `lib/scraper/maps_client.dart` · `lib/scraper/maps_webview_scanner.dart` · `lib/core/...` · `lib/ui/...`

---

## 3) خارطة الطريق (حالة كل مرحلة)

| المرحلة | المحتوى | الحالة |
|---|---|---|
| M1 | `estimate.dart` + `scrape_settings.dart` + `job_log.dart` | ✅ مكتملة (2026-12-24) |
| M2 | `job_repository.dart` + `cache_repository.dart` | ✅ مكتملة ومُعتمدة (2026-12-24) — CI: `🎉 88 tests passed` (run #181)؛ `_saveJob`/`_loadJobs` انتقالا فعلياً إلى M3 |
| M3 | `job_manager.dart` + `quota_tracker.dart` | ✅ مكتملة ومُعتمدة (2026-12-24) — CI: `🎉 92 tests passed` (run #184) |
| M4 | `notification_service.dart` | ✅ مكتملة ومُعتمدة (2026-12-24) — CI: `🎉 95 tests passed` (run #186) |
| M5 | المراحل الثلاث (9-11) | ✅ **M5a + M5b + M5c مكتملة** (2026-12-25) — كل الوحدات السبع ككلاسات مستقلة + ScrapeUnit + JobPhase محكمة — CI: `🎉 106 tests passed` (run #198) |

**القاعدة الذهبية لكل مرحلة:** نفس الاختبارات خضراء قبل وبعد (76) + CI أخضر + سطر بهذا الملف + سطر بـ`REPORTS/ARCHITECTURE_CHANGELOG.md`.

---

## 4) قواعد التحديث (نلتزم بها دائماً)

1. أي تعديل على أي خدمة ← أضف سطرًا إلى «سجل التحديثات» بالأسفل.
2. أي دالة جديدة ← أضفها إلى جدول ملفها في القسم 2.
3. أي ملف خدمة جديد ← أضفه للجدولين (الدليل السريع + القسم 2).
4. لا تحذف أسطر من السجل — القديم تاريخ يُفيد.

---

## 5) سجل التحديثات

| التاريخ | التعديل | الملف المتأثر | بواسطة |
|---|---|---|---|
| 2026-12-24 | إنشاء الملف — نسخة 1.0 (المخطط الكامل) | هذا الملف | A.T Engineer |
| 2026-12-24 | **M1 مكتملة:** نقل `estimate.dart` + `scrape_settings.dart` + `job_log.dart` حرفاً بحرف + اختبارات M1 | الملفات الجديدة + `scraper_state.dart` (2477 ← 2301 سطراً) | A.T Engineer |
