# BASELINE_TEST_REPORT — Phase 2: خط أساس الاختبارات (GM-Scraper)

**التاريخ:** 2026-12-24 | **المنفّذ:** A.T | Senior Flutter & Dart Engineer
**طريقة التنفيذ:** GitHub Actions هو منفّذ الاختبارات (بيئة التنفيذ بلا Flutter SDK) — كل النتائج أدناه **تشغيلات CI فعلية**، لا ادعاءات.

## 1) نتائج التشغيلات الفعلية

| Run | الالتزام | الحدث | النتيجة | الخطوة الفاشلة | الرابط |
|---|---|---|---|---|---|
| #169 | `1fe7e534` (TASK #11) | workflow_dispatch | ✅ success | — | https://github.com/drm48m/GM-Scraper/actions/runs/51431942316 |
| #170 | `3284952c` (TASK #12) | push | ❌ **failure** | **Unit tests** | https://github.com/drm48m/GM-Scraper/actions/runs/51648727235 |
| #171 | `3284952c` (TASK #12) | workflow_dispatch | ❌ **failure** | **Unit tests** | https://github.com/drm48m/GM-Scraper/actions/runs/51648821690 |
| #172 | `86d27ad0` (Phase 0 docs) | push | ❌ failure | Unit tests | https://github.com/drm48m/GM-Scraper/actions/runs/51655999696 |
| **#173** | **`dea31fd4` (تصحيح B2)** | push | ✅ **success** | — | https://github.com/drm48m/GM-Scraper/actions/runs/51656803786 |

### خطوات run #173 (كلها ✅ — النص الحرفي لحالات الخطوات)
```
Set up job => success
Run actions/checkout@v4 => success
Run actions/setup-java@v5 => success
Read app version from pubspec.yaml => success
Run subosito/flutter-action@v2 => success
Print Flutter version => success
Cache Gradle packages => success
Generate Android platform => success
Install native MediaStore bridge => success
Patch AndroidManifest (permissions, label) => success
Declare foreground service in app manifest (hotfix6) => success
Configure release signing => success
Install dependencies => success
Analyze (errors fail the build; infos and warnings do not) => success
Patch plugin ProGuard file (Gradle 9 compatibility) => success
Ensure foreground service type (Android 14+) => success
Build APK (with retry) => success
Verify APK signature => success
Verify APK manifest (service + permissions) => success
Unit tests => success   ✅
```

## 2) تشخيص الفشل السابق (مهم للمراجعة)

**الاكتشاف:** التزام بطاقة #12 (`3284952c`) كسر الاختبارات — وهذا يتناقض مع مبدأ "لا تغيير وظيفي"؛ السبب ليس الكود بل **اختباران قديمان يُثبِّتان الحد الأعلى القديم نفسه** الذي أمر المستخدم بإزالته:

```dart
// test/blockers_b2_b3_b5_test.dart — قبل التصحيح
expect(got, hasLength(3)); // 2 محفوظة + أفضل جديد واحد   ← يُثبت القص عند 3!
expect(got, hasLength(5)); // لا يقل عن العدد المحفوظ      ← يُثبت السقف!
```

اختبارات B2 كُتبت قديماً لحماية "المحفوظة لا تُفقد" (عندما كان الحد `max(3, pinned.length)`)، لكنها صارت **تناقض المتطلبات الجديدة** (بطاقة #12 + أمر المستخدم: "ما بدي أفقد ولا حاجة").

**التصحيح (التزام `dea31fd4`):** تحديث الافتراضين فقط — **بدون حذف أي اختبار** — إلى السلوك الجديد المطلوب:
```dart
expect(got, hasLength(6));  // 2 محفوظة + 4 جديدة — بلا قص (TASK CARD #12)
expect(got, hasLength(15)); // 5 محفوظة + 10 جديدة — بلا قص (TASK CARD #12)
```
الهدف الحامي للاختبارات (المحفوظة تبقى أولاً ولا تُفقد) **باقٍ كما هو**؛ المتغير هو عدد الإيميلات النهائية فقط.

## 3) خط الأساس المعتمد للعمل القادم

- **خط الأساس الأخضر (مرجع Phase 4):** `dea31fd4a1593b8398d781dc94ad982afab0cd13` — run #173 ✅
- مجموع الاختبارات: **76** (`smoke_test.dart`: 67 + `blockers_b2_b3_b5_test.dart`: 9) — قياس برمجي مباشر من ملفات الاختبارات.
- أي تغيير قادم (بدءاً من تفكيك `scraper_state.dart`) يجب أن يُبقي run أخضر بنفس الحالات.

## 4) قيود شفافة (لا تتلفيق)

1. **نص مخرجات `flutter test` الحرفي (سطور "All tests passed") غير قابل للقراءة عبر API غير المُصادَق** (تحميل السجلات يرجع 403). الدليل القابل للتحقق هو **نتيجة الخطوة نفسها** (`Unit tests => success`) + حالة الـrun الكاملة (success). إن أردتم النص الحرفي الحرفي: تُسقَط من صفحة الـrun باليد، أو تُفعَّل قراءة السجلات عبر GitHub MCP المُصادَق.
2. عدد الاختبارات مقيس برمجياً من الملفات (76) — قد يختلف العرض بسيطاً عن مخرج العدّاد حسب الصيغة.
3. `flutter analyze` ناجح كخطوة مستقلة (الخطوة: "Analyze (errors fail the build...)") ✅.

## 5) معايير قبول Phase 2

| المعيار | الحالة | الدليل |
|---|---|---|
| تشغيل كامل لحزمة الاختبارات | ✅ | run #173 — Unit tests => success |
| تسجيل الإخفاقات الموجودة مسبقاً | ✅ | القسم 2 — runs #170/#171/#172 + السبب الجذري |
| التمييز بين فشل قائم وفشل مُسبَّب | ✅ | الفشل سببه افتراضات اختبار قديمة، صُحِّح بتوثيق كامل |
| لا حذف ولا تعطيل اختبارات | ✅ | تحديث افتراضين فقط + تعليق يوثق تغيير المتطلبات |
| flutter analyze | ✅ | خطوة Analyze => success |
| خط أساس أخضر للعمل القادم | ✅ | `dea31fd4` = المرجع |

**الحالة:** Phase 2 مكتملة — الخطوة التالية (Phase 1 تدقيق / Phase 3.2–3.4 / Phase 4 تفكيك `scraper_state.dart`) تنطلق من `dea31fd4` فوق خط أساس أخضر موثّق.
