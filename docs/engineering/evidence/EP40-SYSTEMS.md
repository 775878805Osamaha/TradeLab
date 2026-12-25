# تدقيق Phase 06 قبل تطوير EP40

مرجع [المصدر](https://github.com/775878805Osamaha/TradeLab/tree/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/) و[المهام الثلاثون](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/docs/engineering/TASKS.json) عند `0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10`. المرجع ثابت قبل تعديلات EP40. القياس لتغطية الأدلة وليس نسبة نجاح المنتج أو التشابه مع TradingView. نتائج الدفعة التالية تسجّل منفصلة حتى إعادة التحقق. لا يتغير وضع المهام الأصلي بهذا التقرير.

- بنود السجل بالتساوي **55.83% (1675/3000)**. 2 مكتملة ضمن نطاقها المسجل و26 جزئية و2 محجوبة.
- الأنظمة الإضافية بالتساوي **53.26% (1225/2300)**. هذه قراءة أخرى للوظائف، لا تُجمع مع المقياس الأول.
- ربط مصدر Flutter في 26/27 من بنود المستخدم. توثيق تفاعل واجهة في 13/27. **قبول وظيفي موثق على S20 يساوي 0/27 (0%)**. النتيجة غياب الإثبات في السجل ولا تعني أن كل الوظائف تفشل.
- إفادة التثبيت تخص EP39. [اختبار Android المنفصل](P06-27-ANDROID.md) و[حدود المستهلكين](P06-27-CONSUMERS.md) لا يغطيان رحلات الجهاز. لا نقاط للهاتف من Linux أو محاكي API 33.

## منهج القياس

الوزن ثنائي لكل دليل. الشرط غير المثبت يساوي صفرا. كل بند له 100 نقطة. المتوسط مجموع النقاط مقسوما على عدد البنود. الأوزان اختيار تخطيطي معلن، ولا توجد هنا عينة تسمح بتقدير احتمال نجاح الإصدار.

| الرمز | الوزن | شرط الاحتساب |
|---|---:|---|
| K | 20 | سلوك أساسي للنظام موجود في المصدر، وفق المثال المحدد في الصف |
| T | 15 | حالة اختبار آلية ذات تحقق محدد لذلك السلوك، حتى لو لم يثبت تشغيلها على الهاتف |
| F | 15 | مسار Flutter يعرض ذلك السلوك أو ناتجه في شجرة دخول Preview |
| U | 10 | نتيجة تفاعل واجهة موثقة في السجل ضمن ذلك النطاق |
| R | 10 | مرجع مستقل أو بيانات عامة فعلية لنفس السلوك، لا تكفي محاكاة الخادم |
| D | 20 | تحقق الوظيفة المطلوبة على Galaxy S20 في النسخة المستهدفة |
| L | 10 | نجاح حالة الفشل أو الاسترداد المحددة على الهاتف |

تتبعت الأداة 217 ملف Dart من نقطة دخول `main_preview34.dart` عبر عقود import وexport وpart. يشترط F ربط السلوك نفسه، والمسار المجاور لا يكفي. T دليل على محتوى الاختبار فقط. U يشترط سجلا إضافيا لنتيجة الواجهة، ولا يحتسب التخطي نجاحا. أرقام التجارب مستمدة من [سجل الاختبارات](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/docs/engineering/TEST-RESULTS.md) و[المصفوفة](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/docs/engineering/INTEGRATION-MATRIX.md) و[السيناريوهات](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/SMART_SCENARIOS.md).

- **26** F مسار تسليم الحزمة المؤهلة وU إفادة التثبيت وR تحقق مستقل من هوية الحزمة. D وL يحتاجان بقاء البيانات وسلامتها على الهاتف بعد الترقية.
- **27** لهذا التدقيق المكتبي فقط F دمج قفل التبعيات وU سجل فحص فعلي وR مصادر خارجية وD حسم مراجعة التوزيع وL إغلاق المخاطر المكتشفة في النطاق السابق. لا تدل هذه النقاط على هاتف أو إصدار جديد.
- **AHV10** صفر لسلوك الاستراتيجية إلى حين مطابقة SHA-256 للأصل. لا نقاط لأدوات الفحص وحدها.
- **android** عدد رحلات S20 الموثقة من 27 وظيفة مستخدم. تُفصل بنود الإصدار والتدقيق ودراسة المصدر الخاصة.

## حجم العمل المتبقي

تقدير شرطي لساعات عمل مهندس متمرس للوصول إلى اختبار القبول التالي في كل صف. الحزم مرتبطة بالنقص الموصوف في الصف، وتحتوي التنفيذ والاختبار وإصلاح دورة واحدة. لا يشمل انتظار المالك أو التراخيص أو توافر مدخلات أو تعدد دورات التصحيح أو كامل لغة Pine أو كل خصائص TradingView. لا يتحول تلقائيا إلى موعد.

- E 12–24 ساعة لكل تغيير قاعدة محرك أو عقد تخزين مع حالات حدودية.
- F 6–12 ساعة لكل رحلة واجهة مترجمة مع ربط واختبار.
- V 12–30 ساعة لكل مطابقة مستقلة أو تكامل عبر حد أمني أو مزود.
- D 4–10 ساعة لكل مجموعة قبول هاتف وإعادة تشغيل ومعالجة انحراف محدود.

الجدول يبين عدد الحزم بترتيب E/F/V/D. مجموع بنود السجل 1572–3444 ساعة. الحزم الإضافية المستقلة 236–524 ساعة. التقدير غير المكرر **1808–3968 ساعة**. حد أدنى يفترض وجود مرجع صالح وتوافق الواجهات، وحد أعلى يسمح بمعالجة انحراف التكامل وإعادة الاختبار. أعمال إعادة التأهيل المستقبلية مثل P06-27 مقدرة حتى عند اجتياز النطاق السابق.

## البنود الثلاثون

| المهمة | أدلة محسوبة | نقاط من 100 | E/F/V/D | ساعات | Flutter | S20 |
|---|---|---:|---|---|---|---|
| P06-01 · الشارت | KTFU | 60 | 2/2/1/1 | 52–112 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_screen.dart) | لم يثبت |
| P06-02 · قوائم المراقبة | KTF | 50 | 1/1/0/1 | 22–46 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_watchlist_collections.dart) | لم يثبت |
| P06-03 · الأسواق | KTF | 50 | 1/1/1/1 | 34–76 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_markets_browse.dart) | لم يثبت |
| P06-04 · الماسح | KT | 35 | 2/2/1/1 | 52–112 | [مجاور](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_scout_screen.dart) | لم يثبت |
| P06-05 · تفاصيل الرمز | KTF | 50 | 1/1/0/1 | 22–46 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_symbol_details.dart) | لم يثبت |
| P06-06 · أدوات الرسم | KTFU | 60 | 2/2/0/1 | 40–82 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_screen.dart) | لم يثبت |
| P06-07 · شجرة العناصر | KTF | 50 | 1/1/0/1 | 22–46 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_screen.dart) | لم يثبت |
| P06-08 · المؤشرات | KTFUR | 70 | 2/3/1/1 | 58–124 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_indicator_library.dart) | لم يثبت |
| P06-09 · محرر Pine | KTF | 50 | 4/3/3/1 | 106–232 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/pine_runtime/pine_code_editor.dart) | لم يثبت |
| P06-10 · مختبر الاستراتيجية | KTF | 50 | 2/2/2/1 | 64–142 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_strategy_results.dart) | لم يثبت |
| P06-11 · الاختبار العميق | KTF | 50 | 2/2/1/2 | 56–122 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview_deep_backtest.dart) | لم يثبت |
| P06-12 · الإعادة العميقة | KTFUR | 70 | 2/1/1/2 | 50–110 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_deep_replay.dart) | لم يثبت |
| P06-13 · المساعد الشخصي | KTFU | 60 | 2/2/0/1 | 40–82 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | لم يثبت |
| P06-14 · المختبر الكمي | KTFU | 60 | 2/2/1/1 | 52–112 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_workspace.dart) | لم يثبت |
| P06-15 · مكتب الوكلاء | KTFU | 60 | 2/2/1/1 | 52–112 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_agent_run.dart) | لم يثبت |
| P06-16 · المحفظة | KTFU | 60 | 2/2/1/1 | 52–112 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | لم يثبت |
| P06-17 · التداول الورقي | KTFU | 60 | 2/1/1/2 | 50–110 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | لم يثبت |
| P06-18 · المخاطر | KTF | 50 | 2/1/1/2 | 50–110 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_risk_screen.dart) | لم يثبت |
| P06-19 · التحليلات | KTF | 50 | 1/2/1/1 | 40–88 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_strategy_results.dart) | لم يثبت |
| P06-20 · مدير التاريخ | KTF | 50 | 2/1/1/1 | 46–100 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_history_archive.dart) | لم يثبت |
| P06-21 · مقارنة المحركات | KTFUR | 70 | 2/1/2/1 | 58–130 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_execution_audit.dart) | لم يثبت |
| P06-22 · أنظمة السوق | KTFUR | 70 | 2/1/1/1 | 46–100 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | لم يثبت |
| P06-23 · مدير النماذج | KTF | 50 | 2/1/1/1 | 46–100 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_model_providers.dart) | لم يثبت |
| P06-24 · تحليل السلسلة | KTF | 50 | 2/1/2/1 | 58–130 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_whale_inspector.dart) | لم يثبت |
| P06-25 · اتصال cTrader | KTF | 50 | 6/4/5/3 | 168–372 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_ctrader.dart) | لم يثبت |
| P06-AHV10 · الاستراتيجية الأصلية | — | 0 | 2/1/4/0 | 78–180 | — | خارج النطاق |
| P06-26 · ترقية التطبيق | KTFUR | 70 | 1/1/1/2 | 38–86 | — | لم يثبت |
| P06-27 · تدقيق التبعيات | KTFURDL | 100 | 1/0/1/0 | 24–54 | — | خارج النطاق |
| P06-28 · شريط Footprint | KTFU | 60 | 1/1/1/1 | 34–76 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_binance_footprint.dart) | لم يثبت |
| P06-29 · دفتر الأسعار والسيولة | KTFU | 60 | 2/1/2/2 | 62–140 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | لم يثبت |

