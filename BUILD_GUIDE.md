---
author: Cherry Studio
AIGC:
  Label: "1"
  ContentProducer: CherryStudio
  ProduceID: 01a24d13-3dbb-77db-b4c7-c3118eefc110
  ReservedCode1: ""
  ContentPropagator: CherryStudio
  PropagateID: 01a24d13-3dbb-77db-b4c7-c3118eefc110
  ReservedCode2: ""
---
# دليل البناء — Maps Lead Kit (Flutter)

تطبيق أندرويد لاستخراج Leads من خرائط جوجل (إيميلات، هواتف، سوشال ميديا)
وتصديرها CSV — بدون Google Places API وبدون مفاتيح.

## 1) المتطلبات
- Flutter SDK (3.x) مثبّت على جهازك: https://docs.flutter.dev/get-started/install
- Android Studio أو Flutter command-line tools
- جوال أندرويد (أو محاكي) للاختبار

## 2) هيكل الملفات — ضع كل ملف في مكانه

    maps_lead_kit/
    ├── pubspec.yaml              ← ملف pubspec.yaml
    └── lib/
        ├── main.dart             ← ملف main.dart
        ├── models/
        │   └── lead.dart         ← ملف lead.dart
        ├── scraper/
        │   ├── maps_client.dart  ← ملف maps_client.dart  (قلب التطبيق)
        │   └── site_scanner.dart ← ملف site_scanner.dart
        ├── export/
        │   └── csv_exporter.dart ← ملف csv_exporter.dart
        ├── state/
        │   └── scraper_state.dart← ملف scraper_state.dart
        └── ui/
            ├── home_screen.dart      ← ملف home_screen.dart
            ├── results_screen.dart   ← ملف results_screen.dart
            └── settings_screen.dart  ← ملف settings_screen.dart

## 3) أوامر البناء خطوة بخطوة

    cd maps_lead_kit
    flutter create .        # يولّد مجلد android و ios حول الكود
    flutter pub get
    flutter run             # للتجربة على جوالك

قبل البناء النهائي أضف إذن الإنترنت في:
android/app/src/main/AndroidManifest.xml

    <uses-permission android:name="android.permission.INTERNET"/>

ثم ابنِ ملف APK:

    flutter build apk --release

ملف APK يظهر في:
build/app/outputs/flutter-apk/app-release.apk

انسخه للجوال وثبّته مباشرة (فعّل "التثبيت من مصادر غير معروفة").

## 4) بناء APK بحجم أصغر (موصى)

    flutter build apk --release --split-per-abi

## 5) كيف يعمل التطبيق
1. maps_client.dart يجلب صفحة نتائج البحث من واجهة Google Maps الويب
   ويستخرج: الاسم، الهاتف، الموقع، التصنيف، العنوان، التقييم، معرف المكان.
2. الموقع (المدينة) يتحول لإحداثيات عبر Nominatim (مجاني وبدون مفتاح).
3. نطاق البحث (Grid) ينشئ عدداً من النقاط حول مركز المدينة لتجاوز
   حد النتائج لكل بحث، ثم يزيل التكرارات حسب place_id.
4. site_scanner.dart يزور موقع كل شركة ويستخرج:
   - الإيميلات (مع فلترة النفايات مثل no-reply و example.com)
   - روابط Instagram / Facebook / LinkedIn / TikTok / YouTube / X
   - هل يستخدم إعلانات Meta أو Google أو Analytics (مثل --tech)
   - هل الموقع متوافق مع الجوال
5. intent_score (درجة السخونة): إيميل (40) + هاتف (15) + بدون إعلانات (25)
   + موقع غير متوافق مع الجوال (20). كلما زادت الأفضلية للبيع.
6. التصدير CSV مع BOM ليفتح في إكسيل بشكل صحيح، مع زر مشاركة.

## 6) ملاحظات مهمة واقعية
- محلل صفحة جوجل (maps_client.dart: الدوال _parse و _fromWindow) يعمل
  بالـ heuristics لأن جوجل لا تملك واجهة رسمية مجانية. عند أول تشغيل
  جرّب "نطاق صغير" وراجع النتائج. إذا تغيّر بنية صفحة جوجل، التعديل
  يكون في maps_client.dart فقط.
- جرّب أولاً بالإنجليزية (coffee shops in Dubai) لأن حقول الصفحة
  الإنجليزية أثبت.
- لتجربة سريعة على ويندوز: flutter build apk وينتقل للجوال مباشرة.
- استخدم التطبيق بشكل مسؤول وبسرعات معقولة (الإعدادات: التأخير بين الطلبات).

## 7) خارطة الطريق المقترحة (المرحلة الثانية)
- حفظ النتائج محلياً (SQLite) لتراكم المهام.
- تصدير Excel متعدد الأوراق + مشاركة مباشرة للواتساب.
- Proxies (HTTP/SOCKS5) في الإعدادات لمهام كبيرة.
- إشعارات عند انتهاء المهمة + تشغيل المهام في الخلفية.
