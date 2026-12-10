# اختبار AHV10 Replay الخاص على هاتف Android ARM64

هذه حزمة **خاصة لك وحدك**. لا تنشرها أو تشارك ملفات المدخلات والأوركل أو
الفهرس أو المفاتيح. لا تستبدل حزمة R2 أو تعدّل تطبيق TradeLab المثبت.
لا تستخدم ADB، ولا تُنشئ APK، ولا تتصل بأي خدمة أو بيانات حيّة. الاختبار
سببي ومنفصل، وليس اختبار Flutter أو التداول أو مجموعة الاختبار النهائي.

تحتاج Termux الحالي وPython و96 MiB فارغة على الأقل للبناء. تحقق من
`command -v clang` قبل البدء. إذا لم يكن مثبتًا، يمكنك تثبيته اختياريًا
من مستودع Termux الرسمي بـ`pkg install clang`. الاختبار نفسه لا ينزّل
أي شيء. اشحن الهاتف واتركه يبرد إذا ارتفعت حرارته. التشغيل الكامل قد
يطول على الهاتف؛ أوقفه بـCtrl+C عند الحاجة.

تحقق من **بصمة الأرشيف** التي وصلتك قبل الفك:

```sh
sha256sum ~/storage/downloads/TradeLab_Stage28_Private_Replay_Final.zip
```

إن طابقت، فكّه مرة واحدة في مجلد خاص جديد. اسمح بالوصول إلى التنزيلات
عبر `termux-setup-storage` عند الحاجة فقط:

```sh
umask 077
mkdir -m 700 ~/tl-private28
python -m zipfile -e ~/storage/downloads/TradeLab_Stage28_Private_Replay_Final.zip ~/tl-private28
cd ~/tl-private28/TradeLab_Stage28_Private_Replay
chmod 700 .
```

بدّل `MANIFEST_SHA256` في **الأمرين** بالبصمة الداخلية المرسلة منفصلة،
لا ببصمة الأرشيف. نفّذ الأول وانتظر `Receipt ready` قبل تنفيذ الثاني:

```sh
python -I -B termux_private_replay.py build --pin MANIFEST_SHA256 --work ~/tl-private28-work
python -I -B termux_private_replay.py seek --pin MANIFEST_SHA256 --work ~/tl-private28-work
```

- **build**: يبني 638 نقطة حالة سببية على كامل 11,481 شمعة، ضمن 64 MiB
  و24 ملفًا و8 MiB لكل ملف؛ يرفض أي حذف أو إخفاق ويبقي الفهرس في منزلك.
- **seek**: يعيد فتح الفهرس في عملية جديدة، ويبني ويستخدم مفكك C العادي
  بعد التحقق الإنتاجي المعتاد لمصادقة الأقسام. يتحقق من 4,170 حركة كاملة
  مقابل البصمات المستقلة. لا يستخدم مسار مشاركة المؤشرات المرجعية التجريبي.
- الفهرس والإيصالات المنشورة لا تُستبدل. أعد المحاولة في نفس المسار إذا
  ألغيت seek قبل الإيصال. إذا ألغي البناء بعد نشر الفهرس بالفعل فابدأ
  بمجلد عمل جديد بدل حذف نتيجة قد تكون صحيحة.

بعد النجاح، أرسل **الإيصالين فقط** في المحادثة الخاصة:

```sh
cp ~/tl-private28-work/build-receipt.json/build-receipt.json ~/storage/downloads/
cp ~/tl-private28-work/seek-receipt.json/seek-receipt.json ~/storage/downloads/
```

لا تتضمن الإيصالات أسعارًا أو معرّفات جهاز أو مفاتيح. لا تُرسل الفهرس أو
صور البيانات. لا يعني نجاح الهاتف تحقق Flutter أو سرعة مضمونة في الشارت.