كل صف أدناه يحدد مثال السلوك المشمول والاختبار وحدوده. فتح المصدر أو الاختبار يقود إلى نسخة ثابتة. بوابة الهاتف العامة تتطلب تنفيذ القبول باللغتين واتجاهَي النص، ثم اختبار التعطل والاستعادة دون فساد أو تكرار.

### P06-01 · الشارت

- **المطلوب** تنقل وتخطيطات مستمرة مع حدود الإعادة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_screen.dart)** تحويل موضع 60 شمعة من 5 دقائق إلى 20 شمعة من 15 دقيقة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_chart_journey_test.dart)** سجل Linux يثبت رفض الإغلاق الخاطئ وحجب المستقبل في الإعادة.
- **الفجوة** استمرار النوافذ والنطاقات بعد إنهاء العملية غير مؤهل. **القبول التالي** عدّل نافذتين ثم أغلق وافتح وأعد الإطارين، تطابق الإعدادات وصفر عناصر مستقبلية.

### P06-02 · قوائم المراقبة

- **المطلوب** حفظ ترتيب القوائم ومنع السعر القديم. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_watchlist_collections.dart)** مجموعات محفوظة وحماية التعديل عند فشل القراءة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_watchlist_collections_test.dart)** اختبار المجموعات، والسجل يذكر العرض المضغوط.
- **الفجوة** حالة السعر بعد انقطاع ثم بدء بارد. **القبول التالي** أعد التشغيل دون شبكة ثم أعدها، طابق الترتيب ولا تعرض سعرا قديما بصفة حي.

