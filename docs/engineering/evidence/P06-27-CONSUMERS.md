# P06-27 · Android storage callers

Source inventory from the candidate profile audit, updated through 305cf1f8. Paths relative to flutter_app/lib. The table is a review queue. A source guard alone does not qualify a caller on Android.

| Consumer | Evidence or next exercise |
| --- | --- |
| `pine_runtime/pine_drawing_shelf.dart` | Inspect drawing shelf restore before replace |
| `pine_runtime/pine_drawing_rail_favorites.dart` | Exercise favorites reorder on failed restore |
| `pine_runtime/pine_viewport_bookmark.dart` | Exercise unavailable bookmark and later restore |
| `screens/chart_screen.dart` | Review alert and settings writes separately |
| `data/market_controller.dart` | Synthetic callback and cold return suite passed. Other controller storage outside scope |
| `data/watchlist_controller.dart` | Blocked reads and retries tested |
| `engineering_preview/preview34_quant_forward_screen.dart` | Failed read disables save until retry, tested |
| `engineering_preview/preview34_chart_style_memory.dart` | Read prior style before update, verify malformed data |
| `engineering_preview/preview34_indicator_studies.dart` | Read failure flag present, test remount |
| `engineering_preview/preview34_study_frame.dart` | [305cf1f8](https://github.com/775878805Osamaha/TradeLab/actions/runs/51054826984) four Flutter cases passed including invalid height and future preset preservation |
| `engineering_preview/preview34_indicator_library.dart` | Persistence gate present, inject restore failure |
| `engineering_preview/preview34_timeframe_favorites.dart` | Check delayed timeframe favorites |
| `engineering_preview/preview34_quant_risk_screen.dart` | Failed read disables save until retry, tested |
| `engineering_preview/preview_ctrader_pending_return.dart` | Separate pending namespace, confirm exact correlation on device |
| `engineering_preview/preview34_quant_intent_screen.dart` | Review intent restoration before saving |
| `engineering_preview/preview34_quant_scout_screen.dart` | Check unavailable state with retry |
| `engineering_preview/preview34_chart_research.dart` | Verify notes failure suppresses persistence |
| `engineering_preview/preview34_quant_report_store.dart` | Test unavailable archive recovery |
| `engineering_preview/preview34_quant_native_report_store.dart` | Review native report save and reopen |
| `engineering_preview/preview34_preferences.dart` | Default theme and language on decode failure, prevent subsequent overwrite |
| `engineering_preview/preview34_public_history.dart` | Review conditional bookmark removal after interrupted history request |
| `engineering_preview/preview34_chart_interval_memory.dart` | Read before write, test invalid interval |

[Flutter recovery suite](https://github.com/775878805Osamaha/TradeLab/actions/runs/51053487051) · [Synthetic callback suite](https://github.com/775878805Osamaha/TradeLab/actions/runs/51053037743) · [Isolated Keystore scope](P06-27-ANDROID.md)
