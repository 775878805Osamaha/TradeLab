#!/usr/bin/env python3
"""Rebuild the frozen Phase 06 evidence index offline. No strategy input is accessed."""
import argparse
from collections import Counter
from fractions import Fraction
import json
from pathlib import Path
from posixpath import dirname, join, normpath
import re
import subprocess

BASE = "0d0e9f7df764e7247bbd6dbb1f56ca4937bb4e10"
HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
ORIGIN = f"https://github.com/775878805Osamaha/TradeLab/blob/{BASE}/"

def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode()

def read(path):
    return git("show", f"{BASE}:{path}")

paths = set(git("ls-tree", "-r", "--name-only", BASE).splitlines())
tasks = {t["id"][4:]: t for t in json.loads(read("docs/engineering/TASKS.json"))}
assert len(tasks) == 30
gate = {
    "K": (20, "سلوك أساسي للنظام موجود في المصدر، وفق المثال المحدد في الصف"),
    "T": (15, "حالة اختبار آلية ذات تحقق محدد لذلك السلوك، حتى لو لم يثبت تشغيلها على الهاتف"),
    "F": (15, "مسار Flutter يعرض ذلك السلوك أو ناتجه في شجرة دخول Preview"),
    "U": (10, "نتيجة تفاعل واجهة موثقة في السجل ضمن ذلك النطاق"),
    "R": (10, "مرجع مستقل أو بيانات عامة فعلية لنفس السلوك، لا تكفي محاكاة الخادم"),
    "D": (20, "تحقق الوظيفة المطلوبة على Galaxy S20 في النسخة المستهدفة"),
    "L": (10, "نجاح حالة الفشل أو الاسترداد المحددة على الهاتف"),
}
units = {
    "E": (12, 24, "تغيير قاعدة محرك أو عقد تخزين مع حالات حدودية"),
    "F": (6, 12, "رحلة واجهة مترجمة مع ربط واختبار"),
    "V": (12, 30, "مطابقة مستقلة أو تكامل عبر حد أمني أو مزود"),
    "D": (4, 10, "مجموعة قبول هاتف وإعادة تشغيل ومعالجة انحراف محدود"),
}
# id, name, credits, number of E/F/V/D work packages, product behavior, source, delivered,
# Flutter route, test, evidence boundary, unresolved obstacle, next acceptance test.
core = """
01|الشارت|KTFU|2211|تنقل وتخطيطات مستمرة مع حدود الإعادة|e:chart_screen|تحويل موضع 60 شمعة من 5 دقائق إلى 20 شمعة من 15 دقيقة|e:chart_screen|t:chart_journey|سجل Linux يثبت رفض الإغلاق الخاطئ وحجب المستقبل في الإعادة|استمرار النوافذ والنطاقات بعد إنهاء العملية غير مؤهل|عدّل نافذتين ثم أغلق وافتح وأعد الإطارين، تطابق الإعدادات وصفر عناصر مستقبلية
02|قوائم المراقبة|KTF|1101|حفظ ترتيب القوائم ومنع السعر القديم|e:watchlist_collections|مجموعات محفوظة وحماية التعديل عند فشل القراءة|e:watchlist_collections|t:watchlist_collections|اختبار المجموعات، والسجل يذكر العرض المضغوط|حالة السعر بعد انقطاع ثم بدء بارد|أعد التشغيل دون شبكة ثم أعدها، طابق الترتيب ولا تعرض سعرا قديما بصفة حي
03|الأسواق|KTF|1111|ترتيب السوق واستئناف التحديث|e:spot_ticker_feed|استقبال Spot وربط الجداول بتغيرات السعر|e:markets_browse|t:market_ticker_journey|اختبارات تغذية السوق، لا إثبات استئناف هاتف|فجوات الشبكة وتعدد الاشتراك|اقطع الشبكة مرتين ثم استأنف، اشتراك واحد ولا صف مكرر أو أقدم
04|الماسح|KT|2211|مسح رموز متزامنة بحد زمني|q:role_market_scout|تصفية وتحليل أدلة سوق مسجلة|e:quant_scout_screen|q:test_role_market_scout|اختبار البحث المحلي، شاشة الدليل لا تثبت وجود ماسح حي|تغطية المصدر المتزامنة وأثر النقص غير مؤهلين|قارن ثلاثة رموز بمرجع ثابت واحجب الناقص والمتأخر وعد إلى الرمز من النتيجة
05|تفاصيل الرمز|KTF|1101|مزامنة التفاصيل عند تبديل الأداة|e:symbol_details|صفحة السعر وتفاصيل الرمز|e:symbol_details|t:symbol_details|حالات مسار التفاصيل في المصدر|عودة رد قديم بعد تبديل سريع تحتاج إثباتا على الهاتف|بدّل A ثم B وأكمل طلب A أخيرا، كل الحقول تخص B
06|أدوات الرسم|KTFU|2201|رسم وتحرير باللمس مع الإعادة|p:pine_drawing_shelf|إحداثيات وتثبيت وإخفاء الرسم الجزئي عند الرجوع|e:chart_screen|t:drawing_coordinates_route|السجل يثبت حجب الطرف المستقبلي واستعادة المرساة بالعربية والإنجليزية|تعارض الأصابع والتحجيم والحفظ بعد دوران الجهاز|اسحب طرفا وكبّر بإصبعين وأدر الجهاز، تطابق الوقت والسعر ولا تظهر نقطة خارج المتاح
07|شجرة العناصر|KTF|1101|إدارة الطبقات والحالة المحفوظة|p:pine_drawing_objects|فلترة وترتيب وإخفاء وقفل الرسم|e:chart_screen|f:pine_drawing_layer_order|حالات ترتيب الطبقات والفلاتر|هوية الطبقة بعد تبديل التخطيط لم تثبت|أعد ترتيب ثلاثة عناصر واقفل واحدا، بدّل التخطيط وأعد التشغيل وطابق الهوية والترتيب والقفل
08|المؤشرات|KTFUR|2311|اختيار المصدر وتحرير وحفظ المؤشرات|e:indicator_studies|مصادر سعر وصيغ وفترات ومفضلة ونوافذ|e:indicator_library|t:indicator_studies|84 حالة توجيه وبادئة وستة ضوابط مستقلة، وتجربة ROC وHLC3 مضغوطة|الضبط الشامل لكل تركيبة مصدر ومؤشر على الهاتف|قارن كل مصدر معلن بسلسلة ثابتة وافتح الإعدادات بعد بدء بارد باللغتين
09|محرر Pine|KTF|4331|تحرير وتشخيص وتنفيذ v5 وv6|p:pine_code_editor|تحرير وتشخيص ضمن مجموعة جزئية من اللغة|p:pine_code_editor|f:pine_editor_diagnostic_lease|اختبار صلاحية التشخيص عند التعديل، دون ادعاء شمول اللغة|تنقص تغطية ميزات اللغة ومرجع نتائج مستقل|ثبّت حزمة موجبة وسالبة لكل نسخة وطابق الأخطاء ومواقعها والقيم عبر الحفظ والفتح، ارفض غير المدعوم بوضوح
10|مختبر الاستراتيجية|KTF|2221|مقارنة التنفيذ والرسوم|e:strategy_results|عرض النتائج وتدقيق التكاليف|e:strategy_results|t:strategy_cost_audit|حالات تكاليف، لا تعميم لنتائج P06-21 على جميع الاستراتيجيات|فروق ملء الأوامر والتوقيت خارج الحالات المضبوطة|طابق سجل كل حدث ورسومه مع مرجع مستقل أو وثق أول اختلاف وسببه
11|الاختبار العميق|KTF|2212|حساب طويل وإلغاء واسترجاع آمن|e:deep_backtest_driver|سائق عامل وإيصال نتائج وفترات شهرية|a:preview_deep_backtest|t:deep_worker_monthly_evidence|إيصالات عامل بمدخلات مضبوطة|استمرارية الحساب بعد فقد العامل والذاكرة|اقطع حسابا عاما مفتوحا في المنتصف واستأنفه، تطابق المخرجات المتسلسلة مع تشغيل متصل ولا نتيجة للعامل الملغى
12|الإعادة العميقة|KTFUR|2112|استعادة وتقدم دون تسريب مستقبلي|e:full_replay_ipc|تجميع طلبات الرجوع وحراسة رد العامل السابق|e:deep_replay|t:deep_replay|638 نقطة و4170 انتقالا مرجعيا ضمن النطاق المسجل، وتجارب Flutter وIPC|لا إثبات لاستعادة Binder على S20 بعد موت العملية|اختبر القفز والرجوع عند قتل العامل والتطبيق وطابق موضع الإغلاق وسجل الأحداث دون تخط أو تكرار
13|المساعد الشخصي|KTFU|2201|استعادة الحوار وضبط التكلفة والخصوصية|e:chart_research|تفسير محلي للأرشيف ونطاق الإعادة والحماية والرسوم|e:chart_research|t:chart_research|رحلة Linux محفوظة ورفض نتيجة من نطاق قديم|بقاء السياق وسقف الاستدلال بعد إعادة التشغيل|استعد الحوار واعزل تشغيلين وأثبت صفرا من طلبات الشبكة عند ميزانية صفر
14|المختبر الكمي|KTFU|2211|حفظ إعداد كامل واسترجاعه ومقارنته|e:quant_local_research|تشغيل محلي وأرشيف نتائج مع حدود زمنية|e:quant_workspace|t:quant_workspace|سجل ثنائي اللغة يرفض دليلا يسبق نهاية الفترة بميلي ثانية|التطابق الكامل للإعداد وإلغاء الكتابة المقطوعة|أعد فتح تشغيلين وطابق المعاملات والمصدر والتكلفة ولا تقبل سجلا جزئيا
15|مكتب الوكلاء|KTFU|2211|حداثة أدلة سبعة أدوار وعشرة أدوار محلية|q:role_runtime|تنسيق أدوار بحثية وإيصالات وحجب حتمي للمخاطر|e:quant_agent_run|t:quant_agent_journey|رحلة إيصال ونقض محلي، لا إثبات تشغيل جميع الوكلاء على الهاتف|التمييز بين مجموعتي الأدوار وربط الوقت والهوية بكل نتيجة|أدخل دليلا متأخرا وآخر مخالفا لكل مجموعة، صفر قبول للقديم ولا يستطيع أي دور رفع نقض RISK
16|المحفظة|KTFU|2211|تعرض وترابط واستعادة التقييم|q:desk_portfolio|لا تقييم بعلامة أقدم من الدخول ولا قمة زائفة|e:quant_paper_desk|t:quant_paper_desk|SQLite وتعليق عند التقييم وعودة دون اتصال باللغتين|مصالحة التعرض والارتباط مع فجوات بيانات الهاتف|طابق تعرض مركزين ومصفوفة الترابط بمرجع معلوم، امنع التقييم الناقص واستعد الرصيد بعد انقطاع
17|التداول الورقي|KTFU|2112|تعبئات جزئية وإعادة اتصال دون تكرار|e:quant_paper_desk|دفتر محلي وإغلاق جزئي وتقاعد تأكيد قديم|e:quant_paper_desk|f:paper_desk_position_ops|إغلاق 0.2 وبقاء 0.3 مع إعادة فتح، لا يثبت تجزئة التنفيذ|مصالحة ملء مجزأ عند الانقطاع|مثّل ملأين وأعد تسليم أحدهما بعد استئناف، عمليتان فريدتان وتطابق المركز والرسوم بلا أوامر حقيقية
18|المخاطر|KTF|2112|حد يومي ومفتاح إيقاف دائم ونقض حتمي|q:intent_risk_review|حجب إيصال تالف أو قديم والحفاظ على قرار الرفض|e:quant_risk_screen|q:test_intent_risk_review|اختبارات النقض، لا دليل قبول دورة يوم كاملة على الهاتف|إعادة فتح التطبيق حول حدود اليوم وفشل التخزين|اعبر منتصف الليل والدفتر مقفل وأفسد نسخة اختبار، صفر رفع تلقائي للحظر وصفر تجاوز من الوكلاء
19|التحليلات|KTF|1211|تحليل وتصدير وإعادة فتح قابلة للمطابقة|q:desk_research_analytics|قياسات بحثية وعرض نتائج الاستراتيجية والتراجع|e:strategy_results|q:test_desk_research_analytics|حالات محرك التحليلات ضمن البحث|تصدير واسترجاع كاملان عبر الواجهة غير مؤهلين|صدّر وافتح سجلا ثابتا وقارن عدد الصفقات والرسوم ومنحنى التراجع لآخر خانة معروضة
20|مدير التاريخ|KTF|2111|استئناف الاستيراد المتقطع|e:public_history|استيراد عام وأرشيف وقرائن استعادة|e:history_archive|t:public_history|اختبارات تاريخ عام وأرشيف، قراءة التخزين الفاشلة غير مغلقة|انقطاع النقل أو خلل علامة الاستئناف|اقطع الاستيراد في ثلاث نقاط وطابق العدد والبصمة مع استيراد نظيف، صفر تكرار وفجوات غير معلنة
21|مقارنة المحركات|KTFUR|2121|تفسير الاختلافات لكل حدث بتكاليف موحدة|e:execution_audit|فحص نقاط الدخول والخروج والرسوم والأرصدة|e:execution_audit|q:test_execution_semantics|VectorBT ضمن 896 من 896 صف تدريب فقط، 11 مسارا اصطناعيا ورحلة عرض لغتين|دلالات الفجوات والتعبئة لا تتطابق لكل محرك|أعد تشغيل البيانات المسموحة نفسها بمحركين وبيّن أول فرق لكل سجل، افصل الحالات غير القابلة للمقارنة
22|أنظمة السوق|KTFUR|2111|نمذجة سببية وتواريخ تدريب قابلة للتدقيق|q:forecast_regimes|عرض ملاءمة مشروطة ورفض أطر غير مكتملة|e:chart_research|q:test_forecast_regimes|تحقق UTC مستقل وواجهة ثنائية اللغة لأرشيف يناير، منفصل عن الحالات الاصطناعية|إعادة تقدير عند كل حد زمني دون تسريب|أضف مستقبلا إلى عينة معلنة، طابق المخرجات السابقة وتواريخ آخر شمعة لكل إطار وارفض غياب أي فترة
23|مدير النماذج|KTF|2111|ميزانية وانتهاء مهلة وإبطال نماذج قديمة|q:desk_provider_controls|حجز تكلفة مشروط وتحديد سياسة المزود|e:quant_model_providers|t:quant_model_providers|تنازع SQLite ومهلة وفهرس متأخر، دون استدلال مدفوع|استئناف وحجز غامض بعد موت العملية|أعد طلبين متزامنين وحاك انقطاعا بعد الحجز، خصم واحد كحد أقصى وصفر إرسال عند ميزانية صفر
24|تحليل السلسلة|KTF|2121|قراءة عامة بمصدر وتاريخ مثبتين|e:quant_whale_inspector|ربط دليل الحيتان والمخاطر بهوية الأصل|e:quant_whale_inspector|t:quant_whale_inspector|اختبارات عدم توافق اللقطة والمرجع، لا مصادقة على صحة كل مصدر عام|اكتمال سلسلة المصدر والوقت ونتيجة القراءة المستقلة|أعد جلب عينة عامة بلا توقيع وطابق الهوية والكتلة والتوقيت وارفض لقطة لأصل آخر
25|اتصال cTrader|KTF|6453|تثبيت موثق وPasskey وحساب Demo للقراءة فقط|e:ctrader|عقد الجاهزية وربط المتصفح والعودة وإدارة الحساب، لا إثبات تثبيت موثوق في EP39|e:ctrader|t:ctrader_cold_return|18 حالة عودة مصطنعة، وأدلة مستقلة على عوائق النشر لا تثبت حسابا متصلا|إثبات التثبيت وسلطة المالك والجلسة ونطاق الخادم وموافقات التنشيط|تحقق خادم من تحد فريد ومفتاح التطبيق، ثم تسجيل UV وحساب Demo VIEW واحد ورصيد ورموز وسعران وشموع، عودة بعد 25 و300 ثانية وانقطاع وإغلاق ثم فصل يمنع إعادة الاستخدام
AHV10|الاستراتيجية الأصلية|–|2140|BTCUSDT Spot لعام 2025 على 3 دقائق|q:ahv10_acceptance|أدوات قياس وحراسة، لا تشغيل للمنطق المعتمد|–|q:test_ahv10_acceptance|اختبار أداة القبول لا يمنح نقاطا لمنطق غائب|BLOCKED_SOURCE_MISSING، النسخة البحثية المختلفة غير صالحة للاستبدال|تحقق البصمة أولا ثم 175200 شمعة ثلاثية و525600 دقيقة بلا فجوة في UTC، سجلات رسوم وانزلاق وبادئات وطيّات زمنية منفصلة دون فتح Holdout
26|ترقية التطبيق|KTFUR|1112|تحديث يحتفظ بالتوقيع والبيانات|flutter_app/tool/engineering_preview/preview_ctrader_android.py|فحوص هوية ورمز وحزمة ARM64 وملف تسليم EP39|–|q:runtime_probe/test_preview_ctrader_android|فحوص بيانات وصفية وتسليم، إفادة المالك تثبت تثبيت EP39 فقط|استمرار البيانات عند الترقية التالية غير مثبت ويتطلب إذن بناء لاحقا|قارن المعرف والتوقيع ورقم أكبر من 592001 وبصمات السجل وتخطيطين قبل التحديث وبعده بلا مسح بيانات
27|تدقيق التبعيات|KTFURDL|1010|تراخيص وثغرات التبعيات الموزعة|docs/engineering/SECURITY.md|جرد وإغلاق تدقيق الحزمة المؤهلة عند نقطة الأساس فقط|–|docs/engineering/evidence/security-audit.json|مراجعة OSV وPyPI وملفات الترخيص والحمولة المقفلة، نطاق EP39|أي تغيير في رسم التبعيات يحتاج فحص فرق مستقلا|استخرج فرق قفل المرشح التالي وطابق الرخص وأغلق التحذيرات غير المعالجة قبل الإتاحة
28|شريط Footprint|KTFU|1111|صفقات فترة مغلقة متسقة الاتجاه والزمن|d:binance_trade_footprint|تصفية وتفصيل أحجام مع حفظ ترتيب المعرفات|e:binance_footprint|t:binance_footprint|رحلة Flutter اصطناعية باللغتين لفترة مغلقة مع أزمنة متساوية، تحققت المهمة المحدودة|اختبار طرفي على مطبوعات عامة مستقلة وهاتف غير مثبت|طابق كل معرف ومجموع جانبيه مع شريط عام واحجب الشاهد عند الحد الأيمن وبعد تقاعد الطلب
29|دفتر الأسعار والسيولة|KTFU|2122|لقطات متسلسلة واستعادة عمق دون اختلاق بيانات|e:spot_depth|سلم وفارق وكميات تراكمية وآخر 24 لقطة مرئية|e:spot_depth|t:spot_depth|اختبارات تغذية وواجهة ببيانات مضبوطة، تشخيص Python العام مستقل عن الهاتف|التعافي المطول وإعادة الأرشيف الفعلي على الهاتف|أعد بث لقطة مكررة ثم افصل الشبكة، صفر تكرار أو عينات أثناء الانقطاع ثم استئناف من لقطة صالحة
"""
# Additional features that are narrower than a TASKS row or independent of it.
# A 0000 count means the work is already allocated in a parent row.
details = """
07A|Seven Agents|KTF|0000|تنسيق سبعة أدوار مع إثبات التنفيذ|q:role_runtime|عقد بسبعة أدوار، أربع خطوات لثلاثة أدوار فقط، أربعة معلقة في هذا المسار|e:quant_role_receipt|q:test_role_runtime|التحقق من ترتيب الخطوات والأدوار غير المنفذة|غياب إيصالات تنفيذ مستقلة للأدوار الأربعة في هذا البروتوكول|طابق كل خطوة بالمدخل والوقت، أظهر المنع بوضوح واحتفظ بنقض المخاطر وبالمحاكاة فقط
OF|Order Flow|KTF|0000|حساب التدفق المتصل|d:binance_trade_footprint|فرق شراء وبيع تراكمي لفترات متصلة|e:binance_footprint|t:binance_footprint|تصفير بعد فجوة وفصل الفترات، لا إثبات تدفق حي|مقارنة بمرجع صفقات عام مستمر|اقطع فترة وشاهد بدء تراكمي جديد وطابق كل تغير بمعرفات مستقلة
HM|Liquidity Heatmap|KTF|0000|تاريخ السيولة عند مستويات السعر|e:spot_depth|120 لقطة محفوظة و24 ظاهرة، بلا ملء للفراغات|e:spot_depth|t:spot_depth|حفظ النافذة وحدود المؤشر|دقة الألوان والذاكرة والتوقف الطويل على الهاتف|قارن آخر 24 خلية بالسجل بعد تجاوز 120 لقطة ولا تلوّن زمنا مفقودا
VP|Volume Profile|KTF|0000|حجم بحسب السعر على نطاق محدد|d:binance_trade_footprint|تجميع شراء وبيع ونقطة تحكم بين مرساتين|e:binance_footprint|t:binance_footprint|فحص المجاميع والفجوات وحجب الشموع المستقبلية|مقارنة مستقلة وإعادة تحديد النطاق باللمس|طابق المجموع ونقطة التحكم على مرجع مجمع وأعد اختيار المرساتين بالعكس
ICT|ICT / SMC|KT|1211|مناطق وحوادث مؤكدة زمنيا|q:ict_research|فرضيات FVG وSMT وكتل الأوامر وسحب السيولة وCISD|–|q:test_ict_research|حالات بحثية، دون وعد بتطابق تعريفات طرف آخر|واجهة تفسير ومقارنة وتعريف دقيق لكل منطقة|طابق وقت التأكيد والإبطال لكل نوع مع سجل مستقل وامنع الإظهار قبل التأكيد
CHAN|Chan Theory|KTR|1211|تحليل هيكلي متزايد دون إعادة رسم الماضي|quant_lab/chan/structure.mjs|احتواء وكسور ومراكز مؤكدة|–|q:test_smart_scenarios|مطابقة 1440 قراءة بمرجع البادئة على ثلاثة أيام تطوير فقط|تكامل الهاتف والأداء على نطاقات أطول|استأنف عند حدود انقطاع متعددة وطابق زمن أول تأكيد لكل بنية بلا تعديل السابق
SC|Smart Trade Scenarios|KTR|2221|خطط تحليلية وحدود نتائج سببية|q:smart_scenarios|سيناريوهات افتراضية على 3 و15 دقيقة|–|q:test_smart_scenarios|2612 خطة متداخلة و17 معلقة، إعادة 720 و1436 تطابق البادئات|لا استدلال ربحي أو تنفيذ أو عينة مستقلة ثانية|ثبّت المخرجات قبل الوسوم واختبر نافذتين غير محميتين واحتفظ بكل نتيجة ناقصة أو ملتبسة
CF|Advanced Confluence|KTFUR|0000|اتساق نهاية أطر زمنية متعددة|q:closed_intelligence|توافق أرشيف 3 و15 و30 و60 دقيقة|e:chart_research|q:test_closed_intelligence|حساب UTC مستقل على أرشيف وعرض ثنائي اللغة|توليد ومراجعة تفاعلية لكل حد زمني|لا إطار ينتهي بعد وقت القرار، أخف النتيجة عند فقد إطار واحد
VW|Auto Anchored VWAP|KTR|1211|مرساة تلقائية مؤكدة وتراكم مرجح بالحجم|q:smart_scenarios|تفعيل عند كسر مركز أو نطاق، الرسم اليدوي وظيفة مستقلة|p:pine_anchored_vwap|q:test_smart_scenarios|212 مرساة تاريخية من نوع النطاق، كسر المركز في حالة مصطنعة فقط|لم يثبت ربط الاختيار التلقائي بالشارت ولا كسر مركز تاريخي|طابق مجموع السعر مضروبا في الحجم مقسوما على مجموع الحجم لكل مرساة، احجب صفر المقام ولا تسبق التأكيد
MI|Market Intelligence|KT|1221|الربط بين مصادر سوق عامة موثقة|q:public_intelligence|قراءة سوق تنبؤ ودفتر وبيانات عقود عامة|–|q:test_public_intelligence|اختبارات الهوية والمحاذاة والعمق غير القابل للتنفيذ|حداثة المصدر والإسناد وواجهة أسباب التعارض|اربط كل قيمة بمصدر وزمن، ارفض هوية مخالفة ولقطة قديمة دون توقيع أو إرسال أوامر
"""
# Unique references, no contribution to TASKS percentages.
other = ["14","07A","13","16","18","17","19","20","21","23","22","OF","28","29","HM","VP","ICT","CHAN","SC","CF","VW","24","MI"]
parent = {"07A":"15","OF":"28","HM":"29","VP":"28","CF":"22"}
prefixes = {
    "e": "flutter_app/lib/engineering_preview/preview34_{}.dart",
    "a": "flutter_app/lib/engineering_preview/{}.dart",
    "p": "flutter_app/lib/pine_runtime/{}.dart",
    "d": "flutter_app/lib/data/{}.dart",
    "q": "quant_lab/{}.py",
    "t": "flutter_app/test/preview34_{}_test.dart",
    "f": "flutter_app/test/{}_test.dart",
}

