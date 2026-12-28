# السياق المرجعي لبناء تطبيق "تيم" (CI/CD & Android Release)

## بطاقة مرجعية سريعة (للصق في بداية أي جلسة ذكاء اصطناعي جديدة)

```text
المشروع: تطبيق "تيم" (إدارة المخزون والمبيعات والفواتير - Flutter / Material 3)
المستودع: yaman98gh-del/syria-invoice-app (الفرع الرئيسي: main أو master)
ملف CI/CD: .github/workflows/build_apk.yml
الحزم الأساسية: http, image_picker
إعدادات أندرويد المستهدفة:
- org / namespace: com.team.app
- اسم التطبيق: تيم
- compileSdk: 36 | targetSdk: 36 | minSdk: 23
- flutterEmbedding: 2
- Java: Temurin 17 | Flutter: stable (subosito/flutter-action@v2)
- الأذونات: CAMERA, INTERNET, usesCleartextTraffic=true
السبب الجذري الذي تم حله مؤخراً:
- فشل assembleRelease في :image_picker_android:lintVitalAnalyzeRelease بسبب انهيار داخلي في Android Lint (CommentDetector / List.removeLast).
- الحل المطبق: تعطيل checkReleaseBuilds / lintOptions في build.gradle.kts وbuild.gradle، مع تعطيل minify/shrinkResources في الإصدار، وجمع ملفات .apk في release_apks/ ثم رفعها كـ Artifact باسم syria-invoice-apk (ورفع build.log عند الفشل).
