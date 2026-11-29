# MJ Wallpaper
المطوّر: @hamade_jmj — https://x.com/hamade_jmj

تطبيق iOS/iPadOS أصلي (SwiftUI) يحوّل الفيديو إلى خلفية `.tendies` متحركة، محلياً بالكامل، مجاني، بدون إعلانات.

## كيف تطلع MJ-Wallpaper-1.2.2.ipa (غير موقّع)
**السبب إننا ما نكدر نبنيه هنا:** بناء تطبيق iOS يحتاج macOS + Xcode. عندك طريقتين مجانيتين:

### أ) GitHub Actions (بدون Mac)
1. سوّي مستودع على GitHub وارفع محتوى هذا المجلد.
2. تبويب Actions ← "Build unsigned IPA" ← Run workflow.
3. نزّل `MJ-Wallpaper-1.2.2-unsigned-IPA` من Artifacts (الملف بداخله `MJ-Wallpaper-1.2.2.ipa`). الـ workflow الحالي يبني IPA غير موقّع ويتحقق من محتوياته وإعداداته. لا يشغّل حالياً selftest للمحرك.

### ب) على Mac
```
brew install xcodegen
./tools/build_ipa.sh
```

## التثبيت
الـ IPA غير موقّع. وقّعه بنفسك (AltStore / Sideloadly / TrollStore / Xcode...) وثبّته.

## الاستخدام (1.2.2)
1. اختر مجلد الحفظ من الإعدادات (مرة وحدة، يتذكره التطبيق).
2. الرئيسية ← «إنشاء خلفية جديدة» ← اختر الفيديو.
3. بعد التحويل تطلع نافذة التسمية: عدّل الاسم، شوف الاسم النهائي، ثم «حفظ الخلفية» أو «لاحقاً».
4. المكتبة: «الخلفيات الناتجة» (المحفوظة بمجلدك) و«بانتظار الحفظ» (تظهر فقط إذا موجود شي). زر ⓘ يعرض تفاصيل التحويل.

## المتطلبات
Xcode 26 أو أحدث، XcodeGen، لا مكتبات خارجية بالتطبيق (AVFoundation, ImageIO, Compression, SwiftUI, PhotosUI). Deployment target = iOS 26.0 (غير مؤكد باختبار الجهاز).
