# تدقيق Phase 06 بعد تحديثات مصدر EP40

مرجع [المصدر](https://github.com/775878805Osamaha/TradeLab/tree/29e700847dc8942b57e95960df3fd34fa348b55e/) و[المهام الثلاثون](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/docs/engineering/TASKS.json) عند `29e700847dc8942b57e95960df3fd34fa348b55e`. المصدر مؤرّخ بعد تحديثات EP40. يعبّر المقياس عن تغطية أدلة هندسية محددة. يتطلب قبول المنتج وقياس التطابق مع TradingView اختبارات أوسع. نتائج الدفعة التالية تسجّل منفصلة حتى إعادة التحقق. لا يتغير وضع المهام الأصلي بهذا التقرير.

- بنود السجل بالتساوي **59.67% (1790/3000)**. 2 مكتملة ضمن نطاقها المسجل و27 جزئية و1 محجوبة.
- الأنظمة الإضافية بالتساوي **58.7% (1350/2300)**. هذه قراءة أخرى للوظائف، لا تُجمع مع المقياس الأول.
- ربط مصدر Flutter في 27/27 من بنود المستخدم. توثيق تفاعل واجهة في 16/27. **قبول وظيفي موثق على S20 يساوي 0/27 (0%)**. النتيجة غياب الإثبات في السجل ولا تعني أن كل الوظائف تفشل.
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

تتبعت الأداة 234 ملف Dart من نقطة دخول `main_preview40.dart` عبر عقود import وexport وpart. يشترط F ربط السلوك نفسه، والمسار المجاور لا يكفي. T دليل على محتوى الاختبار فقط. U يشترط سجلا إضافيا لنتيجة الواجهة، ولا يحتسب التخطي نجاحا. أرقام التجارب مستمدة من [سجل الاختبارات](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/docs/engineering/TEST-RESULTS.md) و[المصفوفة](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/docs/engineering/INTEGRATION-MATRIX.md) و[الحسابات والرسوم](../../research/ep40-chart.md) و[التحقق من المحفظة](../../research/ep40-paper.md) و[إثبات الجهاز](../../research/ep40-identity.md) و[التاريخ](../../research/ep40-history.md) و[السيناريوهات](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/SMART_SCENARIOS.md).

- **26** F مسار تسليم الحزمة المؤهلة وU إفادة التثبيت وR تحقق مستقل من هوية الحزمة. D وL يحتاجان بقاء البيانات وسلامتها على الهاتف بعد الترقية.
- **27** لهذا التدقيق المكتبي فقط F دمج قفل التبعيات وU سجل فحص فعلي وR مصادر خارجية وD حسم مراجعة التوزيع وL إغلاق المخاطر المكتشفة في النطاق السابق. لا تدل هذه النقاط على هاتف أو إصدار جديد.
- **AHV10** ثبُتت بصمة المصدر ومطابقة شموع السوق الفورية. F وU يخصان واجهة عرض الملخص فقط. لا نقاط لتنفيذ السنة على الهاتف، أو لتطابق عائد مع وسيط خارجي.
- **android** عدد رحلات S20 الموثقة من 27 وظيفة مستخدم. تُفصل بنود الإصدار والتدقيق ودراسة المصدر الخاصة.

## حجم العمل المتبقي

تقدير شرطي لساعات عمل مهندس متمرس للوصول إلى اختبار القبول التالي في كل صف. الحزم مرتبطة بالنقص الموصوف في الصف، وتحتوي التنفيذ والاختبار وإصلاح دورة واحدة. لا يشمل انتظار المالك أو التراخيص أو توافر مدخلات أو تعدد دورات التصحيح أو كامل لغة Pine أو كل خصائص TradingView. لا يتحول تلقائيا إلى موعد.

- E 12–24 ساعة لكل تغيير قاعدة محرك أو عقد تخزين مع حالات حدودية.
- F 6–12 ساعة لكل رحلة واجهة مترجمة مع ربط واختبار.
- V 12–30 ساعة لكل مطابقة مستقلة أو تكامل عبر حد أمني أو مزود.
- D 4–10 ساعة لكل مجموعة قبول هاتف وإعادة تشغيل ومعالجة انحراف محدود.

الجدول يبين عدد الحزم بترتيب E/F/V/D. مجموع بنود السجل 1434–3156 ساعة. الحزم الإضافية المستقلة 206–464 ساعة. التقدير غير المكرر **1640–3620 ساعة**. حد أدنى يفترض وجود مرجع صالح وتوافق الواجهات، وحد أعلى يسمح بمعالجة انحراف التكامل وإعادة الاختبار. تدخل إعادة تأهيل التبعيات عند تبدّلها ضمن التقدير. يسند كل عمل مشترك لمكان واحد. الأرقام افتراضات تخطيط هندسي للبوابات التالية فقط، دون زمن انتظار الاعتمادات أو الوصول أو تعديلات تظهر بعد المقارنة. لا تتنبأ بموعد نهاية المطابقة الكاملة.

## البنود الثلاثون

| المهمة | أدلة محسوبة | نقاط من 100 | E/F/V/D | ساعات | Flutter | S20 |
|---|---|---:|---|---|---|---|
| P06-01 · الشارت | KTFU | 60 | 2/1/1/1 | 46–100 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_screen.dart) | لم يثبت |
| P06-02 · قوائم المراقبة | KTF | 50 | 1/1/0/1 | 22–46 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_watchlist_collections.dart) | لم يثبت |
| P06-03 · الأسواق | KTF | 50 | 1/1/1/1 | 34–76 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_markets_browse.dart) | لم يثبت |
| P06-04 · الماسح | KTFU | 60 | 2/1/1/1 | 46–100 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_markets_browse.dart) | لم يثبت |
| P06-05 · تفاصيل الرمز | KTF | 50 | 1/1/0/1 | 22–46 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_symbol_details.dart) | لم يثبت |
| P06-06 · أدوات الرسم | KTFU | 60 | 2/2/0/1 | 40–82 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_screen.dart) | لم يثبت |
| P06-07 · شجرة العناصر | KTFU | 60 | 1/1/0/1 | 22–46 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_screen.dart) | لم يثبت |
| P06-08 · المؤشرات | KTFUR | 70 | 2/2/1/1 | 52–112 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_indicator_library.dart) | لم يثبت |
| P06-09 · محرر Pine | KTF | 50 | 4/3/3/1 | 106–232 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/pine_runtime/pine_code_editor.dart) | لم يثبت |
| P06-10 · مختبر الاستراتيجية | KTF | 50 | 2/2/2/1 | 64–142 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_strategy_results.dart) | لم يثبت |
| P06-11 · الاختبار العميق | KTF | 50 | 2/2/1/2 | 56–122 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview_deep_backtest.dart) | لم يثبت |
| P06-12 · الإعادة العميقة | KTFUR | 70 | 2/1/1/2 | 50–110 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_deep_replay.dart) | لم يثبت |
| P06-13 · المساعد الشخصي | KTFU | 60 | 2/1/0/1 | 34–70 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | لم يثبت |
| P06-14 · المختبر الكمي | KTFU | 60 | 2/2/1/1 | 52–112 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_workspace.dart) | لم يثبت |
| P06-15 · مكتب الوكلاء | KTFU | 60 | 2/2/1/1 | 52–112 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_agent_run.dart) | لم يثبت |
| P06-16 · المحفظة | KTFU | 60 | 1/2/1/1 | 40–88 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | لم يثبت |
| P06-17 · التداول الورقي | KTFU | 60 | 1/1/1/2 | 38–86 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | لم يثبت |
| P06-18 · المخاطر | KTF | 50 | 1/1/1/2 | 38–86 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_risk_screen.dart) | لم يثبت |
| P06-19 · التحليلات | KTF | 50 | 1/2/1/1 | 40–88 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_strategy_results.dart) | لم يثبت |
| P06-20 · مدير التاريخ | KTF | 50 | 2/1/1/1 | 46–100 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_history_archive.dart) | لم يثبت |
| P06-21 · مقارنة المحركات | KTFUR | 70 | 2/1/2/1 | 58–130 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_execution_audit.dart) | لم يثبت |
| P06-22 · أنظمة السوق | KTFUR | 70 | 2/1/1/1 | 46–100 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | لم يثبت |
| P06-23 · مدير النماذج | KTF | 50 | 2/1/1/1 | 46–100 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_model_providers.dart) | لم يثبت |
| P06-24 · تحليل السلسلة | KTF | 50 | 2/1/2/1 | 58–130 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_whale_inspector.dart) | لم يثبت |
| P06-25 · اتصال cTrader | KTFU | 60 | 3/3/5/3 | 126–288 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_account.dart) | لم يثبت |
| P06-AHV10 · الاستراتيجية الأصلية | KTFUR | 70 | 1/1/2/0 | 42–96 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_ahv10.dart) | خارج النطاق |
| P06-26 · ترقية التطبيق | KTFUR | 70 | 1/1/1/2 | 38–86 | — | لم يثبت |
| P06-27 · تدقيق التبعيات | KTFURDL | 100 | 1/0/1/0 | 24–54 | — | خارج النطاق |
| P06-28 · شريط Footprint | KTFU | 60 | 1/1/1/1 | 34–76 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_binance_footprint.dart) | لم يثبت |
| P06-29 · دفتر الأسعار والسيولة | KTFU | 60 | 2/1/2/2 | 62–140 | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | لم يثبت |

