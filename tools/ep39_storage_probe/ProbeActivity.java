package com.tradelab.storageprobe.ep39;

import android.app.Activity;
import android.os.*;
import android.view.*;
import android.widget.*;
import com.it_nomads.fluttersecurestorage.ciphers.DefaultStore;
import java.io.*;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicBoolean;

public final class ProbeActivity extends Activity {
  private static final AtomicBoolean busy = new AtomicBoolean();
  private static volatile boolean seededHere;
  private TextView status;
  private Button begin;
  private boolean arabic;
  private String t(String ar, String en) { return arabic ? ar : en; }

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    arabic = Locale.getDefault().getLanguage().equals("ar");
    getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
    ScrollView scroll = new ScrollView(this);
    LinearLayout pane = new LinearLayout(this);
    pane.setOrientation(LinearLayout.VERTICAL);
    int pd = Math.round(24 * getResources().getDisplayMetrics().density);
    pane.setPadding(pd, 2*pd, pd, pd);
    TextView title = new TextView(this);
    title.setText(t("اختبار تخزين مستقل", "Isolated storage test"));
    title.setTextSize(24);
    pane.addView(title);
    status = new TextView(this);
    status.setTextSize(17);
    status.setPadding(0, pd, 0, pd);
    status.setText(t("بيانات تجريبية فقط. لا اتصال بالشبكة ولا وصول إلى TradeLab.",
                     "Synthetic data only. No network or access to TradeLab."));
    pane.addView(status);
    begin = new Button(this);
    begin.setText(t("تشغيل الفحص", "Run checks"));
    begin.setOnClickListener(v -> execute());
    pane.addView(begin);
    scroll.addView(pane);
    setContentView(scroll);
    execute();
  }

  private byte[] load(String name) throws IOException {
    try (InputStream in = getAssets().open(name); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
      byte[] buffer = new byte[16384];
      int n;
      while ((n=in.read(buffer)) != -1) out.write(buffer,0,n);
      return out.toByteArray();
    }
  }

  private void execute() {
    if (!busy.compareAndSet(false,true)) return;
    if (seededHere) {
      busy.set(false);
      status.setText(t("أوقف تطبيق الاختبار إجباريًا ثم افتحه من جديد.", "Force-stop the test app and reopen it."));
      return;
    }
    begin.setEnabled(false);
    status.setText(t("جارٍ التحقق…", "Checking…"));
    new Thread(() -> {
      String result;
      try {
        Probe.check(Build.VERSION.SDK_INT == 33 && ("arm64-v8a".equals(Build.SUPPORTED_ABIS[0]) || "x86_64".equals(Build.SUPPORTED_ABIS[0])));
        File dir = new File(getNoBackupFilesDir(),"keysets");
        boolean fresh = dir.mkdir();
        Probe.check(dir.isDirectory());
        Probe p = new Probe(dir, load("old.dex"),load("next.dex"));
        p.checkTink();
        if (fresh) {
          seededHere = true;
          p.seed();
        }
        DefaultStore.exercise(getApplicationContext(),fresh);
        lab.guarded.AndroidCaller.verify(getApplicationContext(),fresh);
        lab.guarded.AndroidCaller.newInstall(getApplicationContext(),fresh);
        boolean pending = new File(dir, "pending.bin").exists();
        boolean committed = new File(dir, "verified.bin").exists();
        Probe.check(fresh ? !pending && !committed : pending != committed);
        p.reopen(fresh);
        String phase = fresh ? "STAGED" : pending ? "RECOVERED" : "RESTARTED";
        android.util.Log.i("TLProbe", "PASS " + phase + " pid=" + android.os.Process.myPid()
            + " abi=" + Build.SUPPORTED_ABIS[0] + " AndroidKeyStore AES RSA Tink AAD tamper unwrap");
        if (fresh) {
          // Keep the migration worker suspended before commit until the host force-stops it.
          new java.util.concurrent.CountDownLatch(1).await();
        }
        result = fresh
            ? t("تم تجهيز البيانات التجريبية. أوقف تطبيق الاختبار إجباريًا ثم افتحه وأعد تشغيل الفحص لاختبار الاستعادة.",
                "Fixture ready. Force-stop this test app, reopen it and run again to check recovery.")
            : t("تمت قراءة البيانات الأصلية والتحقق من المفاتيح والتشفير. لا يثبت هذا ترقية EP38.",
                "Fixture read, key continuity and encryption checks passed. EP38 upgrade remains untested.");
      } catch (Throwable error) {
        android.util.Log.e("TLProbe", "FAIL " + error.getClass().getName());
        for (StackTraceElement e : error.getStackTrace())
          if (e.getClassName().startsWith("com.")) android.util.Log.e("TLProbe", e.toString());
        result = t("توقف الفحص. لا تمسح البيانات ولا تستبدل المفاتيح. ",
                   "Stopped. Preserve storage and keys. ")+error.getClass().getSimpleName();
      } finally { busy.set(false); }
      String message = result;
      runOnUiThread(() -> {
        if (!isDestroyed()) {
          status.setText(message);
          begin.setEnabled(true);
        }
      });
    }).start();
  }
}
