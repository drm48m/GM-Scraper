---
author: Cherry Studio
AIGC:
  Label: "1"
  ContentProducer: CherryStudio
  ProduceID: 01a24d1d-bcc9-70cd-88af-b741b1640de2
  ReservedCode1: ""
  ContentPropagator: CherryStudio
  PropagateID: 01a24d1d-bcc9-70cd-88af-b741b1640de2
  ReservedCode2: ""
---
# GM Scraper 🗺️

**GM Scraper** — تطبيق أندرويد (Flutter) لاستخراج بيانات العملاء المحتملين (Leads)
من خرائط جوجل: الأسماء، الهواتف، الإيميلات، المواقع، التقييمات، وروابط السوشال ميديا
(Instagram / Facebook / LinkedIn / TikTok / YouTube / X) — وتصديرها إلى CSV.

**بدون Google Places API — بدون مفاتيح — بدون اشتراكات.**

## المميزات ✨

- 🔍 بحث مباشر من واجهة Google Maps الويب (بدون API key)
- 📧 استخراج الإيميلات من مواقع الشركات تلقائياً (مع فلترة النفايات)
- 📱 6 أعمدة سوشال ميديا لكل شركة
- 🎯 **كشف إعلانات Meta و Google** — تعرف مين بيدفع إعلانات بالفعل (عملاء "ساخنين")
- 📊 درجة السخونة (intent_score) لترتيب أفضل الفرص أولاً
- 🗺️ Grid Search لتجاوز حد النتائج لكل بحث + إزالة التكرارات
- 📄 تصدير CSV جاهز لإكسيل + زر مشاركة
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
| `lib/scraper/maps_client.dart` | قلب التطبيق: جلب نتائج جوجل مابس وتحويلها Leads |
| `lib/scraper/site_scanner.dart` | فحص مواقع الشركات: إيميلات + سوشال + كشف الإعلانات |
| `lib/export/csv_exporter.dart` | بناء وحفظ ومشاركة CSV |
| `lib/state/scraper_state.dart` | إدارة المهمة والتقدم والإلغاء |
| `lib/ui/` | شاشات التطبيق (الرئيسية، النتائج، الإعدادات) |

## ⚖️ استخدام مسؤول

هذا المشروع لأغراض تعليمية وتجارية مشروعة. استخدم البيانات بشكل يتوافق مع
قوانين بلدك (مثل GDPR و CAN-SPAM) وشروط استخدام Google. لا ترسل رسائل مزعجة.

## الرخصة

MIT
