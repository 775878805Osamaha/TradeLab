# Pine editor navigation in compact view

Find now keeps the Replace field collapsed in the compact keyboard layout.
The disclosure reveals the same replacement controls without changing search
text or the source buffer. Full-height Find and Replace remains unchanged.

The toolbar's **#** action (Ctrl/Cmd+G also works) opens **Go to line**.
It takes a 1-based line number, including Arabic-Indic and Eastern Arabic-Indic
digits, rejects nonnumbers and out-of-range values, and moves the caret and
scroll to the requested source line without editing the draft. Escape closes
the active search or navigation strip and restores source focus.

At 320×252 in a deterministic Flutter/Linux fixture, opening compact Find left
106 dp of code visible in the exact baseline
`8dda8b64f52f69c4b5475f0b60075022cf05be0b`, compared with 154 dp in the
candidate (+48 dp) in both Arabic/dark and English/light. Tests exercise
replacement and focus, validation, Unicode digits, and scroll to line 88
without a source edit. The unaided baseline fails all four corresponding
scenarios. Optional capture mode uses `TRADELAB_PINE_NAV_RENDER` and
`TRADELAB_PINE_NAV_FONT_DIR` (Noto Sans, Noto Sans Arabic, Noto Sans Mono).
These captures are not Android or TradingView parity receipts.
