# قيم مقترحة لمراجعة تسجيل cTrader المعزول (غير مفعّل)

| الإعداد | القيمة المقترحة وحالتها |
|---|---|
| اسم العرض المقترح لدى cTrader | TradeLab Preview 34 (Read Only) |
| أصل HTTPS مستقل مقترح | `https://tradelab-preview34-auth.vercel.app`؛ **اسم للمراجعة فقط**. غير محجوز وغير متحقق من التحكم به ولا يجوز إرسال أسرار أو رموز إليه. يلزم إثبات الحساب والملكية أو اختيار نطاق مستقل يملكه المشروع. |
| عنوان العودة لـcTrader بعد إثبات الأصل | `https://tradelab-preview34-auth.vercel.app/auth/ctrader/preview34/callback` |
| Android App Link المقترح | `https://tradelab-preview34-auth.vercel.app/tradelab-preview34/ctrader-return` |
| حزمة المعاينة المرشحة | `com.tradelab.engineeringpreview34`؛ لا يوجد APK معتمد أو شهادة مثبتة لهذا الإصدار. |
| إعداد ربط الحزمة | `/.well-known/assetlinks.json` على الأصل المعتمد، مع الحزمة المقترحة وبصمة SHA-256 للشهادة المستخرجة من نسخة موقعة مصرح بها. لا تُستخدم بصمة الإصدار الإنتاجي أو معرّف/مفتاح إنتاجي بدلًا منها. |
| نوع التفويض | cTrader Open API مع `scope=accounts` فقط؛ لا أوامر شراء/بيع ولا صلاحية `trading`. |
| معرّف العميل والسر وتخزين الجلسة | لا يوجد تسجيل مستقل حتى الآن. لا تُرسل الأسرار في المحادثة؛ تُحفظ في إعدادات الخادم المعتمدة فقط. |

**قبل التسجيل:** اعتمد الاسم والأصل بعد إثبات ملكيته، عنوان العودة الدقيق،
الحزمة ونوع حساب الاختبار المصرح به. لا تخلط مراجعة المقترح بموافقة النشر
أو التسجيل أو بناء APK. قبل التفعيل تلزم مراجعة منفصلة لقيمة `state` عائدة دون
تغيير، وصلاحية `accounts` من المنبع، وربط Android بشهادة النسخة الصحيحة،
ومنع إعادة استخدام الرموز بين أكثر من نسخة للخادم. عند التعارض أو عدم التحقق
يبقى المسار مغلقًا. لم أحجز نطاقًا ولم أسجل تطبيقًا ولم أطلب OAuth.

المراجع: [التسجيل لدى cTrader](https://help.ctrader.com/open-api/api-application/)،
[تفويض الحساب](https://help.ctrader.com/open-api/account-authentication/)،
[التحقق من Android App Links](https://developer.android.com/training/app-links/verify-applinks).
