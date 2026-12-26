# تشغيل TradeLab Native CLI على هاتف Android ARM64 عبر USB

هذا اختبار محلي ولا يبني أو يثبت APK، ولا يفتح ADB لاسلكيًا، ولا يقرأ أو
يعدّل بيانات تطبيق TradeLab المثبّت. الحزمة تحتوي بيانات اصطناعية فقط.

1. ثبّت **Android SDK Platform Tools** من
   [موقع Android الرسمي](https://developer.android.com/tools/releases/platform-tools)
   على حاسوبك، وPython 3.11 أو أحدث. شغّل موجه الأوامر داخل المجلد المستخرج.
   افحص SHA-256 للأرشيف قبل فك الضغط:
   Windows: `Get-FileHash -Algorithm SHA256 .\PACKAGE.tar.gz` في PowerShell،
   Linux: `sha256sum PACKAGE.tar.gz`، macOS: `shasum -a 256 PACKAGE.tar.gz`.
   طابق الناتج مع البصمة التي وصلتك منفصلة. لا تستخدم حزمة لم تتحقق منها.
2. افتح خيارات المطوّر في الهاتف وفَعّل **USB debugging** فقط. أوصل بكابل
   بيانات إلى حاسوبك، وافتح الهاتف ووافق على بصمة هذا الحاسوب فقط.
   أغلق ADB اللاسلكي وافصل أي هاتف آخر. لا ترسل أي رقم تسلسلي أو اعتماد.
   على Windows قد تحتاج تعريف USB الرسمي من الشركة المصنّعة.
3. استخدم البصمة الداخلية المنفصلة المشار إليها في `READ_ME_FIRST.md`:
   في الأوامر أدناه استبدل `PIN` بها. إذا كان ADB في PATH احذف وسيط
   `--adb` ومساره. التشخيص يتحقق من ARM64 وإصدار Android ومقاس الصفحة
   (4096 أو 16384) ومساحة التخزين المحلية، ويتحقق من الحزمة دون نقلها.

**Windows في Command Prompt**:

```bat
run-windows.cmd check --adb "C:\platform-tools\adb.exe" --receipt-sha256 PIN
run-windows.cmd run --adb "C:\platform-tools\adb.exe" --receipt-sha256 PIN
```

**Linux**:

```sh
sh run-linux.sh check --adb "$HOME/platform-tools/adb" --receipt-sha256 PIN
sh run-linux.sh run --adb "$HOME/platform-tools/adb" --receipt-sha256 PIN
```

**macOS**:

```sh
sh run-macos.sh check --adb "$HOME/platform-tools/adb" --receipt-sha256 PIN
sh run-macos.sh run --adb "$HOME/platform-tools/adb" --receipt-sha256 PIN
```

4. ينقل التشغيل الحزمة إلى مجلد جديد تحت `/data/local/tmp`، ويفحص كل
   بصمات الملفات على الهاتف، ويشغل Native CLI ثلاث مرات افتراضيًا. نجاح
   التجارب يشترط تحميل المكتبات عبر Android Dynamic Linker وتهيئة CPython
   واتساق بصمات نواتج Linux واختباري الإلغاء. إذا فشل التشغيل، لا يُنشأ
   إيصال نجاح. إذا أعدت التشغيل استخدم وسيطًا مثل `--out guest-retry`.
5. أرسل **فقط** `guest-new/parity-receipt.json` في المحادثة الخاصة.
   لا يضم الإيصال الرقم التسلسلي أو بصمة إصـدار الجهاز الخام أو معرّف
   الإقلاع أو أسعارًا أو بيانات اعتماد. بعد انتهاء الاختبار يمكنك إطفاء
   USB debugging. إذا انقطع الكابل أثناء التشغيل، لا تعتبر النتيجة
   الجزئية نجاحًا، وأعد وصله للحاسوب نفسه قبل أي تنظيف يدوي لمجلد الاختبار.

## المرحلة الخاصة الثانية

على Linux/macOS فقط في هذا التسليم، وبعد نجاح اختبار اصطناعي مستقل، استخدم
دليل `host/quant_lab/runtime_probe/ANDROID_STAGE21_PRIVATE_PHASE.md`
لإعداد مرجع Linux محلي من الحزمة نفسها، ثم نفّذ المشغّل الجديد بوسيط
`--private-deck` و`--private-deck-sha256` و`--out guest-private`.
المشغّل يعيد التحقق الاصطناعي أولًا ويفحص حالة نفس الهاتف قبل نقل أي
حالة خاصة. لا تشارك المجلد الخاص أو بياناته؛ لا تُستخدم مجموعة الاختبار النهائي.
الملف الناتج يحتوي ملخص عدد الحالات والبصمات لا البيانات الأصلية.

نجاح Native CLI لا يثبت تكامل Flutter أو مطابقة الحركة. كذلك النسخة الحالية
لا تثبت تشغيل AHV10 وForever وFractal الكامل، الفهرس المستديم، تعدد العمال
وعزل انهيار العملية أو الأداء الحراري على الهاتف. هذه بوابات مستقلة.
الاختبار الحركي وتكامل Flutter على هاتف دون نسخة تطبيق مصرح بها يحتاجان إذن
بناء APK تجريبي منفصل. لا يلزم هذا الإذن لاختبار CLI أعلاه.