### P06-03 · الأسواق

- **المطلوب** ترتيب السوق واستئناف التحديث. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_spot_ticker_feed.dart)** استقبال Spot وربط الجداول بتغيرات السعر.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_market_ticker_journey_test.dart)** اختبارات تغذية السوق، لا إثبات استئناف هاتف.
- **الفجوة** فجوات الشبكة وتعدد الاشتراك. **القبول التالي** اقطع الشبكة مرتين ثم استأنف، اشتراك واحد ولا صف مكرر أو أقدم.

### P06-04 · الماسح

- **المطلوب** مسح رموز متزامنة بحد زمني. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/role_market_scout.py)** تصفية وتحليل أدلة سوق مسجلة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_role_market_scout.py)** اختبار البحث المحلي، شاشة الدليل لا تثبت وجود ماسح حي.
- **الفجوة** تغطية المصدر المتزامنة وأثر النقص غير مؤهلين. **القبول التالي** قارن ثلاثة رموز بمرجع ثابت واحجب الناقص والمتأخر وعد إلى الرمز من النتيجة.

### P06-05 · تفاصيل الرمز

- **المطلوب** مزامنة التفاصيل عند تبديل الأداة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_symbol_details.dart)** صفحة السعر وتفاصيل الرمز.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_symbol_details_test.dart)** حالات مسار التفاصيل في المصدر.
- **الفجوة** عودة رد قديم بعد تبديل سريع تحتاج إثباتا على الهاتف. **القبول التالي** بدّل A ثم B وأكمل طلب A أخيرا، كل الحقول تخص B.

### P06-06 · أدوات الرسم

- **المطلوب** رسم وتحرير باللمس مع الإعادة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/pine_runtime/pine_drawing_shelf.dart)** إحداثيات وتثبيت وإخفاء الرسم الجزئي عند الرجوع.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_drawing_coordinates_route_test.dart)** السجل يثبت حجب الطرف المستقبلي واستعادة المرساة بالعربية والإنجليزية.
- **الفجوة** تعارض الأصابع والتحجيم والحفظ بعد دوران الجهاز. **القبول التالي** اسحب طرفا وكبّر بإصبعين وأدر الجهاز، تطابق الوقت والسعر ولا تظهر نقطة خارج المتاح.

### P06-07 · شجرة العناصر

- **المطلوب** إدارة الطبقات والحالة المحفوظة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/pine_runtime/pine_drawing_objects.dart)** فلترة وترتيب وإخفاء وقفل الرسم.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/pine_drawing_layer_order_test.dart)** حالات ترتيب الطبقات والفلاتر.
- **الفجوة** هوية الطبقة بعد تبديل التخطيط لم تثبت. **القبول التالي** أعد ترتيب ثلاثة عناصر واقفل واحدا، بدّل التخطيط وأعد التشغيل وطابق الهوية والترتيب والقفل.

### P06-08 · المؤشرات

- **المطلوب** اختيار المصدر وتحرير وحفظ المؤشرات. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_indicator_studies.dart)** مصادر سعر وصيغ وفترات ومفضلة ونوافذ.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_indicator_studies_test.dart)** 84 حالة توجيه وبادئة وستة ضوابط مستقلة، وتجربة ROC وHLC3 مضغوطة.
- **الفجوة** الضبط الشامل لكل تركيبة مصدر ومؤشر على الهاتف. **القبول التالي** قارن كل مصدر معلن بسلسلة ثابتة وافتح الإعدادات بعد بدء بارد باللغتين.

### P06-09 · محرر Pine

- **المطلوب** تحرير وتشخيص وتنفيذ v5 وv6. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/pine_runtime/pine_code_editor.dart)** تحرير وتشخيص ضمن مجموعة جزئية من اللغة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/pine_editor_diagnostic_lease_test.dart)** اختبار صلاحية التشخيص عند التعديل، دون ادعاء شمول اللغة.
- **الفجوة** تنقص تغطية ميزات اللغة ومرجع نتائج مستقل. **القبول التالي** ثبّت حزمة موجبة وسالبة لكل نسخة وطابق الأخطاء ومواقعها والقيم عبر الحفظ والفتح، ارفض غير المدعوم بوضوح.

### P06-10 · مختبر الاستراتيجية

- **المطلوب** مقارنة التنفيذ والرسوم. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_strategy_results.dart)** عرض النتائج وتدقيق التكاليف.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_strategy_cost_audit_test.dart)** حالات تكاليف، لا تعميم لنتائج P06-21 على جميع الاستراتيجيات.
- **الفجوة** فروق ملء الأوامر والتوقيت خارج الحالات المضبوطة. **القبول التالي** طابق سجل كل حدث ورسومه مع مرجع مستقل أو وثق أول اختلاف وسببه.

### P06-11 · الاختبار العميق

- **المطلوب** حساب طويل وإلغاء واسترجاع آمن. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_deep_backtest_driver.dart)** سائق عامل وإيصال نتائج وفترات شهرية.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_deep_worker_monthly_evidence_test.dart)** إيصالات عامل بمدخلات مضبوطة.
- **الفجوة** استمرارية الحساب بعد فقد العامل والذاكرة. **القبول التالي** اقطع حسابا عاما مفتوحا في المنتصف واستأنفه، تطابق المخرجات المتسلسلة مع تشغيل متصل ولا نتيجة للعامل الملغى.

