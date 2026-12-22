# P06-27 · Storage consumer coverage · incremental evidence through b80486f9

The 22 original consumer files are not 22 independent stores. A file can use several keys. Shared queue data/secure_record_queue.dart holds no durable keys. The queue serializes cooperating UI callers in one isolate only.

T = exercised by a targeted host or Flutter test. S = simulated failed commit, not Android process death. R = reopen in memory with a fresh store or widget. A dash denotes missing or unconfirmed coverage. No row is Samsung qualified. E marks process restart on the isolated Android host. S marks injected write failure. Race includes changed ownership and externally interleaved updates. Columns follow the requested acceptance scenarios.

| Path under flutter_app/lib | I/O | Reopen | Read error | Invalid | Kill | Race | Preserve | Recover | Stale owner | Migration | Evidence and remaining work |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `pine_runtime/pine_drawing_shelf.dart` | T | R | T | T | S | T | T | T | T | - | Remount EN/AR, changed bytes at both confirmations, interrupted save and anchor scope. |
| `pine_runtime/pine_drawing_rail_favorites.dart` | T | - | - | T | - | - | T | T | - | - | Malformed preferences and reorder retry. |
| `pine_runtime/pine_viewport_bookmark.dart` | T | - | - | T | - | T | T | T | T | - | Invalid prior bookmark and ordered updates. |
| `screens/chart_screen.dart` | T | R | T | T | - | T | T | T | T | - | Template and checkpoint conflicts guarded. |
| `data/market_controller.dart` | - | - | T | - | - | - | T | - | - | - | Cold callback faults covered separately from active preview broker. |
| `data/watchlist_controller.dart` | T | R | T | T | S | T | T | T | T | - | Current writers serialize per key. Stale or malformed snapshots and interrupted commits require reload. |
| `engineering_preview/preview34_quant_forward_screen.dart` | T | R | T | T | S | T | T | T | T | - | Initial read, malformed receipt, interrupted write, external replacement, owner change and reload. |
| `engineering_preview/preview34_chart_style_memory.dart` | T | - | - | T | - | - | T | T | T | - | Style restore and stale owner. |
| `engineering_preview/preview34_indicator_studies.dart` | T | R | T | T | S | T | T | T | T | T | Ink faults, malformed fields, remount, v1 inheritance and Replay isolation. |
| `engineering_preview/preview34_study_frame.dart` | T | R | - | T | - | - | T | T | - | - | Preset, offset, remount and Replay exclusion. |
| `engineering_preview/preview34_indicator_library.dart` | T | - | T | T | - | T | T | - | - | - | Timeout, edit before initial read, unsupported, mixed and duplicate IDs. |
| `engineering_preview/preview34_timeframe_favorites.dart` | T | R | - | T | - | T | T | T | T | - | Late owner, scoped read and malformed data. |
| `engineering_preview/preview34_quant_risk_screen.dart` | T | R | T | T | S | T | T | T | T | - | Initial read, malformed receipt, interrupted write, external replacement, owner change and reload. |
| `engineering_preview/preview_ctrader_pending_return.dart` | T | R | T | T | S | T | T | T | T | - | 18 cold return cases including blocked launch, stale owner and recoverable proof. |
| `engineering_preview/preview34_quant_intent_screen.dart` | T | R | - | T | - | - | T | T | - | - | Damaged slot isolation, retry and timeline remount. |
| `engineering_preview/preview34_quant_scout_screen.dart` | T | R | T | T | S | T | T | T | T | - | Bilingual reopen, malformed slot, failed save and changed witness. |
| `engineering_preview/preview34_chart_research.dart` | T | R | T | T | S | T | T | T | T | - | Read outage, invalid or oversized history, race, failed save, retry and remount. |
| `engineering_preview/preview34_quant_report_store.dart` | T | R | T | T | S | T | T | T | T | - | Two concurrent screens, chronology, initial read outage, interrupted write and reload. |
| `engineering_preview/preview34_quant_native_report_store.dart` | T | R | T | T | S | T | T | T | - | T | Signed fixture, migration, concurrent append, corruption, preserved archive and reopen. |
| `engineering_preview/preview34_preferences.dart` | T | R | T | T | E | T | T | T | - | - | Isolated app reopened dark and English values after an interrupted synthetic sibling write. |
| `engineering_preview/preview34_public_history.dart` | T | R | - | T | - | T | T | T | T | - | Corrupt input and delayed hint. |
| `engineering_preview/preview34_chart_interval_memory.dart` | T | - | - | T | - | T | T | T | T | - | Two symbols and invalidated owner. |

