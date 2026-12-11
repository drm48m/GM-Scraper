# GM Scraper 🗺️

**GM Scraper** — تطبيق أندرويد (Flutter) لاستخراج بيانات العملاء المحتملين (Leads)
من خرائط جوجل: الأسماء، الهواتف، الإيميلات، المواقع، التقييمات، وروابط السوشال ميديا
(Instagram / Facebook / LinkedIn / TikTok / YouTube / X) — وتصديرها إلى CSV.

**بدون Google Places API — بدون مفاتيح — بدون اشتراكات.**

## المميزات ✨

- 🔍 بحث مباشر من واجهة Google Maps الويب (بدون API key)
- 📧 استخراج الإيميلات من مواقع الشركات تلقائياً (مع فلترة النفايات)
- 📱 6 أعمدة سوشال ميديا لكل شركة
- 📊 درجة اكتمال البيانات (إيميل 40 + هاتف 25 + موقع 15 + سوشال 10 + تقييم 10) لترتيب الشركات
- 🗺️ Grid Search لتجاوز حد النتائج لكل بحث + إزالة التكرارات
- 🔗 لو "الموقع" صفحة فيسبوك/إنستغرام، بيروح لعمود السوشال بدل ما ينفحص كموقع
- 🛡️ حماية من الحظر: بصمة جهاز متطابقة (UA حقيقي)، تأخير عشوائي، استراحات، تراجع تدريجي، حد صفحات بالساعة، كاش للأماكن
- 📱 سلكتور هجين: يقرأ نفس البيانات من تخطيط الجوال وتخطيط سطح المكتب (موقع، هاتف، عنوان، تصنيف، تقييم)
- 💾 حفظ CSV عبر MediaStore في `Download/GM-Scraper` — بدون صلاحية `MANAGE_EXTERNAL_STORAGE`
- 🔐 شاشة تشرح كل صلاحية قبل طلبها
- 📄 تصدير CSV (18 عموداً) جاهز لإكسيل وGoogle Sheets وLibreOffice + زر مشاركة
- 📞 نتائج تفاعلية: اتصال، واتساب، نسخ، فلاتر، ترتيب
- 🇸🇦 واجهة عربية كاملة (RTL)

## تنزيل الـ APK 📦

انتقل إلى صفحة **[Releases](../../releases)** في هذا المستودع ونزّل ملف
`app-release.apk` وثبّته على جوالك.

> يتم بناء الـ APK تلقائياً عبر GitHub Actions مع كل تحديث.

## البناء محلياً 🛠️

```bash
flutter create --project-name maps_lead_kit --platforms android --org com.gmscraper /tmp/app
cp -r /tmp/app/android ./android
flutter pub get
flutter build apk --release
```

أضف إذن الإنترنت في `android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
```

التفاصيل الكاملة: **[BUILD_GUIDE.md](BUILD_GUIDE.md)**

## هيكل المشروع

| الملف | الوظيفة |
|---|---|
| `lib/scraper/maps_client.dart` | تحديد المدينة، بناء رابط البحث، وقراءة قائمة الأماكن |
| `lib/scraper/maps_webview_scanner.dart` | المتصفح المخفي (جلسة واحدة): البحث وصفحة تفاصيل كل مكان |
| `lib/scraper/site_scanner.dart` | فحص مواقع الشركات: إيميلات + سوشال |
| `lib/state/place_cache.dart` | كاش الأماكن اللي انجمعت قبل |
| `lib/export/csv_exporter.dart` | بناء وحفظ ومشاركة CSV |
| `lib/state/scraper_state.dart` | إدارة المهمة والتقدم والإلغاء |
| `lib/ui/` | الشاشات: الرئيسية، النتائج، الإعدادات، الصلاحيات |

## ⚖️ استخدام مسؤول

هذا المشروع لأغراض تعليمية وتجارية مشروعة. استخدم البيانات بشكل يتوافق مع
قوانين بلدك (مثل GDPR و CAN-SPAM) وشروط استخدام Google. لا ترسل رسائل مزعجة.

## الرخصة

MIT
