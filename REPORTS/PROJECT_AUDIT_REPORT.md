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

### ✅ F-01 — تسلسل كامل بيانات المهمة مع كل حفظ (تعقيد O(n²)) — **مُصلَّح (M6)**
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
