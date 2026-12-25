# تسليم تحديثات وزز — ٢٤ ديسمبر ٢٠٢٦

يتضمن الإصدار واجهة الإدارة والدعم V2، والهوية المحدّثة، ومعرض القوالب المركزي، واستخدام القالب في محرّري الفرع والحملة، وتحديد حجم الهدية وإضافاتها من منيو الفرع.

يتضمن تحديث التاجر الأخير العرض حتى حواف الشاشة على Android، وتوحيد استقبال إشعارات الطلب، وتحسين رسالة تعذّر الاتصال وإعادة المحاولة عند ربط جهاز تشغيل. تحققت استعادة جلسة المالك على محاكي Android بعد إيقاف التطبيق وإعادة فتحه.

- [مصدر التاجر للإنتاج](https://github.com/Malwersh/whizzMerchants-stg/tree/production-release-candidate-14)
- [مصدر التاجر للاختبار](https://github.com/Malwersh/whizzMerchants-stg/tree/staging/handoff-20261223)
- [مصدر الزبون للإنتاج](https://github.com/Malwersh/wizzuser-stg/tree/production-release-candidate-9)
- [مصدر الزبون للاختبار](https://github.com/Malwersh/wizzuser-stg/tree/staging/handoff-20261223)
- [مصدر المنصة للإنتاج](https://github.com/Malwersh/whizzCentralPlatform-stg/tree/production-web-release-20261224)
- [مصدر المنصة للاختبار](https://github.com/Malwersh/whizzCentralPlatform-stg/tree/staging/handoff-20261215)

يتيح اعتماد هاتف المالك للتشغيل بعد تأكيد صريح عند الدخول الموثّق خلال آخر خمس دقائق. تطلب الجلسات الأقدم رمز تحقق على الهاتف.

## السحب والتحضير

من نسخة عمل نظيفة للمستودع المطلوب، اختر فرع البيئة من الروابط أعلاه.

```sh
git fetch origin production-release-candidate-14
git checkout --detach FETCH_HEAD
git rev-parse HEAD
cd frontend
flutter pub get
```

استخدم ملف بيئة الإنتاج المعتمد للمشروع، وإعدادات Firebase والخرائط والتوقيع من قنوات الفريق الداخلية. تحقق من معرّف التطبيق وإمكانات Push Notifications وAssociated Domains المعتمدة على iOS. اضبط رقم بناء كل متجر بما يتجاوز آخر بناء مرفوع. اختبر نسخة الإنتاج الموقّعة على TestFlight والمسار الداخلي في Google Play قبل التوزيع.

## بناء تطبيق التاجر

الأوامر التالية لـ Bash أو Zsh من داخل `frontend`.

```sh
merchant_defines=(
  --dart-define=ENVIRONMENT=production
  --dart-define=MERCHANT_DUAL_MODE_PREVIEW=true
  --dart-define=MERCHANT_OWNER_APPROVED_PAIRING=true
  --dart-define=MERCHANT_CENTRAL_PRINT_PREVIEW=false
  --dart-define=OFFERS_TEMPLATE_CATALOG_ENABLED=true
  --dart-define=OFFERS_MULTI_BRANCH_CAMPAIGNS_ENABLED=true
  --dart-define=OFFERS_BUY_GET_ENABLED=true
  --dart-define=OFFERS_MERCHANT_GIFT_ENABLED=true
  --dart-define=OFFERS_MEAL_BUNDLE_ENABLED=true
)
flutter build ipa --release "${merchant_defines[@]}" \
  --build-number="${IOS_BUILD_NUMBER:?Set the next iOS build number}"
flutter build appbundle --release "${merchant_defines[@]}" \
  --build-number="${ANDROID_BUILD_NUMBER:?Set the next Android build number}"
```

لبناء قبول محاكي التاجر على Staging استخدم `frontend/scripts/build-staging-acceptance-ios.sh`.

## بناء تطبيق الزبون

بعد سحب فرع `production-release-candidate-9`، نفّذ من داخل `frontend` بعد تجهيز التوقيع وإعدادات الإصدار المعتمدة.

```sh
flutter build ipa --release --dart-define-from-file=config/production-storefront.json \
  --build-number="${IOS_BUILD_NUMBER:?Set the next iOS build number}"
flutter build appbundle --release --dart-define-from-file=config/production-storefront.json \
  --build-number="${ANDROID_BUILD_NUMBER:?Set the next Android build number}"
```

## نطاق تسليم الخادم

يشمل فرعا المنصة مصدر إدارة القوالب. يشمل فرع Staging أيضًا منطق تسعير الهدية بخياراتها. نُشر تصحيح الهدية في Production سابقًا من حزم AWS المفعّلة. تسليم GitHub للإنتاج يشمل تعديل واجهة الزبون، وتبقى إعادة إنتاج حزم الخادم الحيّة من الفرع المشترك غير متحققة. استخدم خدمات الإنتاج المنشورة عند اختبار النسخ الموقّعة.

يشمل الفرعان مصدر تحديث إشعارات وضع التشغيل. تطابقت بصمتا دالتي التسجيل والإرسال في Production مع الحزم المختبرة، ومستمع الطلبات مفعّل. أكد اختبار محاكي Android على Staging وصول الإشعار المرئي أثناء وجود التطبيق في الخلفية. نُشر تحديث اعتماد هاتف المالك على الدالة الحالية في كلتا البيئتين.

## فحص النسخة الموقّعة

- التاجر. جرّب شاشة اختيار الوضعين واعتماد جهاز عبر QR في بيئة الاختبار، ثم افتح العروض والقوالب من إدارة النشاط. تحقق من فتح «استخدام القالب»، وحفظ عرض هدية يحدد حجمًا وإضافات من المنيو، ومن بقاء دعم التوصيل غير المنشور خارج المعرض.
- الزبون. باستعمال إعدادات البناء المعتمدة لنسخة الزبون، تحقق من ظهور حجم الهدية وإضافاتها في مراجعة الطلب ومطابقتهما لتهيئة عرض الفرع.
- الإشعارات. من جهاز تشغيل معتمد، ضع التطبيق في الخلفية وأرسل طلبًا اختباريًا. تحقق من وصول تنبيه مرئي واحد بصوت الطلب عند تفعيله، ثم أعد الاختبار مع كتم الصوت. في وضع الإدارة، تحقق من تحديث الطلب دون تنبيه الطلب التشغيلي.
- تحقق من تجديد رمز الربط على iOS ومن اعتماد هاتف المالك بعد دخول حديث، ثم اختبر مسار رمز الهاتف مع جلسة أقدم. بناء Android Staging ٤١٤ هو البناء المحلي الذي استُخدم في اختبار إشعار الخلفية.
- التحقق المتصل من الهدية على النسخ الموقّعة جزء من قبول الإصدار. يبقى توقيع التطبيقات وتوزيعها على المتاجر لدى مسؤول الإصدار.