### P06-12 · الإعادة العميقة

- **المطلوب** استعادة وتقدم دون تسريب مستقبلي. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_full_replay_ipc.dart)** تجميع طلبات الرجوع وحراسة رد العامل السابق.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_deep_replay_test.dart)** 638 نقطة و4170 انتقالا مرجعيا ضمن النطاق المسجل، وتجارب Flutter وIPC.
- **الفجوة** لا إثبات لاستعادة Binder على S20 بعد موت العملية. **القبول التالي** اختبر القفز والرجوع عند قتل العامل والتطبيق وطابق موضع الإغلاق وسجل الأحداث دون تخط أو تكرار.

### P06-13 · المساعد الشخصي

- **المطلوب** استعادة الحوار وضبط التكلفة والخصوصية. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_research.dart)** تفسير محلي للأرشيف ونطاق الإعادة والحماية والرسوم.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_chart_research_test.dart)** رحلة Linux محفوظة ورفض نتيجة من نطاق قديم.
- **الفجوة** بقاء السياق وسقف الاستدلال بعد إعادة التشغيل. **القبول التالي** استعد الحوار واعزل تشغيلين وأثبت صفرا من طلبات الشبكة عند ميزانية صفر.

### P06-14 · المختبر الكمي

- **المطلوب** حفظ إعداد كامل واسترجاعه ومقارنته. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_local_research.dart)** تشغيل محلي وأرشيف نتائج مع حدود زمنية.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_workspace_test.dart)** سجل ثنائي اللغة يرفض دليلا يسبق نهاية الفترة بميلي ثانية.
- **الفجوة** التطابق الكامل للإعداد وإلغاء الكتابة المقطوعة. **القبول التالي** أعد فتح تشغيلين وطابق المعاملات والمصدر والتكلفة ولا تقبل سجلا جزئيا.

### P06-15 · مكتب الوكلاء

- **المطلوب** حداثة أدلة سبعة أدوار وعشرة أدوار محلية. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/role_runtime.py)** تنسيق أدوار بحثية وإيصالات وحجب حتمي للمخاطر.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_agent_journey_test.dart)** رحلة إيصال ونقض محلي، لا إثبات تشغيل جميع الوكلاء على الهاتف.
- **الفجوة** التمييز بين مجموعتي الأدوار وربط الوقت والهوية بكل نتيجة. **القبول التالي** أدخل دليلا متأخرا وآخر مخالفا لكل مجموعة، صفر قبول للقديم ولا يستطيع أي دور رفع نقض RISK.

### P06-16 · المحفظة

- **المطلوب** تعرض وترابط واستعادة التقييم. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/desk_portfolio.py)** لا تقييم بعلامة أقدم من الدخول ولا قمة زائفة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_paper_desk_test.dart)** SQLite وتعليق عند التقييم وعودة دون اتصال باللغتين.
- **الفجوة** مصالحة التعرض والارتباط مع فجوات بيانات الهاتف. **القبول التالي** طابق تعرض مركزين ومصفوفة الترابط بمرجع معلوم، امنع التقييم الناقص واستعد الرصيد بعد انقطاع.

### P06-17 · التداول الورقي

- **المطلوب** تعبئات جزئية وإعادة اتصال دون تكرار. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart)** دفتر محلي وإغلاق جزئي وتقاعد تأكيد قديم.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/paper_desk_position_ops_test.dart)** إغلاق 0.2 وبقاء 0.3 مع إعادة فتح، لا يثبت تجزئة التنفيذ.
- **الفجوة** مصالحة ملء مجزأ عند الانقطاع. **القبول التالي** مثّل ملأين وأعد تسليم أحدهما بعد استئناف، عمليتان فريدتان وتطابق المركز والرسوم بلا أوامر حقيقية.

### P06-18 · المخاطر

- **المطلوب** حد يومي ومفتاح إيقاف دائم ونقض حتمي. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/intent_risk_review.py)** حجب إيصال تالف أو قديم والحفاظ على قرار الرفض.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_intent_risk_review.py)** اختبارات النقض، لا دليل قبول دورة يوم كاملة على الهاتف.
- **الفجوة** إعادة فتح التطبيق حول حدود اليوم وفشل التخزين. **القبول التالي** اعبر منتصف الليل والدفتر مقفل وأفسد نسخة اختبار، صفر رفع تلقائي للحظر وصفر تجاوز من الوكلاء.

### P06-19 · التحليلات

- **المطلوب** تحليل وتصدير وإعادة فتح قابلة للمطابقة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/desk_research_analytics.py)** قياسات بحثية وعرض نتائج الاستراتيجية والتراجع.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_desk_research_analytics.py)** حالات محرك التحليلات ضمن البحث.
- **الفجوة** تصدير واسترجاع كاملان عبر الواجهة غير مؤهلين. **القبول التالي** صدّر وافتح سجلا ثابتا وقارن عدد الصفقات والرسوم ومنحنى التراجع لآخر خانة معروضة.

### P06-20 · مدير التاريخ

- **المطلوب** استئناف الاستيراد المتقطع. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_public_history.dart)** استيراد عام وأرشيف وقرائن استعادة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_public_history_test.dart)** اختبارات تاريخ عام وأرشيف، قراءة التخزين الفاشلة غير مغلقة.
- **الفجوة** انقطاع النقل أو خلل علامة الاستئناف. **القبول التالي** اقطع الاستيراد في ثلاث نقاط وطابق العدد والبصمة مع استيراد نظيف، صفر تكرار وفجوات غير معلنة.