كل صف أدناه يحدد مثال السلوك المشمول والاختبار وحدوده. فتح المصدر أو الاختبار يقود إلى نسخة ثابتة. بوابة الهاتف العامة تتطلب تنفيذ القبول باللغتين واتجاهَي النص، ثم اختبار التعطل والاستعادة دون فساد أو تكرار.

### P06-01 · الشارت

- **المطلوب** تنقل وتخطيطات مستمرة مع حدود الإعادة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_mtf_layout.dart)** عرض إطارين ومزامنة المؤشر وحفظ الاختيار والتنبيه المحلي عند الإغلاق.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_chart_trace_test.dart)** تحقق 1200 حركة و420 حالة سعر على مضيف Flutter. بقي الانحراف البؤري صفرًا في حالتين اصطناعيتين بالعربية والإنجليزية.
- **الفجوة** زمن الإطارات وتعارض اللمس واستعادة التخطيط والإنذارات بعد موت العملية. **القبول التالي** عدّل نافذتين ثم أغلق وافتح وأعد الإطارين، تطابق الإعدادات وصفر عناصر مستقبلية.

### P06-02 · قوائم المراقبة

- **المطلوب** حفظ ترتيب القوائم ومنع السعر القديم. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_watchlist_collections.dart)** مجموعات محفوظة وحماية التعديل عند فشل القراءة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_watchlist_collections_test.dart)** اختبار المجموعات، والسجل يذكر العرض المضغوط.
- **الفجوة** حالة السعر بعد انقطاع ثم بدء بارد. **القبول التالي** أعد التشغيل دون شبكة ثم أعدها، طابق الترتيب ولا تعرض سعرا قديما بصفة حي.

### P06-03 · الأسواق

- **المطلوب** ترتيب السوق واستئناف التحديث. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_spot_ticker_feed.dart)** استقبال Spot وربط الجداول بتغيرات السعر.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_market_ticker_journey_test.dart)** اختبارات تغذية السوق، لا إثبات استئناف هاتف.
- **الفجوة** فجوات الشبكة وتعدد الاشتراك. **القبول التالي** اقطع الشبكة مرتين ثم استأنف، اشتراك واحد ولا صف مكرر أو أقدم.

### P06-04 · الماسح