[Latest 36 host, 4 study and 6 favorite cases](https://github.com/775878805Osamaha/TradeLab/actions/runs/51060158863/job/157654091475) · [35 host cases and four study cases](https://github.com/775878805Osamaha/TradeLab/actions/runs/51058593737/job/157648738791) · [Callback and cold return](https://github.com/775878805Osamaha/TradeLab/actions/runs/51053037743) · [Isolated Android scope](P06-27-ANDROID.md)

No row inherits Android interruption evidence from the separate Java probe. The separate Flutter proof directly exercised appearance and language. All other rows retain their own evidence boundaries. Actual EP38 upgrade, real keys, installed links and device behavior belong to post-install acceptance. Strategy files, SQLite, Binder archives and model/provider configuration outside these secure record consumers require separate tests.

[Chart, native interruption and callback](https://github.com/775878805Osamaha/TradeLab/actions/runs/51063865490/job/157666834529) · [Indicator and drawing UI](https://github.com/775878805Osamaha/TradeLab/actions/runs/51066359408/job/157675366274) · [Flutter precommit stop](https://github.com/775878805Osamaha/TradeLab/actions/runs/51064953429/job/157670519480). Race includes injected external changes. It does not certify multi-process atomicity.

[Scout and signed native reports](https://github.com/775878805Osamaha/TradeLab/actions/runs/51066777256/job/157676804957) · Three Scout and seven native tests passed. Two optional rendering tests skipped on this run.

Stale owner requires a changed record or owner challenge. Migration means a legacy read path exercised directly, not a real EP38 installation. Dashes include unconfirmed and potentially inapplicable transitions. R, S and injected races are not platform acceptance. Record timing-specific unknowns separately from post-install Samsung checks.

## Private preview acceptance · b80486f9cf147aefc411a05a4ff90e6ac213d627

All active rows use the guarded flutter_secure_storage default backend. Type describes the record itself. The two legacy owners remain in the audit for traceability. The static main_preview34.dart import walk excludes screens/chart_screen.dart. MarketController is referenced as a type by a paper service, with no constructor call in this entrypoint. The active cTrader path uses preview_ctrader_pending_return.dart. The watchlist and chart research use distinct scopes.

[13 focused cases](https://github.com/775878805Osamaha/TradeLab/actions/runs/51074020306) · [Watchlist, report and regression](https://github.com/775878805Osamaha/TradeLab/actions/runs/51075924009) · [Physical file interruption on emulator](https://github.com/775878805Osamaha/TradeLab/actions/runs/51073640942/job/157700356659).

| Consumer | Purpose | Record | Risk | Required behavior | Remaining scope | Result |
| --- | --- | --- | --- | --- | --- | --- |
| `pine_runtime/pine_drawing_shelf.dart` | Drawing shelf | Scoped geometry JSON | High | Reject unconfirmed overwrites and unrevealed anchors. Restore exact geometry after retry. | Separate device gesture checks after install. | PASS WITHIN SCOPE |
| `pine_runtime/pine_drawing_rail_favorites.dart` | Drawing rail | Ordered tool IDs | Low | Reject malformed choices, allow valid subsequent edit. | Concurrent reorder under storage outage. | NONCRITICAL GAP |
| `pine_runtime/pine_viewport_bookmark.dart` | Chart viewport | Scoped bookmark | Low | Keep invalid bytes and order commits by scope. | Offline remount. | NONCRITICAL GAP |
| `screens/chart_screen.dart` | Legacy chart layouts and replay slots | Multiple local records | Legacy | Guard malformed or changed layout and checkpoint. | Panel and alert keys outside current shell. | OUTSIDE ENTRYPOINT |
| `data/market_controller.dart` | Legacy broker login | Token and pending OAuth proof | Legacy | No connection through this controller from Preview34 shell. | Independent legacy callback concurrency review before activating that entrypoint. | OUTSIDE ENTRYPOINT |
| `data/watchlist_controller.dart` | Watchlist | Versioned collections JSON | High | Refuse partial decode, stale and unconfirmed writes. Reload before saving again. | Device navigation after install. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_quant_forward_screen.dart` | Forward Testing | Experiment-bound receipt | High | Preserve invalid and newer bytes. No save on read failure. Reload matching receipt. | External device testing after install. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_chart_style_memory.dart` | Chart style | Per-symbol preference | Low | Guard malformed values and retired owner. | Platform fault during rapid market switch. | NONCRITICAL GAP |
| `engineering_preview/preview34_indicator_studies.dart` | Indicator pane | Scoped ink map with legacy fallback | Medium | Validate entire map, prevent stale replacement, inherit v1 without touching Replay. | Legacy edit simultaneous with scoped save on separate process. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_study_frame.dart` | Study panel | Preset and offset | Low | Reject unsupported preset, preserve per-market isolation. | Concurrent offset changes on outage. | NONCRITICAL GAP |
| `engineering_preview/preview34_indicator_library.dart` | Indicator library | Favorite indicator IDs | Low | Reject incomplete or duplicate choices. | Remount after platform outage. | NONCRITICAL GAP |
| `engineering_preview/preview34_timeframe_favorites.dart` | Timeframe selector | Ordered favorites | Low | Reject corrupt scope and stale updates. | Interrupted reorder. | NONCRITICAL GAP |
| `engineering_preview/preview34_quant_risk_screen.dart` | Risk Control | Backtest-bound risk receipt | High | Preserve prior witness on invalid storage, late replies or interruption. Retain veto. | Live device timing after install. | PASS WITHIN SCOPE |
| `engineering_preview/preview_ctrader_pending_return.dart` | Preview cTrader authorization | Single-use pending proof | High | Do not launch after failed persistence or consume stale proof. Preserve valid cold return. | Actual registered link and owner-confirmed login after install. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_quant_intent_screen.dart` | Quant experiment | Intent and agent timeline slots | High | Require valid prior load for each slot and keep damaged slots intact. Show the correct timeline on remount. | Cross-slot simultaneous import stress. No automatic merge. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_quant_scout_screen.dart` | Market Scout | Bound research receipt | Medium | Reject competing write, retry and reopen for the same experiment. | Post-install navigation. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_chart_research.dart` | Chart research | 20-answer history per market | High | No partial replacement of oversized, invalid, offline or changed history. Explicit reload must restore prior entries. | Device keyboard and restart behavior after install. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_quant_report_store.dart` | Quant pins | Eight bounded summaries | Medium | Do not publish uncertain state. Protect prior data on failed read or save. | Device remount after install. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_quant_native_report_store.dart` | Strategy Tester reports | Signed worker receipt archive | High | Migrate one record, serialize four appends and preserve previous report on error. | Verify actual Binder timing on device after install. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_preferences.dart` | Theme and language | Versioned preference JSON | High | Reopen retained theme and locale after a process dies during actual XML persistence. Preserve alias identity. | EP38 on Samsung after install. | PASS WITHIN SCOPE |
| `engineering_preview/preview34_public_history.dart` | Public history | History hint record | Low | Keep newer hints and refuse corruption. | Read outage during history refresh. | NONCRITICAL GAP |
| `engineering_preview/preview34_chart_interval_memory.dart` | Chart interval | Per-symbol interval map | Low | Merge two symbols without a retired owner replacing a newer choice. | Remount after platform read failure. | NONCRITICAL GAP |

The shared Android test used a synthetic 1 MiB sibling value in the same XML, not 22 interrupted screen workflows. The stop is evidence for the common write mechanism. Consumer-specific failed writes and stale snapshots are tested separately. Unknown migrations are not assumed. No schema change for this release. Low risk gaps are recoverable presentation settings. No phone, power loss, filesystem damage, multi-process lock or actual EP38 migration is claimed.
