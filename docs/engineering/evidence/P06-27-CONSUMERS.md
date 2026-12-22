# P06-27 · Storage consumer coverage at b15edf79

The 22 original consumer files are not 22 independent stores. A file can use several keys. Shared queue data/secure_record_queue.dart holds no durable keys. The queue serializes cooperating UI callers in one isolate only.

T = exercised by a targeted host or Flutter test. S = simulated failed commit, not Android process death. R = reopen in memory with a fresh store or widget. A dash denotes missing or unconfirmed coverage. No row is device qualified. Columns follow the requested acceptance scenarios.

| Path under flutter_app/lib | I/O | Reopen | Read error | Invalid | Kill | Race | Preserve | Recover | Scope and remaining work |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `pine_runtime/pine_drawing_shelf.dart` | - | - | - | - | - | - | - | - | Check prior geometry and revealed anchors again after confirmation. Exercise races in chart UI. |
| `pine_runtime/pine_drawing_rail_favorites.dart` | T | - | - | T | - | - | T | T | Drawing rail rejects malformed existing preferences. Test reorder under platform failure. |
| `pine_runtime/pine_viewport_bookmark.dart` | T | - | - | T | - | T | T | T | Scoped viewport blocks mutation of damaged bytes, orders saves. |
| `screens/chart_screen.dart` | - | - | - | - | - | - | - | - | Split panel settings, alert book, layouts, replay checkpoints and drawing slots into separate scenarios. |
| `data/market_controller.dart` | - | - | T | - | - | - | T | - | Callback guard only. Cold return, duplicates and cleanup errors in synthetic suite. |
| `data/watchlist_controller.dart` | - | - | T | T | - | T | T | T | Watchlist restore, malformed and racing snapshots, retry. |
| `engineering_preview/preview34_quant_forward_screen.dart` | - | - | T | - | - | - | T | T | Forward receipt unavailable while read fails, retry. Exercise external updates. |
| `engineering_preview/preview34_chart_style_memory.dart` | T | - | - | T | - | - | T | T | Style restore and stale ownership. |
| `engineering_preview/preview34_indicator_studies.dart` | - | - | - | - | - | - | - | - | Per-study style retry path needs injected failure and remount. |
| `engineering_preview/preview34_study_frame.dart` | T | R | - | T | - | - | T | T | Study offsets per market and unsupported presets. Replay excluded. |
| `engineering_preview/preview34_indicator_library.dart` | T | - | T | T | - | T | T | - | Timeout, edits before initial read, unsupported IDs, mixed types and duplicates. |
| `engineering_preview/preview34_timeframe_favorites.dart` | T | R | - | T | - | T | T | T | Stale snapshot, late owner, scoped read and malformed data. |
| `engineering_preview/preview34_quant_risk_screen.dart` | - | - | T | - | - | - | T | T | Risk receipt blocked after failed read and explicit retry. |
| `engineering_preview/preview_ctrader_pending_return.dart` | - | - | - | - | - | - | - | - | Dedicated preview pending return. Do not infer coverage from MarketController. |
| `engineering_preview/preview34_quant_intent_screen.dart` | T | R | - | T | - | - | T | T | Intent corruption blocks only that slot, retry and agent timeline remount. |
| `engineering_preview/preview34_quant_scout_screen.dart` | - | - | - | - | - | - | - | - | Scout checks prior witness. Exercise concurrent saves. |
| `engineering_preview/preview34_chart_research.dart` | T | - | - | - | - | - | - | [English and Arabic research snapshots and secure history](https://github.com/775878805Osamaha/TradeLab/actions/runs/51060158814/job/157654092188), Replay isolation. Inject concurrent notes. |
| `engineering_preview/preview34_quant_report_store.dart` | T | R | - | T | S | T | T | T | Two Quant screens, write error and reload, chronology. |
| `engineering_preview/preview34_quant_native_report_store.dart` | - | - | - | - | - | - | - | - | Native receipt validation and bounded append. Inject conflicting reopen. |
| `engineering_preview/preview34_preferences.dart` | T | R | T | T | S | T | T | T | [API 33 channel](https://github.com/775878805Osamaha/TradeLab/actions/runs/51059478696) dark mode and English survived two process stops after save. Theme and locale checked before save. Simulated error before commit and delayed write. |
| `engineering_preview/preview34_public_history.dart` | T | R | - | T | - | T | T | T | Public history rejects corrupt data, preserves newer hint across late completion. |
| `engineering_preview/preview34_chart_interval_memory.dart` | T | - | - | T | - | T | T | T | Read-modify-write for two symbols and invalidated owner. |

[Latest 36 host, 4 study and 6 favorite cases](https://github.com/775878805Osamaha/TradeLab/actions/runs/51060158863/job/157654091475) · [35 host cases and four study cases](https://github.com/775878805Osamaha/TradeLab/actions/runs/51058593737/job/157648738791) · [Callback and cold return](https://github.com/775878805Osamaha/TradeLab/actions/runs/51053037743) · [Isolated Android scope](P06-27-ANDROID.md)

No row inherits Android interruption evidence from the separate Java probe. The separate Flutter proof directly exercised appearance and language. All other rows retain their own evidence boundaries. Actual EP38 upgrade, real keys, installed links and device behavior belong to post-install acceptance. Strategy files, SQLite, Binder archives and model/provider configuration outside these secure record consumers require separate tests.