### P06-21 · مقارنة المحركات

- **المطلوب** تفسير الاختلافات لكل حدث بتكاليف موحدة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_execution_audit.dart)** فحص نقاط الدخول والخروج والرسوم والأرصدة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_execution_semantics.py)** VectorBT ضمن 896 من 896 صف تدريب فقط، 11 مسارا اصطناعيا ورحلة عرض لغتين.
- **الفجوة** دلالات الفجوات والتعبئة لا تتطابق لكل محرك. **القبول التالي** أعد تشغيل البيانات المسموحة نفسها بمحركين وبيّن أول فرق لكل سجل، افصل الحالات غير القابلة للمقارنة.

### P06-22 · أنظمة السوق

- **المطلوب** نمذجة سببية وتواريخ تدريب قابلة للتدقيق. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/forecast_regimes.py)** عرض ملاءمة مشروطة ورفض أطر غير مكتملة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_forecast_regimes.py)** تحقق UTC مستقل وواجهة ثنائية اللغة لأرشيف يناير، منفصل عن الحالات الاصطناعية.
- **الفجوة** إعادة تقدير عند كل حد زمني دون تسريب. **القبول التالي** أضف مستقبلا إلى عينة معلنة، طابق المخرجات السابقة وتواريخ آخر شمعة لكل إطار وارفض غياب أي فترة.

### P06-23 · مدير النماذج

- **المطلوب** ميزانية وانتهاء مهلة وإبطال نماذج قديمة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/desk_provider_controls.py)** حجز تكلفة مشروط وتحديد سياسة المزود.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_model_providers_test.dart)** تنازع SQLite ومهلة وفهرس متأخر، دون استدلال مدفوع.
- **الفجوة** استئناف وحجز غامض بعد موت العملية. **القبول التالي** أعد طلبين متزامنين وحاك انقطاعا بعد الحجز، خصم واحد كحد أقصى وصفر إرسال عند ميزانية صفر.

### P06-24 · تحليل السلسلة

- **المطلوب** قراءة عامة بمصدر وتاريخ مثبتين. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_whale_inspector.dart)** ربط دليل الحيتان والمخاطر بهوية الأصل.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_whale_inspector_test.dart)** اختبارات عدم توافق اللقطة والمرجع، لا مصادقة على صحة كل مصدر عام.
- **الفجوة** اكتمال سلسلة المصدر والوقت ونتيجة القراءة المستقلة. **القبول التالي** أعد جلب عينة عامة بلا توقيع وطابق الهوية والكتلة والتوقيت وارفض لقطة لأصل آخر.

### P06-25 · اتصال cTrader

- **المطلوب** تثبيت موثق وPasskey وحساب Demo للقراءة فقط. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_ctrader.dart)** عقد الجاهزية وربط المتصفح والعودة وإدارة الحساب، لا إثبات تثبيت موثوق في EP39.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_ctrader_cold_return_test.dart)** 18 حالة عودة مصطنعة، وأدلة مستقلة على عوائق النشر لا تثبت حسابا متصلا.
- **الفجوة** إثبات التثبيت وسلطة المالك والجلسة ونطاق الخادم وموافقات التنشيط. **القبول التالي** تحقق خادم من تحد فريد ومفتاح التطبيق، ثم تسجيل UV وحساب Demo VIEW واحد ورصيد ورموز وسعران وشموع، عودة بعد 25 و300 ثانية وانقطاع وإغلاق ثم فصل يمنع إعادة الاستخدام.

### P06-AHV10 · الاستراتيجية الأصلية

- **المطلوب** BTCUSDT Spot لعام 2025 على 3 دقائق. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/ahv10_acceptance.py)** أدوات قياس وحراسة، لا تشغيل للمنطق المعتمد.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_ahv10_acceptance.py)** اختبار أداة القبول لا يمنح نقاطا لمنطق غائب.
- **الفجوة** BLOCKED_SOURCE_MISSING، النسخة البحثية المختلفة غير صالحة للاستبدال. **القبول التالي** تحقق البصمة أولا ثم 175200 شمعة ثلاثية و525600 دقيقة بلا فجوة في UTC، سجلات رسوم وانزلاق وبادئات وطيّات زمنية منفصلة دون فتح Holdout.

### P06-26 · ترقية التطبيق

- **المطلوب** تحديث يحتفظ بالتوقيع والبيانات. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/tool/engineering_preview/preview_ctrader_android.py)** فحوص هوية ورمز وحزمة ARM64 وملف تسليم EP39.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/runtime_probe/test_preview_ctrader_android.py)** فحوص بيانات وصفية وتسليم، إفادة المالك تثبت تثبيت EP39 فقط.
- **الفجوة** استمرار البيانات عند الترقية التالية غير مثبت ويتطلب إذن بناء لاحقا. **القبول التالي** قارن المعرف والتوقيع ورقم أكبر من 592001 وبصمات السجل وتخطيطين قبل التحديث وبعده بلا مسح بيانات.

### P06-27 · تدقيق التبعيات

- **المطلوب** تراخيص وثغرات التبعيات الموزعة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/docs/engineering/SECURITY.md)** جرد وإغلاق تدقيق الحزمة المؤهلة عند نقطة الأساس فقط.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/docs/engineering/evidence/security-audit.json)** مراجعة OSV وPyPI وملفات الترخيص والحمولة المقفلة، نطاق EP39.
- **الفجوة** أي تغيير في رسم التبعيات يحتاج فحص فرق مستقلا. **القبول التالي** استخرج فرق قفل المرشح التالي وطابق الرخص وأغلق التحذيرات غير المعالجة قبل الإتاحة.

### P06-28 · شريط Footprint