- **المطلوب** مسح رموز متزامنة بحد زمني. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_spot_scan.dart)** تصفية صفحة Spot الحالية وإظهار المطابقات وربطها بالأسعار المستلمة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_spot_tools_test.dart)** اختبار واجهة يحفظ الاشتراك أثناء التصفية. نطاق العينة هو الصفحة الحالية.
- **الفجوة** تغطية جميع الصفحات في وقت موحد وعمليات المسح بالخلفية. **القبول التالي** قارن ثلاثة رموز بمرجع ثابت واحجب الناقص والمتأخر وعد إلى الرمز من النتيجة.

### P06-05 · تفاصيل الرمز

- **المطلوب** مزامنة التفاصيل عند تبديل الأداة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_symbol_details.dart)** صفحة السعر وتفاصيل الرمز.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_symbol_details_test.dart)** حالات مسار التفاصيل في المصدر.
- **الفجوة** عودة رد قديم بعد تبديل سريع تحتاج إثباتا على الهاتف. **القبول التالي** بدّل A ثم B وأكمل طلب A أخيرا، كل الحقول تخص B.

### P06-06 · أدوات الرسم

- **المطلوب** رسم وتحرير باللمس مع الإعادة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/pine_runtime/pine_drawing_shelf.dart)** إحداثيات وتثبيت وإخفاء الرسم الجزئي عند الرجوع.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_drawing_coordinates_route_test.dart)** السجل يثبت حجب الطرف المستقبلي واستعادة المرساة بالعربية والإنجليزية.
- **الفجوة** تعارض الأصابع والتحجيم والحفظ بعد دوران الجهاز. **القبول التالي** اسحب طرفا وكبّر بإصبعين وأدر الجهاز، تطابق الوقت والسعر ولا تظهر نقطة خارج المتاح.

### P06-07 · شجرة العناصر

- **المطلوب** إدارة الطبقات والحالة المحفوظة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/pine_runtime/pine_drawing_objects.dart)** تسمية وتجميع وبحث ورفع وخفض وقفل وإخفاء الرسوم.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_chart_layers_test.dart)** اختبار طبقات Flutter باللغتين وإعادة تركيب الواجهة، دون إثبات استعادة العملية.
- **الفجوة** هوية الطبقة بعد تبديل التخطيط لم تثبت. **القبول التالي** أعد ترتيب ثلاثة عناصر واقفل واحدا، بدّل التخطيط وأعد التشغيل وطابق الهوية والترتيب والقفل.

### P06-08 · المؤشرات

- **المطلوب** اختيار المصدر وتحرير وحفظ المؤشرات. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_indicator_studies.dart)** 36 تعريفًا مع قوالب مسماة وتعديل المصدر والمعاملات والترتيب والإظهار وارتفاع اللوحة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_indicator_templates_test.dart)** 19 دراسة بستة مصادر في محرك Pine، وقياس مستقل لخمس دراسات بثلاث فترات. تغطية مختبرية لقوالب Flutter.
- **الفجوة** الضبط الشامل لكل تركيبة مصدر ومؤشر على الهاتف. **القبول التالي** قارن كل مصدر معلن بسلسلة ثابتة وافتح الإعدادات بعد بدء بارد باللغتين.

### P06-09 · محرر Pine

- **المطلوب** تحرير وتشخيص وتنفيذ v5 وv6. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/pine_frontend.py)** محرر وتشخيص واستدعاءات مسماة لخمس دوال فنية إضافية في v5 وv6 ضمن مجموعة اللغة المنفذة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_ep40_pine_catalog.py)** مطابقة المعاملات المسماة والموضعية عبر 96 شمعة لكل إصدار مع تراجع الشمعة المفتوحة واستعادة الحالة. لا مقارنة مباشرة بإخراج TradingView لهذه الدوال.
- **الفجوة** تغطية اللغة وإسناد موضع التشخيص المستقل ومخرجات Pine Tiles غير مؤهلة. **القبول التالي** ثبّت حزمة موجبة وسالبة لكل نسخة وطابق الأخطاء ومواقعها والقيم عبر الحفظ والفتح، ارفض غير المدعوم بوضوح.

### P06-10 · مختبر الاستراتيجية

- **المطلوب** مقارنة التنفيذ والرسوم. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_strategy_results.dart)** عرض النتائج وتدقيق التكاليف.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_strategy_cost_audit_test.dart)** حالات تكاليف، لا تعميم لنتائج P06-21 على جميع الاستراتيجيات.
- **الفجوة** فروق ملء الأوامر والتوقيت خارج الحالات المضبوطة. **القبول التالي** طابق سجل كل حدث ورسومه مع مرجع مستقل أو وثق أول اختلاف وسببه.

### P06-11 · الاختبار العميق

- **المطلوب** حساب طويل وإلغاء واسترجاع آمن. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_deep_backtest_driver.dart)** سائق عامل وإيصال نتائج وفترات شهرية.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_deep_worker_monthly_evidence_test.dart)** إيصالات عامل بمدخلات مضبوطة.
- **الفجوة** استمرارية الحساب بعد فقد العامل والذاكرة. **القبول التالي** اقطع حسابا عاما مفتوحا في المنتصف واستأنفه، تطابق المخرجات المتسلسلة مع تشغيل متصل ولا نتيجة للعامل الملغى.

### P06-12 · الإعادة العميقة

- **المطلوب** استعادة وتقدم دون تسريب مستقبلي. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_full_replay_ipc.dart)** تجميع طلبات الرجوع وحراسة رد العامل السابق.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_deep_replay_test.dart)** 638 نقطة و4170 انتقالا مرجعيا ضمن النطاق المسجل، وتجارب Flutter وIPC.
- **الفجوة** لا إثبات لاستعادة Binder على S20 بعد موت العملية. **القبول التالي** اختبر القفز والرجوع عند قتل العامل والتطبيق وطابق موضع الإغلاق وسجل الأحداث دون تخط أو تكرار.

### P06-13 · المساعد الشخصي

