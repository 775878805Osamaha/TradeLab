# TradingView Android parity evidence matrix

## مراجعة 26 ديسمبر 2026 لمصدر EP40

تتناول [مصفوفة المقارنة العربية](docs/research/ep40-chart.md) 21 مطلبًا في 22 صفًا، مع فصل السعر عن الوقت. تشمل المراجعة السلوك والحسابات والمظهر والأداء. القبول الشامل يتطلب مرجعًا مقابلًا مطابقًا في الأصل والإطار والنطاق وإعدادات العرض وإصدار الهاتف. عدد الصفوف التي اجتازت جميع محاورها حتى الآن **0 من 22**. لا توجد نسبة مثبتة للتشابه البصري. يُقرأ الجدول الإنجليزي أدناه كمرجع تاريخي.

### مقارنة رقمية مستقلة عن اختبار اللمس

قارنت [أداة المقارنة](quant_lab/ep40_price_reference.py) مخرجات محرك Pine باستدعاءات مسماة في v5 وv6 مع سجل TradingView V2 المحفوظ في المشروع لرمز TVC:GOLD على الساعة. بصمة السجل `6a052a535dc4bf77d3687a10446e9572bdf523a3bc80e2fe728a2c290899da7f`. استُخدمت أول 5,334 شمعة حسب [سياسة المرجع الموجودة](flutter_app/test/chart_viewport_test.dart)، واستُبعد آخر صف. لا تُملأ فجوات إغلاق السوق. يختبر التشغيل نفسه صيغتين للمحرك المحلي مقابل سجل واحد ولا يثبت إصدار الصيغة التي ولّدت السجل.

| الحقل | قيم عددية لكل إصدار | قيم غائبة عند الطرفين | اختلافات قبل الإصلاح | اختلافات بعده |
|---|---:|---:|---:|---:|
| MACD | 5309 | 25 | 223 | 0 |
| Signal | 5301 | 33 | 228 | 0 |
| Histogram | 5301 | 33 | 213 | 0 |
| DI+ | 5320 | 14 | 0 | 0 |
| DI− | 5320 | 14 | 0 | 0 |
| ADX | 5307 | 27 | 0 | 0 |
| Supertrend | 5325 | — | 0 | 0 |
| اتجاه Supertrend | 5325 | — | 0 | 0 |

