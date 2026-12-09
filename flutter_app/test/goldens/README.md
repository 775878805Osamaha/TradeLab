# TradeLab internal visual regression fixtures

These PNGs are **TradeLab renders**, not TradingView screenshots or
proof of visual parity. They were captured in a separate, unmodified
application checkout at Git commit
`e69a5e2f381ffdd97ed578bbee8fe0e468fe459a`. This precedes the
calendar, focus, drawing and time-setting changes in the current draft.
The old ignore rule excluded the directory, so all eight comparisons failed
because the PNGs were missing.

Environment: Linux x64, Flutter 3.50.2 (framework `7ba05ddf9b`,
engine `243fd89367`), Dart 3.14.2. These are deterministic widget
renders, not an Android-device capture. See `SHA256SUMS` for the exact
baseline images. Do not refresh these fixtures merely to make a test pass;
an intentional visual change requires review of the difference first.