- **المطلوب** استعادة الحوار وضبط التكلفة والخصوصية. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_research.dart)** تفسير محلي للرسوم والسياق وبنية الشموع المتاحة في الإعادة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_structure_test.dart)** إعادة خطوة بالعربية والإنجليزية على عرض 320 وحجب الأفق السابق عند العودة مع اختبار سببية للبادئات.
- **الفجوة** بقاء السياق وسقف الاستدلال بعد إعادة التشغيل. **القبول التالي** استعد الحوار واعزل تشغيلين وأثبت صفرا من طلبات الشبكة عند ميزانية صفر.

### P06-14 · المختبر الكمي

- **المطلوب** حفظ إعداد كامل واسترجاعه ومقارنته. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_local_research.dart)** تشغيل محلي وأرشيف نتائج مع حدود زمنية.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_quant_workspace_test.dart)** سجل ثنائي اللغة يرفض دليلا يسبق نهاية الفترة بميلي ثانية.
- **الفجوة** التطابق الكامل للإعداد وإلغاء الكتابة المقطوعة. **القبول التالي** أعد فتح تشغيلين وطابق المعاملات والمصدر والتكلفة ولا تقبل سجلا جزئيا.

### P06-15 · مكتب الوكلاء

- **المطلوب** حداثة أدلة سبعة أدوار وعشرة أدوار محلية. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/role_runtime.py)** تنسيق أدوار بحثية وإيصالات وتدقيق حدود زمنية محلي ونقض حتمي للمخاطر.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_quant_agent_journey_test.dart)** رحلة إيصال ونقض محلي، لا إثبات تشغيل جميع الوكلاء على الهاتف.
- **الفجوة** التمييز بين مجموعتي الأدوار وربط الوقت والهوية بكل نتيجة. **القبول التالي** أدخل دليلا متأخرا وآخر مخالفا لكل مجموعة، صفر قبول للقديم ولا يستطيع أي دور رفع نقض RISK.

### P06-16 · المحفظة

- **المطلوب** تعرض وترابط واستعادة التقييم. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/paper/paper_portfolio_db.dart)** رفض تقييم المحفظة وكتابة قمة عند عودة سعر متأخر بعد تغيير الكمية.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_paper_recovery_test.dart)** اختبار SQLite لخفضين وتكرار إيصال واستئناف وتسعير ناقص وتبديل الرمز، مع اختبارات سابقة لواجهة المكتب.
- **الفجوة** مصالحة التعرض والارتباط مع فجوات بيانات الهاتف. **القبول التالي** طابق تعرض مركزين ومصفوفة الترابط بمرجع معلوم، امنع التقييم الناقص واستعد الرصيد بعد انقطاع.

### P06-17 · التداول الورقي

- **المطلوب** تعبئات جزئية وإعادة اتصال دون تكرار. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart)** دفتر محلي وخفض جزئي ومنع إعادة استخدام مراجعة أو عرض تسعير بعد تغير حالة الإيقاف.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_paper_recovery_test.dart)** استئناف دفتر محلي بعد خفضين يدويين، لا محاكاة تعبئة تلقائية مقسّمة.
- **الفجوة** مصالحة ملء مجزأ عند الانقطاع. **القبول التالي** مثّل تعبئتين لأمر واحد ثم كرر إيصالا بعد استئناف، عمليتان فريدتان وتطابق المركز والرسوم دون أوامر خارجية.

### P06-18 · المخاطر

- **المطلوب** حد يومي ومفتاح إيقاف دائم ونقض حتمي. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/paper/paper_desk_db.dart)** حجب إيصال تالف أو قديم والحفاظ على قرار الرفض.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_paper_recovery_test.dart)** منتصف الليل UTC واستمرار الإيقاف ورفض مراجعة سالبة لحالة الاختبار عند إعادة الفتح، دون إثبات دورة الهاتف.
- **الفجوة** إعادة فتح التطبيق حول حدود اليوم وفشل التخزين. **القبول التالي** اعبر منتصف الليل والدفتر مقفل وأفسد نسخة اختبار، صفر رفع تلقائي للحظر وصفر تجاوز من الوكلاء.

### P06-19 · التحليلات

- **المطلوب** تحليل وتصدير وإعادة فتح قابلة للمطابقة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/desk_research_analytics.py)** قياسات بحثية وعرض نتائج الاستراتيجية والتراجع.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_desk_research_analytics.py)** حالات محرك التحليلات ضمن البحث.
- **الفجوة** تصدير واسترجاع كاملان عبر الواجهة غير مؤهلين. **القبول التالي** صدّر وافتح سجلا ثابتا وقارن عدد الصفقات والرسوم ومنحنى التراجع لآخر خانة معروضة.

### P06-20 · مدير التاريخ

- **المطلوب** استئناف الاستيراد المتقطع. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_public_history.dart)** استيراد عام وأرشيف وقرائن استعادة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_public_history_test.dart)** اختبارات تاريخ عام وأرشيف، قراءة التخزين الفاشلة غير مغلقة.
- **الفجوة** انقطاع النقل أو خلل علامة الاستئناف. **القبول التالي** اقطع الاستيراد في ثلاث نقاط وطابق العدد والبصمة مع استيراد نظيف، صفر تكرار وفجوات غير معلنة.

### P06-21 · مقارنة المحركات

- **المطلوب** تفسير الاختلافات لكل حدث بتكاليف موحدة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_execution_audit.dart)** فحص نقاط الدخول والخروج والرسوم والأرصدة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_execution_semantics.py)** VectorBT ضمن 896 من 896 صف تدريب فقط، 11 مسارا اصطناعيا ورحلة عرض لغتين.
- **الفجوة** دلالات الفجوات والتعبئة لا تتطابق لكل محرك. **القبول التالي** أعد تشغيل البيانات المسموحة نفسها بمحركين وبيّن أول فرق لكل سجل، افصل الحالات غير القابلة للمقارنة.

### P06-22 · أنظمة السوق