def filepath(code):
    if code == "–":
        return None
    value = prefixes[code[0]].format(code[2:]) if ":" in code else code
    assert value in paths, value
    return value

def reachable():
    # Textual imports are necessary but cannot establish product accessibility alone.
    entry = "flutter_app/lib/engineering_preview/main_preview34.dart"
    stack, seen = [entry], set()
    while stack:
        path = stack.pop()
        if path in seen:
            continue
        seen.add(path)
        for dep in re.findall(r"""(?m)^\s*(?:import|export|part)\s+['"]([^'"]+)['"]""", read(path)):
            direct = dep.replace("package:tradelab_flutter/", "flutter_app/lib/")
            linked = direct if direct != dep else normpath(join(dirname(path), dep))
            if linked in paths and linked.startswith("flutter_app/lib/"):
                stack.append(linked)
    return seen

def parse(text, links):
    rows = {}
    for line in text.strip().splitlines():
        key, name, credit, counts, requirement, src, done, ui, test, coverage, gap, target = line.split("|")
        scored = credit.replace("–", "")
        assert key not in rows and set(scored) <= gate.keys()
        assert len(set(scored)) == len(scored)
        ui = filepath(ui)
        assert not ui or ui in links, (key, ui)
        assert ui or "F" not in scored or key in ("26","27")
        assert len(counts) == 4 and counts.isdigit()
        work = dict(zip(units, map(int, counts)))
        hours = [sum(units[k][n]*v for k,v in work.items()) for n in (0,1)]
        task = tasks.get(key)
        rows[key] = dict(
            id=f"P06-{key}" if task else key, system=name,
            baseline_status=task["status"] if task else None, scope=requirement,
            source=filepath(src), implementation=done, flutter_source=ui,
            flutter_evidence="linked" if ui and "F" in scored else "adjacent" if ui else "not_applicable" if key in ("26","27") else "not_established",
            test_or_record=filepath(test), tested_scope=coverage,
            reference=task["evidence"] if task else [],
            acceptance_original=task["acceptance"] if task else None,
            blocker=gap, next_acceptance=target,
            phone="not_applicable" if key in ("27","AHV10") else "not_verified",
            passed_evidence_gates=list(scored), points=sum(gate[c][0] for c in scored),
            packages=work, remaining_hours=hours if counts!="0000" else None,
            effort_included_in="P06-"+parent[key] if key in parent else None)
    return rows

