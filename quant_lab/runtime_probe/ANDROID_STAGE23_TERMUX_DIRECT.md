# مسار اختياري: تشغيل الاختبار مباشرة داخل Termux

المسار لا يستخدم ADB، ولا يحتاج اقترانًا أو كمبيوتر أو Root أو APK لتطبيق TradeLab. يستخدم الحزمة التي تحققت منها سابقًا ولا يقرأ بيانات التطبيق. قبل البدء أوقف «التصحيح اللاسلكي» من إعدادات Android؛ لا يحتاج هذا المسار إلى شبكة أثناء الاختبار.

احفظ المشغّل باسم `tradelab-direct.py` في التنزيلات، وتحقق من بصمته أولًا. انتقل في Termux إلى نفس مجلد `TradeLab_Android_Native_CLI` الذي سبق أن ظهرت فيه نتيجة التحقق، ثم:

```sh
python ~/storage/downloads/tradelab-direct.py check
python ~/storage/downloads/tradelab-direct.py run
```

إن ظهر `"status": "passed"` انسخ الإيصال فقط إلى التنزيلات:

```sh
cp guest-direct/parity-receipt.json ~/storage/downloads/
```

إذا فشل، يكفي إرسال سطر `DIRECT_...` وحده. لا ترسل رمز الاقتران، أو أي عنوان شبكة، أو سجلًا خامًا. أهم الحالات:

- `DIRECT_BUNDLE_DIRECTORY_REQUIRED`: شغّل الأمر من مجلد الحزمة المستخرج داخل منزل Termux، لا من التنزيلات.
- `DIRECT_EXEC_DENIED`: رفض Android تشغيل الملف في سياق Termux؛ لا تحاول تخطي حماية الجهاز.
- `DIRECT_LINKER_UNAVAILABLE` أو `DIRECT_CPYTHON_INIT_FAILED`: تعذر ربط حزمة Native أو تشغيل Python المضمّن. لا يعد ذلك نتيجة توافق.
- `DIRECT_LOCAL_OR_PAYLOAD_CHECK_FAILED`: فشل فحص الملفات أو متطلبات Termux. لم يصدر إيصال نجاح.

تعتمد قابلية التشغيل من منزل Termux على نسخة Termux وسياسة النظام. توضح [وثائق Android](https://developer.android.com/about/versions/10/behavior-changes-10#execute-permission) أن التطبيقات المستهدفة API 29 فما فوق لا تستدعي execve مباشرة في منزل التطبيق. يشرح [Termux](https://github.com/termux/termux-packages/wiki/Termux-execution-environment) الفروق بين إصداراته. لا يدّعي الاختبار المحلي نجاح التشغيل على جهاز Samsung قبل إيصال حقيقي. هذا اختبار اصطناعي للـNative CLI فقط؛ لا يختبر Flutter أو واجهة التطبيق.