- **المطلوب** نمذجة سببية وتواريخ تدريب قابلة للتدقيق. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/forecast_regimes.py)** عرض ملاءمة مشروطة ورفض أطر غير مكتملة.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_forecast_regimes.py)** تحقق UTC مستقل وواجهة ثنائية اللغة لأرشيف يناير، منفصل عن الحالات الاصطناعية.
- **الفجوة** إعادة تقدير عند كل حد زمني دون تسريب. **القبول التالي** أضف مستقبلا إلى عينة معلنة، طابق المخرجات السابقة وتواريخ آخر شمعة لكل إطار وارفض غياب أي فترة.

### P06-23 · مدير النماذج

- **المطلوب** ميزانية وانتهاء مهلة وإبطال نماذج قديمة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/desk_provider_controls.py)** حجز تكلفة مشروط وتحديد سياسة المزود.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_quant_model_providers_test.dart)** تنازع SQLite ومهلة وفهرس متأخر، دون استدلال مدفوع.
- **الفجوة** استئناف وحجز غامض بعد موت العملية. **القبول التالي** أعد طلبين متزامنين وحاك انقطاعا بعد الحجز، خصم واحد كحد أقصى وصفر إرسال عند ميزانية صفر.

### P06-24 · تحليل السلسلة

- **المطلوب** قراءة عامة بمصدر وتاريخ مثبتين. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_whale_inspector.dart)** ربط دليل الحيتان والمخاطر بهوية الأصل.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_quant_whale_inspector_test.dart)** اختبارات عدم توافق اللقطة والمرجع، لا مصادقة على صحة كل مصدر عام.
- **الفجوة** اكتمال سلسلة المصدر والوقت ونتيجة القراءة المستقلة. **القبول التالي** أعد جلب عينة عامة بلا توقيع وطابق الهوية والكتلة والتوقيت وارفض لقطة لأصل آخر.

### P06-25 · اتصال cTrader

- **المطلوب** تثبيت موثق وPasskey وحساب Demo للقراءة فقط. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_session.dart)** طبقة Android للهوية والإثبات وطلب تسجيل المالك ومرجع مشفر. رصيد وأسعار وشموع قيد التكوين وصفحات تاريخ واستئناف وفصل ضمن مسار قراءة تجريبي مغلق.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_session_test.dart)** JVM وAndroid SDK على المضيف، Flutter وWebAuthn وRedis ببيانات معزولة واختبارات انقطاع وسحب صلاحية. لا إثبات لاشتراك وسيط أو جهاز حقيقي.
- **الفجوة** إثبات عتادي وسلطة مستقلة ومخزون المالك وجلسة Demo واحدة وتشغيل محمي غير منشور ومصالحة الجهاز بعد الفصل. **القبول التالي** تحقق خادم من تحد فريد ومفتاح التطبيق، ثم تسجيل UV وحساب Demo VIEW واحد ورصيد ورموز وسعران وشموع، عودة بعد 25 و300 ثانية وانقطاع وإغلاق ثم فصل يمنع إعادة الاستخدام.

### P06-AHV10 · الاستراتيجية الأصلية

- **المطلوب** BTCUSDT Spot لعام 2025 على 3 دقائق. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/ahv10_spot_year.py)** مطابقة البصمة وتشغيل خاص للمنطق الأصلي وعرض ملخص النتائج العامة دون نشر المصدر.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_ahv10_spot_year.py)** 525600 دقيقة و175200 شمعة BTC مطابقة للتجميع و175200 شمعة ETH محاذية. ثمانية اختبارات تدخل مستقبلية مستقلة. راجع تقرير السنة لفصل الإعدادات.
- **الفجوة** مطابقة وسيط مستقل للحجم والهامش والتكلفة دون تغيير المصدر، وعدم فتح العينة المحمية. **القبول التالي** قارن سجل الإشارات والأوامر والتعبئات والانزلاق مع تصدير مطابق للإعدادات واشرح أول فرق. افصل نتائج كل شهر وقيود الدلالة الإحصائية.

### P06-26 · ترقية التطبيق

- **المطلوب** تحديث يحتفظ بالتوقيع والبيانات. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/tool/engineering_preview/ep40_source.py)** هوية الحزمة وشهادة الإصدار المتوقعة ورمز 592002 في مصدر ترقية EP40، وإيصال تسليم EP39.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/runtime_probe/test_ep40_android.py)** إنشاء طبقة المصدر وفحص SDK وعقد التخزين دون بناء APK. إفادة التثبيت تخص EP39 فقط.
- **الفجوة** استمرار البيانات عند الترقية التالية غير مثبت ويتطلب إذن بناء لاحقا. **القبول التالي** قارن المعرف والتوقيع ورقم أكبر من 592001 وبصمات السجل وتخطيطين قبل التحديث وبعده بلا مسح بيانات.

### P06-27 · تدقيق التبعيات

- **المطلوب** تراخيص وثغرات التبعيات الموزعة. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/docs/engineering/SECURITY.md)** جرد وإغلاق تدقيق الحزمة المؤهلة عند نقطة الأساس فقط.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/docs/engineering/evidence/security-audit.json)** مراجعة OSV وPyPI وملفات الترخيص والحمولة المقفلة، نطاق EP39.
- **الفجوة** أي تغيير في رسم التبعيات يحتاج فحص فرق مستقلا. **القبول التالي** استخرج فرق قفل المرشح التالي وطابق الرخص وأغلق التحذيرات غير المعالجة قبل الإتاحة.

### P06-28 · شريط Footprint

- **المطلوب** صفقات فترة مغلقة متسقة الاتجاه والزمن. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/data/binance_trade_footprint.dart)** تصفية وتفصيل أحجام مع حفظ ترتيب المعرفات.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_binance_footprint_test.dart)** رحلة Flutter اصطناعية باللغتين لفترة مغلقة مع أزمنة متساوية، تحققت المهمة المحدودة.
- **الفجوة** اختبار طرفي على مطبوعات عامة مستقلة وهاتف غير مثبت. **القبول التالي** طابق كل معرف ومجموع جانبيه مع شريط عام واحجب الشاهد عند الحد الأيمن وبعد تقاعد الطلب.

