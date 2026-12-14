# Standalone TradeLab Integrated Preview cTrader gateway

Not mounted in the production API and not deployed by existing Vercel settings.
The separate process defaults to loopback and OAuth disabled. There are no
order, trade, refresh, WebSocket push or legacy-scheme endpoints.

Run offline tests from the gateway directory:

    node --test preview-ctrader-host/host.test.mjs test/ctrader-preview-oauth.test.mjs

Activation is separate from development and review. Before enabling:

- Verify ownership and TLS for a dedicated production-distinct HTTPS
  origin, dedicated hosting and rate limiting without callback, token, or
  credential logging. No shared production route or secret.
- Verify the OAuth client ID and server-only secret against the existing
  Spotware application TradeLab Osamah (portal ID 46509) and the registered
  callback https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/callback.
  The portal application ID is not a substitute for the OAuth client ID. Use an approved staging
  test to confirm the provider returns unchanged OAuth state and explicitly
  confirms SCOPE_VIEW (enum 0) in its account-list response. Missing scope,
  missing state and trading scope deliberately fail; do not guess.
- Obtain and independently verify the stable APK signer and Android 13 verified
  App Link for com.tradelab.integratedpreview.ctrader, exact path
  /tradelab-preview34/ctrader-return. Verify old and new packages side-by-side.
- Provide an independently approved durable, dedicated, cross-instance claim
  store without eviction of live claim keys. Redis SET NX PX is atomic; it
  stores digests for flow, handoff, and OAuth code claims only. An OAuth
  code is reserved before exchange across all valid browser flows, including
  when the provider outcome is unknown. Keep the claim store and the encryption
  salt stable and shared across instances of this isolated gateway only. Simulated tests do not attest live persistence.
  Do not provision or purchase a provider without approval; an independently
  audited claim implementation may be injected instead.

Server configuration is set exclusively in the independent runtime. The
start.mjs file lists the PREVIEW_CTRADER_ variables. ENABLE, ORIGIN_VERIFIED,
SIGNER_VERIFIED and PROVIDER_VERIFIED are explicit operator assertions after
review, not automatic verification. CLIENT_SECRET and ENCRYPTION_SALT never
belong in an APK, repo, CI output, or browser. Activation remains off.

Only scoped accounts, symbols, and bounded candles are available. Older
pages require page=older, count at most 128, and broker queryMode=count_back;
the host forwards the exact requested time cutoff and verifies page metadata.
No synthetic candles or credential rotation headers are generated.

Primary references:
[cTrader account authentication](https://help.ctrader.com/open-api/account-authentication/),
[Open API account list](https://help.ctrader.com/open-api/messages/#protooagetaccountlistbyaccesstokenres),
[Android verified App Links](https://developer.android.com/training/app-links/verify-applinks),
[Upstash REST API](https://upstash.com/docs/redis/features/restapi).

## تحقق المعاينة المنشورة

نُشرت [بوابة اختبار منفصلة](https://tradelab-ctrader-preview-ro.vercel.app/auth/ctrader/preview34/readiness) لحالة الجاهزية فقط. مدخل Vercel في `vercel/readonly.mjs` يبني المضيف بوضع `enabled:false` دائمًا: لا يحوي بيانات اعتماد ولا يتيح الرمز أو الحساب أو الشموع. يرفع حزمة مستقلة مع غلاف `api/readonly.mjs` و`preview-ctrader-host/vercel/readonly.mjs` و`preview-ctrader-host/host.mjs` و`ctrader-preview-oauth.mjs` و`session.mjs` و`vercel.json`، دون تثبيت التطبيق الإنتاجي. رابط النطاق الحالي يخدم التحقق العام فقط؛ نجاح نشر الشهادة لا يعني أن Android فتح الرابط، ولا أن OAuth أصبح متاحًا.

الخطوة التي تتطلب المالك: من تطبيق **TradeLab Osamah (46509)** في [بوابة cTrader](https://openapi.ctrader.com/apps)، احفظ قيمتي OAuth في مشروع Vercel **tradelab-ctrader-preview-ro** فقط، في **Settings → Environment Variables**، بيئة **Production** ونوع **Secret**، باسم `PREVIEW_CTRADER_CLIENT_ID` و`PREVIEW_CTRADER_CLIENT_SECRET`. لا تستخدم متغيرات مشتركة مع البوابة القديمة ولا ترسل القيم في المحادثة. أبقِ التفويض مغلقًا حتى إثبات صلاحيات المزود، مخزن الحالات الدائم، وعمل Android App Links.