- **المطلوب** صفقات فترة مغلقة متسقة الاتجاه والزمن. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/data/binance_trade_footprint.dart)** تصفية وتفصيل أحجام مع حفظ ترتيب المعرفات.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_binance_footprint_test.dart)** رحلة Flutter اصطناعية باللغتين لفترة مغلقة مع أزمنة متساوية، تحققت المهمة المحدودة.
- **الفجوة** اختبار طرفي على مطبوعات عامة مستقلة وهاتف غير مثبت. **القبول التالي** طابق كل معرف ومجموع جانبيه مع شريط عام واحجب الشاهد عند الحد الأيمن وبعد تقاعد الطلب.

### P06-29 · دفتر الأسعار والسيولة

- **المطلوب** لقطات متسلسلة واستعادة عمق دون اختلاق بيانات. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_spot_depth.dart)** سلم وفارق وكميات تراكمية وآخر 24 لقطة مرئية.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_spot_depth_test.dart)** اختبارات تغذية وواجهة ببيانات مضبوطة، تشخيص Python العام مستقل عن الهاتف.
- **الفجوة** التعافي المطول وإعادة الأرشيف الفعلي على الهاتف. **القبول التالي** أعد بث لقطة مكررة ثم افصل الشبكة، صفر تكرار أو عينات أثناء الانقطاع ثم استئناف من لقطة صالحة.

بصمة AHV10 المطلوبة `c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7`. لا بد من فصل اختبار الأصل السنوي عن تجارب Chan ونسخة ديسمبر. لا يفتح أي سجل محمي.

## الوظائف الإضافية الثلاث والعشرون

الساعات المرجعية هي نفسها في الصف المشار إليه وتشمل وظائفه الفرعية مرة واحدة. التغطية مفصولة بين فرق التدفق والشريط وتوزيع الحجم، وبين السلم وذاكرة السيولة. أدوار PumpGrok المحلية العشرة ضمن P06-15 ولا تضاف إلى عدد الوكلاء السبعة. لا يوجد اعتماد جهاز لأي صف هنا.