def build():
    links = reachable()
    main = parse(core, links)
    assert list(main) == list(tasks)
    distinct = parse(details, links)
    assert not set(main) & set(distinct)
    assert len(set(other)) == len(other) == 23
    assert set(distinct) <= set(other)
    extra = {k:(main | distinct)[k] for k in other}
    return main, extra, distinct, len(links)


def stats(rows):
    values = list(rows.values())
    points = sum(r["points"] for r in values)
    return dict(points=points, maximum=100*len(values), percent=round(float(Fraction(points,len(values))),2),
                gate_counts={g:sum(g in r["passed_evidence_gates"] for r in values) for g in gate})

def effort(rows):
    packages = {u:sum(r["packages"][u] for r in rows.values()) for u in units}
    return dict(packages=packages,hours=[sum(units[u][n]*v for u,v in packages.items()) for n in (0,1)])

def brief(s):
    return f"{s['percent']}% ({s['points']}/{s['maximum']})"

def ref(row, key, label):
    path = row[key]
    return f"[{label}]({ORIGIN}{path})" if path else "—"

def span(values):
    return "–".join(map(str,values))

def render():
    main, extras, unique, links = build()
    ms, xs = stats(main), stats(extras)
    mobile = {k:r for k,r in main.items() if k not in ("26","27","AHV10")}
    assert len(mobile) == 27 and len(main) == 30
    ps = stats(mobile)["gate_counts"]
    assert ps["D"] == ps["L"] == 0 and len(extras)==23
    assert sum(v[0] for v in gate.values()) == 100
    assert len(set(main) & set(extras)) == 13
    statuses = Counter(r["baseline_status"] for r in main.values())
    notes = {
        "scope": "المرجع ثابت قبل تعديلات EP40. القياس لتغطية الأدلة وليس نسبة نجاح المنتج أو التشابه مع TradingView.",
        "26": "F مسار تسليم الحزمة المؤهلة وU إفادة التثبيت وR تحقق مستقل من هوية الحزمة. D وL يحتاجان بقاء البيانات وسلامتها على الهاتف بعد الترقية.",
        "27": "لهذا التدقيق المكتبي فقط F دمج قفل التبعيات وU سجل فحص فعلي وR مصادر خارجية وD حسم مراجعة التوزيع وL إغلاق المخاطر المكتشفة في النطاق السابق. لا تدل هذه النقاط على هاتف أو إصدار جديد.",
        "AHV10":"صفر لسلوك الاستراتيجية إلى حين مطابقة SHA-256 للأصل. لا نقاط لأدوات الفحص وحدها.",
        "android":"عدد رحلات S20 الموثقة من 27 وظيفة مستخدم. تُفصل بنود الإصدار والتدقيق ودراسة المصدر الخاصة.",
        "extras":"عرض متداخل مع المهمة الأم. تُحتسب ساعات الإضافات المنفردة فقط خارج الثلاثين.",
    }
    combined = effort(main|unique)
    data = dict(baseline=BASE,method=notes,weights=gate,work_units=units,
                task_statuses=statuses,task_metrics=ms,additional_metrics=xs,
                android=dict(features=len(mobile),static_routes=ps["F"],documented_ui=ps["U"],
                             physical_feature_acceptance=ps["D"],physical_recovery=ps["L"]),
                effort=dict(core=effort(main),extra_only=effort(unique),nonoverlap=combined),
                task_rows=list(main.values()),
                additional_rows=[dict(row, id_additional=pos) for pos,row in enumerate(extras.values(),1)])
    data["post_baseline"] = {
        "task": "P06-15", "included_in_baseline_points": False,
        "command": "audit-research-boundaries", "authority": "offline_report_only",
        "files": ["quant_lab/role_runtime.py", "quant_lab/local_worker.py", "quant_lab/test_role_boundary_audit.py"],
        "platform": "Linux Python 3.12", "new_tests": 5, "combined_passed": 17,
        "skipped": 0, "phone": "not_tested", "qualification": False,
    }
    out = []
    p = out.append
    p("# تدقيق Phase 06 قبل تطوير EP40\n")
    p(f"مرجع [المصدر]({ORIGIN.replace('/blob/','/tree/')}) و[المهام الثلاثون]({ORIGIN}docs/engineering/TASKS.json) عند `{BASE}`. {notes['scope']} نتائج الدفعة التالية تسجّل منفصلة حتى إعادة التحقق. لا يتغير وضع المهام الأصلي بهذا التقرير.\n")
    p(f"- بنود السجل بالتساوي **{brief(ms)}**. {statuses['VERIFIED']} مكتملة ضمن نطاقها المسجل و{statuses['PARTIALLY_VERIFIED']} جزئية و{statuses['BLOCKED']} محجوبة.")
    p(f"- الأنظمة الإضافية بالتساوي **{brief(xs)}**. هذه قراءة أخرى للوظائف، لا تُجمع مع المقياس الأول.")
    p(f"- ربط مصدر Flutter في {ps['F']}/27 من بنود المستخدم. توثيق تفاعل واجهة في {ps['U']}/27. **قبول وظيفي موثق على S20 يساوي 0/27 (0%)**. النتيجة غياب الإثبات في السجل ولا تعني أن كل الوظائف تفشل.")
    p("- إفادة التثبيت تخص EP39. [اختبار Android المنفصل](P06-27-ANDROID.md) و[حدود المستهلكين](P06-27-CONSUMERS.md) لا يغطيان رحلات الجهاز. لا نقاط للهاتف من Linux أو محاكي API 33.\n")
    p("## منهج القياس\n")
    p("الوزن ثنائي لكل دليل. الشرط غير المثبت يساوي صفرا. كل بند له 100 نقطة. المتوسط مجموع النقاط مقسوما على عدد البنود. الأوزان اختيار تخطيطي معلن، ولا توجد هنا عينة تسمح بتقدير احتمال نجاح الإصدار.\n")
    p("| الرمز | الوزن | شرط الاحتساب |\n|---|---:|---|")
    for key,(weight,label) in gate.items():
        p(f"| {key} | {weight} | {label} |")
    p(f"\nتتبعت الأداة {links} ملف Dart من نقطة دخول `main_preview34.dart` عبر عقود import وexport وpart. يشترط F ربط السلوك نفسه، والمسار المجاور لا يكفي. T دليل على محتوى الاختبار فقط. U يشترط سجلا إضافيا لنتيجة الواجهة، ولا يحتسب التخطي نجاحا. أرقام التجارب مستمدة من [سجل الاختبارات]({ORIGIN}docs/engineering/TEST-RESULTS.md) و[المصفوفة]({ORIGIN}docs/engineering/INTEGRATION-MATRIX.md) و[السيناريوهات]({ORIGIN}quant_lab/SMART_SCENARIOS.md).\n")
    for code in ("26","27","AHV10","android"):
        p(f"- **{code}** {notes[code]}")
    p("\n## حجم العمل المتبقي\n")
    p("تقدير شرطي لساعات عمل مهندس متمرس للوصول إلى اختبار القبول التالي في كل صف. الحزم مرتبطة بالنقص الموصوف في الصف، وتحتوي التنفيذ والاختبار وإصلاح دورة واحدة. لا يشمل انتظار المالك أو التراخيص أو توافر مدخلات أو تعدد دورات التصحيح أو كامل لغة Pine أو كل خصائص TradingView. لا يتحول تلقائيا إلى موعد.\n")
    for code,(lo,hi,label) in units.items():
        p(f"- {code} {lo}–{hi} ساعة لكل {label}.")
    p(f"\nالجدول يبين عدد الحزم بترتيب E/F/V/D. مجموع بنود السجل {span(effort(main)['hours'])} ساعة. الحزم الإضافية المستقلة {span(effort(unique)['hours'])} ساعة. التقدير غير المكرر **{span(combined['hours'])} ساعة**. حد أدنى يفترض وجود مرجع صالح وتوافق الواجهات، وحد أعلى يسمح بمعالجة انحراف التكامل وإعادة الاختبار. أعمال إعادة التأهيل المستقبلية مثل P06-27 مقدرة حتى عند اجتياز النطاق السابق.\n")
    p("## البنود الثلاثون\n")
    p("| المهمة | أدلة محسوبة | نقاط من 100 | E/F/V/D | ساعات | Flutter | S20 |\n|---|---|---:|---|---|---|---|")
    for r in main.values():
        counts="/".join(map(str,r["packages"].values()))
        phone="خارج النطاق" if r["phone"]=="not_applicable" else "لم يثبت"
        fl=ref(r,"flutter_source","موصول" if r["flutter_evidence"]=="linked" else "مجاور")
        p(f"| {r['id']} · {r['system']} | {''.join(r['passed_evidence_gates']) or '—'} | {r['points']} | {counts} | {span(r['remaining_hours'])} | {fl} | {phone} |")
    p("\nكل صف أدناه يحدد مثال السلوك المشمول والاختبار وحدوده. فتح المصدر أو الاختبار يقود إلى نسخة ثابتة. بوابة الهاتف العامة تتطلب تنفيذ القبول باللغتين واتجاهَي النص، ثم اختبار التعطل والاستعادة دون فساد أو تكرار.\n")
    for r in main.values():
        p(f"### {r['id']} · {r['system']}\n")
        p(f"- **المطلوب** {r['scope']}. **{ref(r,'source','الموجود')}** {r['implementation']}.")
        p(f"- **{ref(r,'test_or_record','حدود الفحص')}** {r['tested_scope']}.")
        p(f"- **الفجوة** {r['blocker']}. **القبول التالي** {r['next_acceptance']}.\n")
    p("بصمة AHV10 المطلوبة `c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7`. لا بد من فصل اختبار الأصل السنوي عن تجارب Chan ونسخة ديسمبر. لا يفتح أي سجل محمي.\n")
    p("## الوظائف الإضافية الثلاث والعشرون\n")
    p("الساعات المرجعية هي نفسها في الصف المشار إليه وتشمل وظائفه الفرعية مرة واحدة. التغطية مفصولة بين فرق التدفق والشريط وتوزيع الحجم، وبين السلم وذاكرة السيولة. أدوار PumpGrok المحلية العشرة ضمن P06-15 ولا تضاف إلى عدد الوكلاء السبعة. لا يوجد اعتماد جهاز لأي صف هنا.\n")
    p("| النظام | أدلة ونقاط | الوظيفة الحالية وحدودها | الفجوة وشرط القبول | Flutter | الجهد |\n|---|---|---|---|---|---|")
    for key,r in extras.items():
        work = r["effort_included_in"] or (r["id"] if key in main else f"{span(r['remaining_hours'])} س ({'/'.join(map(str,r['packages'].values()))})")
        fl = ref(r,"flutter_source","موصول" if r["flutter_evidence"]=="linked" else "مجاور")
        p(f"| {ref(r,'source',r['system'])} | {''.join(r['passed_evidence_gates'])} · {r['points']} | {r['implementation']}. {ref(r,'test_or_record','الفحص')} {r['tested_scope']} | {r['blocker']}. {r['next_acceptance']} | {fl} | {work} |")
    p("\n## إضافة بعد نقطة القياس · P06-15\n")
    p("أصبح [مراجع الحدود الزمنية](../../../quant_lab/role_runtime.py) متاحا من [واجهة الأوامر المحلية](../../../quant_lab/local_worker.py) عبر `audit-research-boundaries` لمعرف تجربة تطوير محلية مكتملة. يربط دليل السوق وإصدار المصدر ومدخلات الاختبار وفاصل الاستبعاد وإيصال المخاطر. غياب إيصال المخاطر يبقي المنع قائما. لا يعيد فتح المدخلات أو تشغيل الاستراتيجية ولا يغيّر عقد الوكلاء السبعة أو يرخّص أي تنفيذ.\n")
    p("أثبت [الاختبار](../../../quant_lab/test_role_boundary_audit.py) على بيانات اختبار محلية تقسيم 400 شمعة إلى 200 سياق و5 استبعاد و195 تقييما ورفض انحراف ميلي ثانية. سبق الاطلاع على كامل فترة التطوير فلا يصح اعتبارها عينة مستقلة. اجتازت 17 حالة على Linux منها 5 جديدة بلا تخط. الدليل منفصل عن الدرجات السابقة، وربط شاشة Flutter والهاتف لهذه الإضافة غير مثبت.\n")
    p("من `quant_lab` نفّذ `python3 -m unittest -v test_role_boundary_audit test_role_runtime test_role_risk_followup test_intent_validation test_intent_risk_review`.\n")
    p("## ترتيب التنفيذ\n")
    p("المسار الحرج لربط الحساب يبدأ بإثبات تثبيت مربوط بتحد مستقل، ثم سلطة التسجيل المحمية وWebAuthn، ثم استعادة جلسة مخولة أو موافقة منفصلة عند الضرورة، ثم الشموع والأسعار وإعادة الاتصال والفصل. يلزم إذن مستقل قبل أي بناء، وقياس حفظ البيانات والترقية على الهاتف. [تقرير حدود EP39](EP39-FEASIBILITY.md) يشرح المانع السابق.\n")
    p("يمكن بالتوازي تأهيل الإعادة ومراجع المؤشرات والتعبئة ومقارنات التكلفة وحالات الإلغاء وحجب الأدلة القديمة. تظل دراسة AHV10 معلقة على الأصل. المقارنة البصرية والسرعة تحتاجان لقطات متطابقة البيانات والقياس على الجهاز قبل إعلان أي مطابقة.\n")
    p("للتحقق من ثبات النتائج على مستودع يحتوي على الالتزام المرجعي، شغّل `python3 docs/engineering/evidence/EP40-SYSTEMS.py --check`. [البيانات](EP40-SYSTEMS.json) و[مولّد التقرير](EP40-SYSTEMS.py).")
    return data, "\n".join(out)+"\n"

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check",action="store_true")
    args = parser.parse_args()
    data, report = render()
    for ext,text in (("json",json.dumps(data,ensure_ascii=False,indent=2)+"\n"),("md",report)):
        destination = Path(__file__).with_suffix("."+ext)
        if args.check:
            if destination.read_text(encoding="utf-8") != text:
                raise SystemExit(f"Out of date {destination.name}")
        else:
            destination.write_text(text,encoding="utf-8")
    print({k:data[k] for k in ("task_metrics","additional_metrics","android","effort")})