يبلغ الإجمالي 42,508 قيم عددية و146 موضعًا فارغًا لكل وضع تشغيل. الاستثناء المحدد مسبقًا هو أول تسع شموع من حقلي Supertrend أثناء تهيئة ATR. هامش الخطأ المطلق هو ‎1e−6‎ ودقة الاتجاه مطلقة. تبيّن أن أول فرق في MACD كان قيمة صفرية قبل توفر فترة التهيئة. بعد [تصحيح المحرك](https://github.com/775878805Osamaha/TradeLab/commit/d421a0acaeb510c7525edc2994c593c86e54e880) صار أول فرق بين المتوسطين عند الشمعة 26 وأول إشارة عند 34. لم يتغيّر حساب EMA المنفرد. يجب بدء الإعادة من البيانات الأصلية إذا كانت الحالة القديمة تحوي مُراكم MACD بالسلوك السابق.

للتحقق المحلي من البصمة والأرقام شغّل `python3 quant_lab/ep40_price_reference.py`. يشمل [اختبار الانحدار](quant_lab/test_ep40_macd_reference.py) التهيئة والاستعادة ورفض الحالة القديمة. لا يُستنتج من هذه العينة تطابق التغذيات الأخرى أو مخرجات الأوامر أو الخطوط والألوان أو زمن اللمس أو عائد AHV10.

### EMA وRSI وATR على التصدير الأقدم

استخدمت نفس الحقول والفترة المحددة مسبقًا في اختبار Flutter المرجعي لتصدير TVC:GOLD الساعي الأول. استبعدت آخر صف لاحتمال عدم إغلاقه، ومررت 998 شمعة إلى كل من وضعي Pine. سجلت الفروق في أول 300 شمعة دون احتسابها ضمن نافذة المقارنة المتفق عليها في الاختبار السابق. لا توجد بيانات تسمح بتأكيد حالة المؤشرات قبل بداية الملف. تحفظ [الأداة](quant_lab/ep40_price_reference.py) بصمة التصدير وتقرأ الأعمدة الثلاثة المعلومة فقط.

| سلسلة بطول 14 | مواضع الاختلاف في أول 300 | اختبارات من الشمعة 301 إلى 998 | أكبر فرق مطلق في النافذة | فروق تتجاوز 0.000001 |
|---|---:|---:|---:|---:|
| EMA | 106 | 698 | 5.10 × 10⁻¹¹ تقريبًا | 0 |
| RSI | 221 | 698 | 3.23 × 10⁻⁹ تقريبًا | 0 |
| ATR | 195 | 698 | 4.65 × 10⁻¹⁰ تقريبًا | 0 |

هذه أعداد كل إصدار على حدة. التطابق المتأخر لا يضمن إشارة تداول متطابقة في أول النافذة، ولا ينقل اعتمادًا من الذهب إلى BTCUSDT.

### منطقة القيمة داخل بروفايل الحجم

يحسب عرض النطاق الثابت في Footprint حدود VAH وVAL من كميات الصفقات الفردية بوحدات صحيحة، ويعرض الحصة التي تحققت عند اختيار 50 أو 68 أو 70 أو 80 أو 90 أو 100 في المئة. نتبع [قاعدة TradingView المعلنة](https://www.tradingview.com/support/solutions/43000502040-volume-profile-indicators-basic-concepts/) ببدء الحساب من صف نقطة التحكم، واختيار الأكبر من الجانبين ثم الأقرب عند التعادل ثم الأعلى، والتوقف قبل تجاوز الهدف. تبقى نقطة التحكم حتى إذا تجاوزت الهدف منفردة. تُعرض الحصة مقطوعة إلى منزلتين.

يستخدم التطبيق نطاقات سعرية ثابتة وحسمًا محليًا لتعادل نقطتي تحكم باختيار السعر الأدنى. تحديد جهة المنفذ من صفقات Binance يختلف عن تقدير الصعود والهبوط بشموع أصغر. يختبر المرجع الكثيف المحلي ترتيب الصفوف والفجوات فقط. تتطلب المطابقة عينة متطابقة في السوق والفترة وتوزيع الأسعار ووحدة الحجم مع تصدير مرجعي ولقطتين متزامنتين على الجهاز.

### السجل السابق

No estimated percentages. An implementation or synthetic result does not certify TradingView or Android parity. Compare the same vendor, symbol, timeframe, timezone/session, candle set, theme/density and input trace. Capture originals privately; record SHA-256 and comparison settings without publishing customer data.

| Surface | Visual | Functional | Gesture/motion | Numerical | Next acceptance evidence |
|---|---|---|---|---|---|
| Candles, axes, crosshair, symbol/timeframe picker | Partial desktop evidence only | Existing chart and selected tools | Bilingual scale controls with keyboard focus/zoom/reset under Flutter widget test; no matching device trace | Earlier matched chart crops are limited; new cTrader candles unavailable | Same-phone captures and paired traces; verify wick, body, timestamp, anchor and presentation |
| Watchlist, Markets, search, navigation, settings | Uncertified | Preview UI exists; verify each control | Uncertified | N/A | English/Arabic, LTR/RTL, dark/light and display density on Android |
| Drawing: lines, channels, Fibonacci, Gann, Elliott | Uncertified | Selected lines/channels/Fibonacci only; no Gann/Elliott parity | Uncertified | Reference outputs needed | Per-tool hit, drag, undo and endpoint comparison |
| Multiple charts and chart settings | Open | Not certified | Open | N/A | Documented chart layouts, linked cursor and per-pane settings |
| Volume Profile / Anchored VWAP | Open | No qualification | Open | Reference session and anchors missing | Identical volume source, bins and anchor; do not treat missing volume as zero |
| Pine editor and strategy tester | Uncertified | Tested preview workflow, not full compatibility | Uncertified | Current fixture coverage only | Identical inputs; compare each fill, close, plot and alert |
| Pine price sources and angle units | N/A | Local v5/v6 regression coverage | N/A | hlcc4, angle conversions and eight scalar math functions locally tested; domain behavior not qualified against TradingView | Compare original Pine logs; don't infer broader engine completeness |
| AHV10, Fractal, Forever and broker emulator | N/A | Earlier frozen local qualification only | N/A | No new reference run performed; Forever resource gate open | Original event/plot/trade comparison and phone eligibility at unchanged cap |
| Bar Replay / Deep Replay | Uncertified | Earlier Samsung synthetic worker restoration; no new phone test | Uncertified | Original 4170/4170 & 638 anchors from prior Termux scope; p99 threshold open | Android app traces plus exact original transitions and no future data |
| cTrader history | N/A | Owner-bound journal, bounded quote read, backoff and cross-process revocation fence tested with synthetic peer; no production durable host | N/A | No real market dataset collected in this phase | Dedicated persistent host, new read-only grant, symbol/timing source checks |
| Display, touch and indexed p99 | Uncertified | N/A | No new presented FPS or touch-to-present measurements | Not an engine throughput result | Android presentation trace, CPU/PSS and ARM64 indexed p99 <500 ms |

TradeLab uses Flutter as its UI framework. Visual, functional, motion and numerical checks remain separate; do not publish a parity/release claim until all four have matching evidence.

### Master continuation: targeted regressions
- Flutter historical calendar: choosing the current trading day with a stored time beyond the latest closed candle clamps to the latest admitted candle instead of midnight; widget coverage also preserves the 2017/archive-origin and closed-only behavior. Functional Linux Flutter evidence only.
- Pine momentum: `ta.mom` and `ta.roc` exercise v5/v6, historical offsets, initial `na` and zero denominator locally. No new independent TradingView numerical run.
- Deep Backtesting: cancellation now deterministically closes retained page and row iterators and publishes no partial equity; the 2025 Linux receipt was reviewed, not rerun. Not Android performance evidence.
- cTrader owner quote streaming: reconnect and revocation were tested with synthetic peers; gaps remain flagged unverified and there is no new production quote or durable volume evidence.

### Android Deep Backtesting transport: next functional evidence
Strategy Tester now receives non-final processed-row acknowledgements from the actual Dart FFI / C job / CPython path, at a bounded cadence. These are not saved checkpoints and do not extend the authenticated work budget. The embedded transport is not the independent Binder/JNI full-Replay service. No APK or Samsung timing was produced for this change. Device testing must validate the packaged native bridge, mounted and authenticated historical archive, responsiveness, cancellation and unchanged total cap. The 2025 receipt is a Linux baseline only; over-100,000 operation remains blocked by the existing cumulative allowance.

### Stage 36: installed baseline and evidence boundaries

| Surface | Visual | Functional | Gesture / motion | Numerical | Android performance |
|---|---|---|---|---|---|
| Preview 35 (0.55.0, build 4) | Owner rejected visual acceptance; no matched frame or pixel-diff certification | Owner reported installation and testing on Samsung Android 13 ARM64; this does not certify each screen or workflow | No matched Android gesture trace | No new identical-input TradingView comparison | No Presented FPS or touch-to-present measurements |
| Symbol picker changes | No pixel-parity claim | Added widget regressions for provider-backed index filtering, graceful failures and stale catalog responses | No new Android trace | Not applicable | Not measured |
| Read-only cTrader | UI is not evidence of authorization | Signed-host preparation requires the registered origin, exact public certificate, App Links metadata and live read-only readiness; no owner data session attempted | Not measured | No broker candles or ticks obtained | Not measured |
| Pine numeric arrays | Not applicable | Added five namespace/method reductions and v5/v6 local execution coverage | Not applicable | Local fixtures only; no independent TradingView verification | Not measured |

Preview 35 remains the installed comparison baseline. Stage 36 source does not produce or approve a new APK. The registered broker preview uses a different package and certificate than Preview 35; supplying the Dart origin to the old package cannot qualify it. Private durable hosting, Production authorization, real broker data and Samsung acceptance remain separate gates.

### Stage 36.2: independent qualification obligations

| Surface | Visual | Functional | Motion | Numerical | Android performance |
|---|---|---|---|---|---|
| Watchlist filters | No matched capture | Content-sized controls | Device traces missing | N/A | Not measured |
| Settings header | No matched capture | Header and actions persist during scroll | Device traces missing | N/A | Not measured |
| Shared compact panels | No matched capture | Pinned title/close; body scroll regression | Device traces missing | N/A | Not measured |
| Fixed-scale chart updates | No matched capture | New OHLCV/time frame invalidates cached pixels | No gesture parity claim | No new TradingView comparison | Not measured |
| cTrader symbol catalog | No matched capture | Account-scoped provider IDs with retired-session fencing; production off | N/A | No live broker data acquired | Not measured |
| Pine lower-timeframe reads | N/A | Scalar field extraction and future-offset rejection | N/A | Sparse archive closed-prefix comparison; external reference not captured | Not measured |
| Pine Editor / Strategy Tester / Replay / remaining drawing and indicator tools | Not qualified | No completeness claim | Not qualified | Not qualified | Not measured |

### Stage 36.3
- Strategy Tester: ledger chronological sorting and stable row details; a widget regression covers ordering and clearing stale expansion. Android visual and gesture parity remain unqualified.
- Indicator legend: each series uses its painter's color and distinct label; a narrow-layout test was added. No claim about TradingView chart pixels or indicator numerical equivalence.
- Pine matrix reshape and submatrix: local runtime and collection tests, without independent provider/Android qualification.
- Deep Replay: malformed page size rejects before disk reads and streamed iterators close on rejected outcomes. Prior limits, 638 anchors and 4170 transition reference remain unchanged; no new Samsung benchmark.

### Existing-infrastructure follow-up
- Close-only cTrader recovery and Pine diagnostics are functional candidates. WebSocket/HTTP recovery was exercised with controlled market fixtures on localhost, not on Vercel or Samsung. No new parity evidence on Android.

### Stage 36.4 follow-up
- Chart action sheet: separate localized display/data and analysis/replay sections; narrow RTL/LTR regressions. No original Android visual or gesture acceptance.
- Flutter owner quote socket: proof candidate with pinned endpoint, a separate opaque read capability, bounded reconnect and lifecycle cleanup. It is not mounted to a Production chart; credential issuance and local broker persistence remain unverified.
- Deep Replay: local SQLite close/reopen and exclusive-cursor witness, invalid/truncated page rejection and bounded cancellation. No new original-strategy or Samsung p99 result.
- Vercel: isolated Preview transport probe, designed to emit transport receipts only and never query cTrader or expose market quotes. Production enablement is not inferred from a deployment, transport receipt or local CI.

### Stage 36.5
- cTrader: local owner-ticket broker and WebSocket/HTTP integration, rejecting retired and wrong-context capabilities. No live DEMO market data, protected owner callback qualification or activation yet.
- Chart: foreground-only read quote summary candidate, separate from OHLCV and Pine. No Android visual, gesture or performance measurements.
- Strategy Tester: independent strategy switcher and regression; not matched against Android TradingView captures.
- cTrader local history: fixed-frame SQLite page/cursor persistence and conflict rollback witnessed locally; not used as sealed authority by Deep Replay/Backtesting.
- Pine: Bollinger bandwidth and mean absolute deviation tested against arithmetic fixtures, not a broad numerical parity claim.

### Stage 36.6: evidence boundaries
- Durable owner access: Redis-backed binding and app credential operations added and exercised with an offline Redis command double across isolated runtime objects; production callback admission and authorized Redis cross-deployment testing remain open.
- cTrader foreground quote UI: bounded automatic ticket renewal and previous connection retirement. New widget regression; not verified on Samsung.
- Symbol picker: account catalog loading/failure and count, with local search preserved; no matched TradingView Android screenshots.
- History: broker gap declarations checked before commit and account-scoped absent intervals remain queryable after SQLite restart. Not a qualified daily/weekly/monthly calendar, sealed Replay authority or Android persistence.
- Pine: realized break-even trade count uses existing broker ledger; local v5/v6 event classification tests only.

### Continuous engineering follow-up
- Owner callback handoff code: encrypted, short-lived and proof-bound; wrong proof cannot consume a handoff and successful consumption is atomic. Offline integration suite only; no new Production callback, owner grant or broker quotes.
- Account-scoped cTrader history: bounded exclusive reads over closed SQLite pages, verified locally across restart. Not yet wired as Android Replay or Backtesting authority.
- Symbol search: provider catalog overlap deduplicated without removing separately sourced symbols. Widget regression; visual, motion and Samsung performance not certified.

### Owner data handoff, live crosshair, and strategy profit metrics

- The disabled-by-default owner data browser composition binds the invited DEMO account, browser OAuth state and native app proof. Its callback can return only the pinned App Link with an opaque ticket fragment; redemption is non-cacheable, checks active authority, and consumes the matching proof once. End-to-end local command-double testing is not protected Vercel or real Redis qualification. Neither production routing nor Android app acceptance was activated.
- Chart crosshair now retains a verified inspected candle across an overlapping live close or historical prepend; suspect overlap, gaps and unauthenticated Replay do not inherit cursor state. Fourteen local Flutter tests passed; new motion is not qualified on Android.
- Pine v5/v6 strategy profit and return percentages use the same fee-aware lot ledger with signed position semantics. Thirty-two local broker tests include partial closes and disk-backed Replay restore. No independent TradingView native capture was compared.

### Verified Replay continuity and touch ownership

- Deep Replay retains the last verified strictly older frame on a failed or canceled forward seek. Retry addresses the failed request; step/play use the confirmed cursor and cannot silently skip the failed slot. Rewinds still hide later candles during I/O, and a canceled response cannot replace the verified position. Local Flutter widget evidence only.
- The chart treats a brief second contact as multi-touch even before the gesture recognizer crosses touch slop, suppressing false single-finger inertia while keeping drag. Price/time ruler verification uses the initial contact anchor. The gesture and live-close Flutter suites passed 17/17 on Linux. No Samsung touch, FPS or TradingView parity claim.