| النظام | أدلة ونقاط | الوظيفة الحالية وحدودها | الفجوة وشرط القبول | Flutter | الجهد |
|---|---|---|---|---|---|
| [المختبر الكمي](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_local_research.dart) | KTFU · 60 | تشغيل محلي وأرشيف نتائج مع حدود زمنية. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_workspace_test.dart) سجل ثنائي اللغة يرفض دليلا يسبق نهاية الفترة بميلي ثانية | التطابق الكامل للإعداد وإلغاء الكتابة المقطوعة. أعد فتح تشغيلين وطابق المعاملات والمصدر والتكلفة ولا تقبل سجلا جزئيا | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_workspace.dart) | P06-14 |
| [Seven Agents](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/role_runtime.py) | KTF · 50 | عقد بسبعة أدوار، أربع خطوات لثلاثة أدوار فقط، أربعة معلقة في هذا المسار. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_role_runtime.py) التحقق من ترتيب الخطوات والأدوار غير المنفذة | غياب إيصالات تنفيذ مستقلة للأدوار الأربعة في هذا البروتوكول. طابق كل خطوة بالمدخل والوقت، أظهر المنع بوضوح واحتفظ بنقض المخاطر وبالمحاكاة فقط | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_role_receipt.dart) | P06-15 |
| [المساعد الشخصي](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | KTFU · 60 | تفسير محلي للأرشيف ونطاق الإعادة والحماية والرسوم. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_chart_research_test.dart) رحلة Linux محفوظة ورفض نتيجة من نطاق قديم | بقاء السياق وسقف الاستدلال بعد إعادة التشغيل. استعد الحوار واعزل تشغيلين وأثبت صفرا من طلبات الشبكة عند ميزانية صفر | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | P06-13 |
| [المحفظة](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/desk_portfolio.py) | KTFU · 60 | لا تقييم بعلامة أقدم من الدخول ولا قمة زائفة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_paper_desk_test.dart) SQLite وتعليق عند التقييم وعودة دون اتصال باللغتين | مصالحة التعرض والارتباط مع فجوات بيانات الهاتف. طابق تعرض مركزين ومصفوفة الترابط بمرجع معلوم، امنع التقييم الناقص واستعد الرصيد بعد انقطاع | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | P06-16 |
| [المخاطر](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/intent_risk_review.py) | KTF · 50 | حجب إيصال تالف أو قديم والحفاظ على قرار الرفض. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_intent_risk_review.py) اختبارات النقض، لا دليل قبول دورة يوم كاملة على الهاتف | إعادة فتح التطبيق حول حدود اليوم وفشل التخزين. اعبر منتصف الليل والدفتر مقفل وأفسد نسخة اختبار، صفر رفع تلقائي للحظر وصفر تجاوز من الوكلاء | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_risk_screen.dart) | P06-18 |
| [التداول الورقي](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | KTFU · 60 | دفتر محلي وإغلاق جزئي وتقاعد تأكيد قديم. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/paper_desk_position_ops_test.dart) إغلاق 0.2 وبقاء 0.3 مع إعادة فتح، لا يثبت تجزئة التنفيذ | مصالحة ملء مجزأ عند الانقطاع. مثّل ملأين وأعد تسليم أحدهما بعد استئناف، عمليتان فريدتان وتطابق المركز والرسوم بلا أوامر حقيقية | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | P06-17 |
| [التحليلات](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/desk_research_analytics.py) | KTF · 50 | قياسات بحثية وعرض نتائج الاستراتيجية والتراجع. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_desk_research_analytics.py) حالات محرك التحليلات ضمن البحث | تصدير واسترجاع كاملان عبر الواجهة غير مؤهلين. صدّر وافتح سجلا ثابتا وقارن عدد الصفقات والرسوم ومنحنى التراجع لآخر خانة معروضة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_strategy_results.dart) | P06-19 |
| [مدير التاريخ](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_public_history.dart) | KTF · 50 | استيراد عام وأرشيف وقرائن استعادة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_public_history_test.dart) اختبارات تاريخ عام وأرشيف، قراءة التخزين الفاشلة غير مغلقة | انقطاع النقل أو خلل علامة الاستئناف. اقطع الاستيراد في ثلاث نقاط وطابق العدد والبصمة مع استيراد نظيف، صفر تكرار وفجوات غير معلنة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_history_archive.dart) | P06-20 |
| [مقارنة المحركات](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_execution_audit.dart) | KTFUR · 70 | فحص نقاط الدخول والخروج والرسوم والأرصدة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_execution_semantics.py) VectorBT ضمن 896 من 896 صف تدريب فقط، 11 مسارا اصطناعيا ورحلة عرض لغتين | دلالات الفجوات والتعبئة لا تتطابق لكل محرك. أعد تشغيل البيانات المسموحة نفسها بمحركين وبيّن أول فرق لكل سجل، افصل الحالات غير القابلة للمقارنة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_execution_audit.dart) | P06-21 |
| [مدير النماذج](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/desk_provider_controls.py) | KTF · 50 | حجز تكلفة مشروط وتحديد سياسة المزود. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_model_providers_test.dart) تنازع SQLite ومهلة وفهرس متأخر، دون استدلال مدفوع | استئناف وحجز غامض بعد موت العملية. أعد طلبين متزامنين وحاك انقطاعا بعد الحجز، خصم واحد كحد أقصى وصفر إرسال عند ميزانية صفر | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_model_providers.dart) | P06-23 |
| [أنظمة السوق](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/forecast_regimes.py) | KTFUR · 70 | عرض ملاءمة مشروطة ورفض أطر غير مكتملة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_forecast_regimes.py) تحقق UTC مستقل وواجهة ثنائية اللغة لأرشيف يناير، منفصل عن الحالات الاصطناعية | إعادة تقدير عند كل حد زمني دون تسريب. أضف مستقبلا إلى عينة معلنة، طابق المخرجات السابقة وتواريخ آخر شمعة لكل إطار وارفض غياب أي فترة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | P06-22 |
| [Order Flow](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/data/binance_trade_footprint.dart) | KTF · 50 | فرق شراء وبيع تراكمي لفترات متصلة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_binance_footprint_test.dart) تصفير بعد فجوة وفصل الفترات، لا إثبات تدفق حي | مقارنة بمرجع صفقات عام مستمر. اقطع فترة وشاهد بدء تراكمي جديد وطابق كل تغير بمعرفات مستقلة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_binance_footprint.dart) | P06-28 |
| [شريط Footprint](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/data/binance_trade_footprint.dart) | KTFU · 60 | تصفية وتفصيل أحجام مع حفظ ترتيب المعرفات. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_binance_footprint_test.dart) رحلة Flutter اصطناعية باللغتين لفترة مغلقة مع أزمنة متساوية، تحققت المهمة المحدودة | اختبار طرفي على مطبوعات عامة مستقلة وهاتف غير مثبت. طابق كل معرف ومجموع جانبيه مع شريط عام واحجب الشاهد عند الحد الأيمن وبعد تقاعد الطلب | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_binance_footprint.dart) | P06-28 |
| [دفتر الأسعار والسيولة](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | KTFU · 60 | سلم وفارق وكميات تراكمية وآخر 24 لقطة مرئية. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_spot_depth_test.dart) اختبارات تغذية وواجهة ببيانات مضبوطة، تشخيص Python العام مستقل عن الهاتف | التعافي المطول وإعادة الأرشيف الفعلي على الهاتف. أعد بث لقطة مكررة ثم افصل الشبكة، صفر تكرار أو عينات أثناء الانقطاع ثم استئناف من لقطة صالحة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | P06-29 |
| [Liquidity Heatmap](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | KTF · 50 | 120 لقطة محفوظة و24 ظاهرة، بلا ملء للفراغات. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_spot_depth_test.dart) حفظ النافذة وحدود المؤشر | دقة الألوان والذاكرة والتوقف الطويل على الهاتف. قارن آخر 24 خلية بالسجل بعد تجاوز 120 لقطة ولا تلوّن زمنا مفقودا | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | P06-29 |
| [Volume Profile](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/data/binance_trade_footprint.dart) | KTF · 50 | تجميع شراء وبيع ونقطة تحكم بين مرساتين. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_binance_footprint_test.dart) فحص المجاميع والفجوات وحجب الشموع المستقبلية | مقارنة مستقلة وإعادة تحديد النطاق باللمس. طابق المجموع ونقطة التحكم على مرجع مجمع وأعد اختيار المرساتين بالعكس | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_binance_footprint.dart) | P06-28 |
| [ICT / SMC](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/ict_research.py) | KT · 35 | فرضيات FVG وSMT وكتل الأوامر وسحب السيولة وCISD. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_ict_research.py) حالات بحثية، دون وعد بتطابق تعريفات طرف آخر | واجهة تفسير ومقارنة وتعريف دقيق لكل منطقة. طابق وقت التأكيد والإبطال لكل نوع مع سجل مستقل وامنع الإظهار قبل التأكيد | — | 40–88 س (1/2/1/1) |
| [Chan Theory](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/chan/structure.mjs) | KTR · 45 | احتواء وكسور ومراكز مؤكدة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_smart_scenarios.py) مطابقة 1440 قراءة بمرجع البادئة على ثلاثة أيام تطوير فقط | تكامل الهاتف والأداء على نطاقات أطول. استأنف عند حدود انقطاع متعددة وطابق زمن أول تأكيد لكل بنية بلا تعديل السابق | — | 40–88 س (1/2/1/1) |
| [Smart Trade Scenarios](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/smart_scenarios.py) | KTR · 45 | سيناريوهات افتراضية على 3 و15 دقيقة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_smart_scenarios.py) 2612 خطة متداخلة و17 معلقة، إعادة 720 و1436 تطابق البادئات | لا استدلال ربحي أو تنفيذ أو عينة مستقلة ثانية. ثبّت المخرجات قبل الوسوم واختبر نافذتين غير محميتين واحتفظ بكل نتيجة ناقصة أو ملتبسة | — | 64–142 س (2/2/2/1) |
| [Advanced Confluence](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/closed_intelligence.py) | KTFUR · 70 | توافق أرشيف 3 و15 و30 و60 دقيقة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_closed_intelligence.py) حساب UTC مستقل على أرشيف وعرض ثنائي اللغة | توليد ومراجعة تفاعلية لكل حد زمني. لا إطار ينتهي بعد وقت القرار، أخف النتيجة عند فقد إطار واحد | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | P06-22 |
| [Auto Anchored VWAP](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/smart_scenarios.py) | KTR · 45 | تفعيل عند كسر مركز أو نطاق، الرسم اليدوي وظيفة مستقلة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_smart_scenarios.py) 212 مرساة تاريخية من نوع النطاق، كسر المركز في حالة مصطنعة فقط | لم يثبت ربط الاختيار التلقائي بالشارت ولا كسر مركز تاريخي. طابق مجموع السعر مضروبا في الحجم مقسوما على مجموع الحجم لكل مرساة، احجب صفر المقام ولا تسبق التأكيد | [مجاور](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/pine_runtime/pine_anchored_vwap.dart) | 40–88 س (1/2/1/1) |
| [تحليل السلسلة](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_whale_inspector.dart) | KTF · 50 | ربط دليل الحيتان والمخاطر بهوية الأصل. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/test/preview34_quant_whale_inspector_test.dart) اختبارات عدم توافق اللقطة والمرجع، لا مصادقة على صحة كل مصدر عام | اكتمال سلسلة المصدر والوقت ونتيجة القراءة المستقلة. أعد جلب عينة عامة بلا توقيع وطابق الهوية والكتلة والتوقيت وارفض لقطة لأصل آخر | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/flutter_app/lib/engineering_preview/preview34_quant_whale_inspector.dart) | P06-24 |
| [Market Intelligence](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/public_intelligence.py) | KT · 35 | قراءة سوق تنبؤ ودفتر وبيانات عقود عامة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10/quant_lab/test_public_intelligence.py) اختبارات الهوية والمحاذاة والعمق غير القابل للتنفيذ | حداثة المصدر والإسناد وواجهة أسباب التعارض. اربط كل قيمة بمصدر وزمن، ارفض هوية مخالفة ولقطة قديمة دون توقيع أو إرسال أوامر | — | 52–118 س (1/2/2/1) |

