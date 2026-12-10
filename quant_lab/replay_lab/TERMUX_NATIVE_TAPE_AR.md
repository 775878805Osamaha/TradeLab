# اختبار مفكك Replay التجريبي على Android ARM64

هذه الحزمة **اختبار اصطناعي منفصل**؛ لا تستخدم ملفات R2 الخاصة ولا تستبدلها.
لا تتصل بالتداول أو GitHub أو TradingView، ولا تستخدم ADB ولا تحتاج Root
ولا تبني APK أو تعدّل تطبيق TradeLab. مفكك C لا يُعتمد في التطبيق بهذا الاختبار. تتحقق الحزمة أيضًا من مسار
`decode_graph_tape` الاختياري على رسم بياني يحفظ المراجع المشتركة والحلقات.

1. احتفظ بالحزمة في التنزيلات. افتح نفس **Termux الرسمي** المثبت مسبقًا
   والذي شغّل اختبارات R2. إذا لم يتعرف على مجلد التنزيلات، نفّذ
   `termux-setup-storage` واسمح بالوصول عند ظهور الطلب. لا ترسل لقطة الشاشة.
2. افحص بصمة الأرشيف قبل الفك. استبدل `ARCHIVE.zip` باسم الملف الحقيقي
   وطابق هاش SHA-256 مع البصمة المرسلة بشكل مستقل. **توقف إذا اختلفت.**

```sh
sha256sum ~/storage/downloads/ARCHIVE.zip
```

3. تأكد من توفر `clang`: نفّذ `command -v clang`. إذا لم يكن مثبتًا،
   يمكنك تثبيته اختياريًا من مستودع Termux الرسمي بأمر `pkg install clang`.
   هذا هو الجزء الوحيد الذي قد يحتاج تنزيلًا. لا تتجاوز أي رفض من Android،
   ولا تغيّر إعدادات التطبيق أو صلاحيات الجهاز. يحتاج المشغّل إلى 64 MiB
   خالية في منزل Termux بعد توفر Python وclang.
4. استخرج الحزمة إلى مجلد جديد داخل منزل Termux، لا إلى التنزيلات. استخدم
   بصمة **manifest** المرسلة منفصلة بدل `MANIFEST_SHA256`:

```sh
umask 077
mkdir -m 700 ~/tl-tape-27-deck ~/tl-tape-27-work
python -m zipfile -e ~/storage/downloads/ARCHIVE.zip ~/tl-tape-27-deck
cd ~/tl-tape-27-deck/TradeLab_Termux_Native_Tape
chmod 700 .
python -I -B termux_native_tape.py --deck "$PWD" \
  --manifest-sha256 MANIFEST_SHA256 --work ~/tl-tape-27-work
```

5. إذا أظهر الاختبار نجاحًا، أرسل **فقط**
   `~/tl-tape-27-work/native-tape-android-receipt.json/native-tape-android-receipt.json`.
   يمكنك نسخه للتنزيلات بعد النجاح:
```sh
cp ~/tl-tape-27-work/native-tape-android-receipt.json/native-tape-android-receipt.json ~/storage/downloads/
```

لا يضم الإيصال رمز اقتران أو مفتاح التخزين المؤقت أو أي بيانات سوق، ويُنشأ
فقط بعد نجاح الاستعادة والمقارنة ورفض التوقيع التالف. يتطلب التشغيل من جديد
مجلد عمل جديدًا. يمكن إلغاء الاختبار بـ Ctrl+C. إذا فُقد ملف نتيجة أو ظهر
رفض من Termux/Android، أرسل نص الخطأ فقط بعد حذف أي مسار شخصي.

يوثق الإيصال اختبارات مفكك الشريط داخل متجر Replay المصادق عليه على الجهاز
المختار. لا يثبت استعادة AHV10 الكامل أو p99 للانتقالات أو 16 KiB على
جهاز 4 KiB أو عزل Flutter. لا تقارن زمن دفعات هذا الاختبار بزمن انتقال السوق.