### P06-29 · دفتر الأسعار والسيولة

- **المطلوب** لقطات متسلسلة واستعادة عمق دون اختلاق بيانات. **[الموجود](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_spot_depth.dart)** سلم وفارق وكميات تراكمية وآخر 24 لقطة مرئية.
- **[حدود الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_spot_depth_test.dart)** اختبارات تغذية وواجهة ببيانات مضبوطة، تشخيص Python العام مستقل عن الهاتف.
- **الفجوة** التعافي المطول وإعادة الأرشيف الفعلي على الهاتف. **القبول التالي** أعد بث لقطة مكررة ثم افصل الشبكة، صفر تكرار أو عينات أثناء الانقطاع ثم استئناف من لقطة صالحة.

بصمة AHV10 المطلوبة `c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7`. لا بد من فصل اختبار الأصل السنوي عن تجارب Chan ونسخة ديسمبر. لا يفتح أي سجل محمي.

## الوظائف الإضافية الثلاث والعشرون

الساعات المرجعية هي نفسها في الصف المشار إليه وتشمل وظائفه الفرعية مرة واحدة. التغطية مفصولة بين فرق التدفق والشريط وتوزيع الحجم، وبين السلم وذاكرة السيولة. أدوار PumpGrok المحلية العشرة ضمن P06-15 ولا تضاف إلى عدد الوكلاء السبعة. لا يوجد اعتماد جهاز لأي صف هنا.