## إضافة بعد نقطة القياس · P06-15

أصبح [مراجع الحدود الزمنية](../../../quant_lab/role_runtime.py) متاحا من [واجهة الأوامر المحلية](../../../quant_lab/local_worker.py) عبر `audit-research-boundaries` لمعرف تجربة تطوير محلية مكتملة. يربط دليل السوق وإصدار المصدر ومدخلات الاختبار وفاصل الاستبعاد وإيصال المخاطر. غياب إيصال المخاطر يبقي المنع قائما. لا يعيد فتح المدخلات أو تشغيل الاستراتيجية ولا يغيّر عقد الوكلاء السبعة أو يرخّص أي تنفيذ.

أثبت [الاختبار](../../../quant_lab/test_role_boundary_audit.py) على بيانات اختبار محلية تقسيم 400 شمعة إلى 200 سياق و5 استبعاد و195 تقييما ورفض انحراف ميلي ثانية. سبق الاطلاع على كامل فترة التطوير فلا يصح اعتبارها عينة مستقلة. اجتازت 17 حالة على Linux منها 5 جديدة بلا تخط. الدليل منفصل عن الدرجات السابقة، وربط شاشة Flutter والهاتف لهذه الإضافة غير مثبت.

من `quant_lab` نفّذ `python3 -m unittest -v test_role_boundary_audit test_role_runtime test_role_risk_followup test_intent_validation test_intent_risk_review`.

## ترتيب التنفيذ

المسار الحرج لربط الحساب يبدأ بإثبات تثبيت مربوط بتحد مستقل، ثم سلطة التسجيل المحمية وWebAuthn، ثم استعادة جلسة مخولة أو موافقة منفصلة عند الضرورة، ثم الشموع والأسعار وإعادة الاتصال والفصل. يلزم إذن مستقل قبل أي بناء، وقياس حفظ البيانات والترقية على الهاتف. [تقرير حدود EP39](EP39-FEASIBILITY.md) يشرح المانع السابق.

يمكن بالتوازي تأهيل الإعادة ومراجع المؤشرات والتعبئة ومقارنات التكلفة وحالات الإلغاء وحجب الأدلة القديمة. تظل دراسة AHV10 معلقة على الأصل. المقارنة البصرية والسرعة تحتاجان لقطات متطابقة البيانات والقياس على الجهاز قبل إعلان أي مطابقة.

للتحقق من ثبات النتائج على مستودع يحتوي على الالتزام المرجعي، شغّل `python3 docs/engineering/evidence/EP40-SYSTEMS.py --check`. [البيانات](EP40-SYSTEMS.json) و[مولّد التقرير](EP40-SYSTEMS.py).
