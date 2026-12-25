# PROJECT_BASELINE — Phase 0: خط الأساس (GM-Scraper)

**التاريخ:** 2026-12-24 | **المنفّذ:** A.T | Senior Flutter & Dart Engineer | **المرحلة:** Phase 0 (خط الأساس) + تهيئة Phase 2

## 1) تعريف المشروع
- المستودع: `drm48m/GM-Scraper` — الفرع الافتراضي: `main`
- الحزمة: `maps_lead_kit` — الإصدار: **1.6.2+37** (`pubspec.yaml`)
- **خط الأساس (الالتزام المرجعي):** `3284952c5f75e8b0aed7df294acabb6efd70a504`
  — "fix: TASK #12 — إزالة كل حدود الإيميلات + فتح كل صفحات التواصل (لا فقدان بيانات)"
- كل القياسات أُخذت **قبل أي تعديل جديد** عبر GitHub API — وهي مرجع إثبات "لا تغيير وظيفي".

## 2) بيئة البناء (من pubspec.yaml + build-apk.yml)
- Dart: `>=3.0.0 <4.0.0` — Flutter: `>=3.33.0`
- التبعيات: dio ^5.4.0 · flutter_inappwebview >=6.0.0 <6.1.4 · provider ^6.1.1 · share_plus ^9.0.0 · path_provider ^2.1.2 · permission_handler ^11.0.0 · flutter_foreground_task ^8.1.0 · shared_preferences ^2.2.2 · url_launcher ^6.2.5 · wakelock_plus >=1.2.0 <3.0.0 · cupertino_icons ^1.0.6
- تبعيات التطوير: flutter_test · flutter_lints ^4.0.0 (`analysis_options.yaml` → `package:flutter_lints/flutter.yaml`)
- CI: GitHub Actions — `.github/workflows/build-apk.yml` (368 سطراً) — `ubuntu-latest` + Java temurin 17
- **المشغّلات الأصلية:** `push` إلى `main` + `workflow_dispatch` يدوي فقط — لا يوجد مشغّل `pull_request` (انظر الانحراف D1)

## 3) بنية المشروع (مقاسة عبر GitHub API)
| المسار | النوع | الأسطر / الاختبارات |
|---|---|---|
| `lib/main.dart` | ملف | 1756 بايت |
| `lib/core` · `lib/export` · `lib/models` · `lib/scraper` · `lib/state` · `lib/ui` | مجلدات | — |
| `lib/scraper/site_scanner.dart` | ملف | 512 سطراً |
| `lib/export/csv_exporter.dart` | ملف | 149 سطراً |
| `lib/state/scraper_state.dart` | ملف | **2477 سطراً / 96,925 بايت** (مُثبت بالقراءة الكاملة — و2301 بعد M1، و2270 بعد M2، و1823 بعد M3، و1628 بعد M4، و925 بعد M5a، و966 بعد M5b (+ state_unit وjob_phase)، و1010 بعد M5c (كل الوحدات ككلاسات)) |
| `test/smoke_test.dart` | ملف | 950 سطراً — **67 اختباراً** |
| `test/blockers_b2_b3_b5_test.dart` | ملف | 130 سطراً — **9 اختبارات** |
| `android_assets/` | مجلد | أصول (سكربتات/حقن صفحات) |
| `BUILD_GUIDE.md` · `README.md` | توثيق | — |
| `pubspec.lock` | ملف | 24920 بايت |

**مجموع اختبارات خط الأساس: 76 اختباراً** (67 smoke + 9 blockers).

### ملاحظات معمارية مهمة (نتائج فحص خط الأساس)
1. **لا يوجد مجلد `android/` أو `ios/` بالمستودع** — يُولَّد وقت البناء بأمر `flutter create .` حسب `BUILD_GUIDE.md`. أي عمل على Gradle/Manifest يتم على المولَّد وقت البناء.
2. `.gitignore` يحمي أسرار التوقيع (`key.properties`, `*.jks`, `*.keystore`, `*.b64`) و`build/` و`.dart_tool/` — لا أسرار بالمستودع.
3. **تصحيح معلومة تاريخية (مُحسوم):** بطاقة المهمة #13 تذكر `scraper_state.dart` = 2477 سطراً — **وهذا صحيح** ومُثبت بالقراءة الكاملة. الرقم 1810 الذي ظهر بين التقارير كان قراءة جزئية (حد 64KB). بعد استخراج M1 صار الملف **2301 سطراً**، وما زال God Class رقم 1 (يقع عليه M2–M5).

## 4) حالة التسليمات السابقة — تحقّق مباشر من الكود (commit 3284952c)
| البند | الحالة |
|---|---|
| لا يوجد `take(3)` في `_pick` ولا في `CsvExporter.build` | ✅ مُتحقَّق برمجياً |
| لا يوجد شرط `emails.length < 2` ولا `break` عند إيميلين | ✅ مُتحقَّق برمجياً |
| ترتيب المحفوظة أولاً (`_pick(..., Set<String> pinned)`) | ✅ مُتحقَّق برمجياً |
| منع تكرار فتح الصفحة (`openedTargets`) | ✅ مُتحقَّق برمجياً |
| خيط الاختبار `fetcher` (اختبارات offline) | ✅ مُتحقَّق برمجياً |
| فلتر التصدير `emailRe`/`kEmailPattern` مُزال | ✅ مُتحقَّق برمجياً |

## 5) النسخة الاحتياطية (Baseline Backup)
- النسخة الأصلية المحفوظة = **تاريخ Git نفسه + التزام خط الأساس** أعلاه (immutable).
- **انحراف D2** عن خطة التفكيك المقترحة (مجلدا `ORIGINAL_BACKUP/` و`WORKING_PROJECT/`): لم تُنشأ مجلدات مكررة داخل المستودع — مضاعفة شجرة المشروع داخل git تلوّث التاريخ وتضاعف الحجم؛ البدائل المعمول بها مهنياً: التزام خط الأساس + فرع تطوير منفصل + PR للمراجعة والاعتماد.

## 6) الانحرافات
- **D1 — تعديل بسيط على الـworkflow (يحتاج اعتمادكم قبل الدمج):** أُضيف مشغّل `pull_request` إلى `build-apk.yml` ليُشغَّل CI على كل Pull Request. السبب: المشغّلات الحالية (push/main + يدوي) لا تتيح تحقّقاً آلياً من الفروع، والبروتوكول المتفق عليه يتطلب "flutter test = النص الفعلي" بعد كل خطوة. التغيير سطراً واحداً ولا يمس خطوات البناء أو التوقيع إطلاقاً.
- **D2** — انظر القسم 5.

## 7) حالة مخرجات المرحلة
- ✅ النسخة الأصلية محفوظة (التزام خط基礙 + Git history)
- ✅ نسخة التطوير = الفرع `phase0-2-baseline`
- ✅ `REPORTS/PROJECT_BASELINE.md` (هذا الملف)
- ⏳ `REPORTS/BASELINE_TEST_REPORT.md` — يُسلَّم فور أول تشغيل CI على هذا الفرع (عبر D1 أو تشغيلاً يدوياً من صفحة Actions)

**الحالة:** Phase 0 مكتملة. Phase 2 (خط أساس الاختبارات بالنص الحرفي) تنتظر أول تشغيل CI.