| النظام | أدلة ونقاط | الوظيفة الحالية وحدودها | الفجوة وشرط القبول | Flutter | الجهد |
|---|---|---|---|---|---|
| [المختبر الكمي](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_local_research.dart) | KTFU · 60 | تشغيل محلي وأرشيف نتائج مع حدود زمنية. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_quant_workspace_test.dart) سجل ثنائي اللغة يرفض دليلا يسبق نهاية الفترة بميلي ثانية | التطابق الكامل للإعداد وإلغاء الكتابة المقطوعة. أعد فتح تشغيلين وطابق المعاملات والمصدر والتكلفة ولا تقبل سجلا جزئيا | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_workspace.dart) | P06-14 |
| [Seven Agents](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/role_runtime.py) | KTF · 50 | عقد بسبعة أدوار، أربع خطوات لثلاثة أدوار فقط، أربعة معلقة في هذا المسار. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_role_runtime.py) التحقق من ترتيب الخطوات والأدوار غير المنفذة | غياب إيصالات تنفيذ مستقلة للأدوار الأربعة في هذا البروتوكول. طابق كل خطوة بالمدخل والوقت، أظهر المنع بوضوح واحتفظ بنقض المخاطر وبالمحاكاة فقط | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_role_receipt.dart) | P06-15 |
| [المساعد الشخصي](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | KTFU · 60 | تفسير محلي للرسوم والسياق وبنية الشموع المتاحة في الإعادة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_structure_test.dart) إعادة خطوة بالعربية والإنجليزية على عرض 320 وحجب الأفق السابق عند العودة مع اختبار سببية للبادئات | بقاء السياق وسقف الاستدلال بعد إعادة التشغيل. استعد الحوار واعزل تشغيلين وأثبت صفرا من طلبات الشبكة عند ميزانية صفر | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | P06-13 |
| [المحفظة](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/paper/paper_portfolio_db.dart) | KTFU · 60 | رفض تقييم المحفظة وكتابة قمة عند عودة سعر متأخر بعد تغيير الكمية. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_paper_recovery_test.dart) اختبار SQLite لخفضين وتكرار إيصال واستئناف وتسعير ناقص وتبديل الرمز، مع اختبارات سابقة لواجهة المكتب | مصالحة التعرض والارتباط مع فجوات بيانات الهاتف. طابق تعرض مركزين ومصفوفة الترابط بمرجع معلوم، امنع التقييم الناقص واستعد الرصيد بعد انقطاع | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | P06-16 |
| [المخاطر](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/paper/paper_desk_db.dart) | KTF · 50 | حجب إيصال تالف أو قديم والحفاظ على قرار الرفض. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_paper_recovery_test.dart) منتصف الليل UTC واستمرار الإيقاف ورفض مراجعة سالبة لحالة الاختبار عند إعادة الفتح، دون إثبات دورة الهاتف | إعادة فتح التطبيق حول حدود اليوم وفشل التخزين. اعبر منتصف الليل والدفتر مقفل وأفسد نسخة اختبار، صفر رفع تلقائي للحظر وصفر تجاوز من الوكلاء | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_risk_screen.dart) | P06-18 |
| [التداول الورقي](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | KTFU · 60 | دفتر محلي وخفض جزئي ومنع إعادة استخدام مراجعة أو عرض تسعير بعد تغير حالة الإيقاف. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_paper_recovery_test.dart) استئناف دفتر محلي بعد خفضين يدويين، لا محاكاة تعبئة تلقائية مقسّمة | مصالحة ملء مجزأ عند الانقطاع. مثّل تعبئتين لأمر واحد ثم كرر إيصالا بعد استئناف، عمليتان فريدتان وتطابق المركز والرسوم دون أوامر خارجية | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_paper_desk.dart) | P06-17 |
| [التحليلات](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/desk_research_analytics.py) | KTF · 50 | قياسات بحثية وعرض نتائج الاستراتيجية والتراجع. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_desk_research_analytics.py) حالات محرك التحليلات ضمن البحث | تصدير واسترجاع كاملان عبر الواجهة غير مؤهلين. صدّر وافتح سجلا ثابتا وقارن عدد الصفقات والرسوم ومنحنى التراجع لآخر خانة معروضة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_strategy_results.dart) | P06-19 |
| [مدير التاريخ](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_public_history.dart) | KTF · 50 | استيراد عام وأرشيف وقرائن استعادة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_public_history_test.dart) اختبارات تاريخ عام وأرشيف، قراءة التخزين الفاشلة غير مغلقة | انقطاع النقل أو خلل علامة الاستئناف. اقطع الاستيراد في ثلاث نقاط وطابق العدد والبصمة مع استيراد نظيف، صفر تكرار وفجوات غير معلنة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_history_archive.dart) | P06-20 |
| [مقارنة المحركات](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_execution_audit.dart) | KTFUR · 70 | فحص نقاط الدخول والخروج والرسوم والأرصدة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_execution_semantics.py) VectorBT ضمن 896 من 896 صف تدريب فقط، 11 مسارا اصطناعيا ورحلة عرض لغتين | دلالات الفجوات والتعبئة لا تتطابق لكل محرك. أعد تشغيل البيانات المسموحة نفسها بمحركين وبيّن أول فرق لكل سجل، افصل الحالات غير القابلة للمقارنة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_execution_audit.dart) | P06-21 |
| [مدير النماذج](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/desk_provider_controls.py) | KTF · 50 | حجز تكلفة مشروط وتحديد سياسة المزود. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_quant_model_providers_test.dart) تنازع SQLite ومهلة وفهرس متأخر، دون استدلال مدفوع | استئناف وحجز غامض بعد موت العملية. أعد طلبين متزامنين وحاك انقطاعا بعد الحجز، خصم واحد كحد أقصى وصفر إرسال عند ميزانية صفر | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_model_providers.dart) | P06-23 |
| [أنظمة السوق](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/forecast_regimes.py) | KTFUR · 70 | عرض ملاءمة مشروطة ورفض أطر غير مكتملة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_forecast_regimes.py) تحقق UTC مستقل وواجهة ثنائية اللغة لأرشيف يناير، منفصل عن الحالات الاصطناعية | إعادة تقدير عند كل حد زمني دون تسريب. أضف مستقبلا إلى عينة معلنة، طابق المخرجات السابقة وتواريخ آخر شمعة لكل إطار وارفض غياب أي فترة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | P06-22 |
| [Order Flow](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/data/binance_trade_footprint.dart) | KTF · 50 | فرق شراء وبيع تراكمي لفترات متصلة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_binance_footprint_test.dart) تصفير بعد فجوة وفصل الفترات، لا إثبات تدفق حي | مقارنة بمرجع صفقات عام مستمر. اقطع فترة وشاهد بدء تراكمي جديد وطابق كل تغير بمعرفات مستقلة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_binance_footprint.dart) | P06-28 |
| [شريط Footprint](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/data/binance_trade_footprint.dart) | KTFU · 60 | تصفية وتفصيل أحجام مع حفظ ترتيب المعرفات. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_binance_footprint_test.dart) رحلة Flutter اصطناعية باللغتين لفترة مغلقة مع أزمنة متساوية، تحققت المهمة المحدودة | اختبار طرفي على مطبوعات عامة مستقلة وهاتف غير مثبت. طابق كل معرف ومجموع جانبيه مع شريط عام واحجب الشاهد عند الحد الأيمن وبعد تقاعد الطلب | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_binance_footprint.dart) | P06-28 |
| [دفتر الأسعار والسيولة](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | KTFU · 60 | سلم وفارق وكميات تراكمية وآخر 24 لقطة مرئية. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_spot_depth_test.dart) اختبارات تغذية وواجهة ببيانات مضبوطة، تشخيص Python العام مستقل عن الهاتف | التعافي المطول وإعادة الأرشيف الفعلي على الهاتف. أعد بث لقطة مكررة ثم افصل الشبكة، صفر تكرار أو عينات أثناء الانقطاع ثم استئناف من لقطة صالحة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | P06-29 |
| [Liquidity Heatmap](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | KTF · 50 | 120 لقطة محفوظة و24 ظاهرة، بلا ملء للفراغات. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_spot_depth_test.dart) حفظ النافذة وحدود المؤشر | دقة الألوان والذاكرة والتوقف الطويل على الهاتف. قارن آخر 24 خلية بالسجل بعد تجاوز 120 لقطة ولا تلوّن زمنا مفقودا | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_spot_depth.dart) | P06-29 |
| [Volume Profile](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/data/binance_trade_footprint.dart) | KTF · 50 | تجميع شراء وبيع ونقطة تحكم بين مرساتين. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_binance_footprint_test.dart) فحص المجاميع والفجوات وحجب الشموع المستقبلية | مقارنة مستقلة وإعادة تحديد النطاق باللمس. طابق المجموع ونقطة التحكم على مرجع مجمع وأعد اختيار المرساتين بالعكس | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_binance_footprint.dart) | P06-28 |
| [ICT / SMC](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_structure.dart) | KTFU · 60 | تحديد فجوات FVG وسحب السيولة وكتل الأوامر وتحولات CISD على شموع مغلقة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_structure_test.dart) مرجع اصطناعي وبادئات وإعادة على Flutter، دون تأهيل SMT عبر أصلين | تأكيد SMT ومدة كل منطقة حتى إبطالها ومقارنة التعريفات. طابق وقت التأكيد والإبطال لكل نوع مع سجل مستقل وامنع الإظهار قبل التأكيد | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_structure_view.dart) | 34–76 س (1/1/1/1) |
| [Chan Theory](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/chan/structure.mjs) | KTFUR · 70 | التواءات وضربات مؤكدة بعد معالجة الاحتواء في Flutter. المقاطع والمراكز الأوسع في البحث. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_structure_test.dart) 1440 قراءة تاريخية تخص المرجع البحثي. يختبر Flutter البادئات في نافذة مصطنعة فقط | نقل المقاطع والمراكز مع زمن التأكيد واختبار ذاكرة الإعادة. استأنف عند حدود انقطاع متعددة وطابق زمن أول تأكيد لكل بنية بلا تعديل السابق | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_structure_view.dart) | 34–76 س (1/1/1/1) |
| [Smart Trade Scenarios](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/smart_scenarios.py) | KTFUR · 70 | سيناريو نطاق سعري تفسيري في Flutter على شموع مغلقة، ومكتبة سيناريوهات أوسع في البحث. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_smart_scenarios.py) 2612 خطة متداخلة و17 معلقة، إعادة 720 و1436 تطابق البادئات | اختبار نطاق ثان مستقل وربط جميع العائلات بنتائجها دون تسرب مستقبلي. ثبّت المخرجات قبل الوسوم واختبر نافذتين غير محميتين واحتفظ بكل نتيجة ناقصة أو ملتبسة | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_structure_view.dart) | 58–130 س (2/1/2/1) |
| [Advanced Confluence](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/closed_intelligence.py) | KTFUR · 70 | توافق أرشيف 3 و15 و30 و60 دقيقة. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_closed_intelligence.py) حساب UTC مستقل على أرشيف وعرض ثنائي اللغة | توليد ومراجعة تفاعلية لكل حد زمني. لا إطار ينتهي بعد وقت القرار، أخف النتيجة عند فقد إطار واحد | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_chart_research.dart) | P06-22 |
| [Auto Anchored VWAP](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/smart_scenarios.py) | KTFUR · 70 | مرساة تلقائية عند كسر نطاق مع تجميع السعر والحجم. كسر المركز في البحث. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/quant_lab/test_smart_scenarios.py) 212 مرساة تاريخية من نوع النطاق، كسر المركز في حالة مصطنعة فقط | لم يتأهل كسر مركز تاريخي أو استئناف المرساة على الهاتف. طابق مجموع السعر مضروبا في الحجم مقسوما على مجموع الحجم لكل مرساة، احجب صفر المقام ولا تسبق التأكيد | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_structure_view.dart) | 34–76 س (1/1/1/1) |
| [تحليل السلسلة](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_whale_inspector.dart) | KTF · 50 | ربط دليل الحيتان والمخاطر بهوية الأصل. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/preview34_quant_whale_inspector_test.dart) اختبارات عدم توافق اللقطة والمرجع، لا مصادقة على صحة كل مصدر عام | اكتمال سلسلة المصدر والوقت ونتيجة القراءة المستقلة. أعد جلب عينة عامة بلا توقيع وطابق الهوية والكتلة والتوقيت وارفض لقطة لأصل آخر | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/preview34_quant_whale_inspector.dart) | P06-24 |
| [Market Intelligence](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_market_intelligence.dart) | KTFU · 60 | استيراد محلي حسب الطلب للقطات Polymarket وHyperliquid العامة مع فحص التعارض والمصدر. [الفحص](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/test/ep40_market_intelligence_test.dart) رفض اللقطة القديمة والهوية غير المتسقة وواجهة عربية وإنجليزية في بيئة مضيفة | المزامنة المباشرة المستمرة وصلاحية اللقطات بعد إعادة تشغيل الهاتف. اربط كل قيمة بمصدر وزمن، ارفض هوية مخالفة ولقطة قديمة دون توقيع أو إرسال أوامر | [موصول](https://github.com/775878805Osamaha/TradeLab/blob/29e700847dc8942b57e95960df3fd34fa348b55e/flutter_app/lib/engineering_preview/ep40_market_intelligence.dart) | 46–106 س (1/1/2/1) |

## دليل بحثي مستقل عن رحلات الهاتف · P06-15

أصبح [مراجع الحدود الزمنية](../../../quant_lab/role_runtime.py) متاحا من [واجهة الأوامر المحلية](../../../quant_lab/local_worker.py) عبر `audit-research-boundaries` لمعرف تجربة تطوير محلية مكتملة. يربط دليل السوق وإصدار المصدر ومدخلات الاختبار وفاصل الاستبعاد وإيصال المخاطر. غياب إيصال المخاطر يبقي المنع قائما. لا يعيد فتح المدخلات أو تشغيل الاستراتيجية ولا يغيّر عقد الوكلاء السبعة أو يرخّص أي تنفيذ.

أثبت [الاختبار](../../../quant_lab/test_role_boundary_audit.py) على بيانات اختبار محلية تقسيم 400 شمعة إلى 200 سياق و5 استبعاد و195 تقييما ورفض انحراف ميلي ثانية. سبق الاطلاع على كامل فترة التطوير فلا يصح اعتبارها عينة مستقلة. اجتازت 17 حالة على Linux منها 5 جديدة بلا تخط. الدليل منفصل عن الدرجات السابقة، وربط شاشة Flutter والهاتف لهذه الإضافة غير مثبت.

من `quant_lab` نفّذ `python3 -m unittest -v test_role_boundary_audit test_role_runtime test_role_risk_followup test_intent_validation test_intent_risk_review`.

## ترتيب التنفيذ

المسار الحرج لربط الحساب يبدأ بإثبات تثبيت مربوط بتحد مستقل، ثم سلطة التسجيل المحمية وWebAuthn، ثم استعادة جلسة مخولة أو موافقة منفصلة عند الضرورة، ثم الشموع والأسعار وإعادة الاتصال والفصل. يلزم إذن مستقل قبل أي بناء، وقياس حفظ البيانات والترقية على الهاتف. [تقرير حدود EP39](EP39-FEASIBILITY.md) يشرح المانع السابق.

يمكن بالتوازي تأهيل الإعادة ومراجع المؤشرات والتعبئة ومقارنات التكلفة وحالات الإلغاء وحجب الأدلة القديمة. تتطلب دراسة AHV10 مطابقة خارجية لإعدادات المحاكاة وأول اختلاف في التنفيذ. المقارنة البصرية والسرعة تحتاجان لقطات متطابقة البيانات والقياس على الجهاز قبل إعلان أي مطابقة.

للتحقق من ثبات النتائج على مستودع يحتوي على الالتزام المرجعي، شغّل `python3 docs/engineering/evidence/EP40-SYSTEMS.py --check`. [البيانات](EP40-SYSTEMS.json) و[مولّد التقرير](EP40-SYSTEMS.py).
