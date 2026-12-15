# Compact crosshair time badge

The Compact Preview time badge is centered in the actual time ruler rather
than using the fixed 14 dp offset for renders calibrated to a reference
viewport. It stays inside the time ruler even at its supported 16 dp
minimum, is clamped to the visible horizontal chart area, and is not
painted within the price/volume gutter. The candle timestamp and crosshair
position do not change. Legacy evidence calibration is untouched.

The regression covers 16/22/28/60 dp rulers with left, center, and right
crosshair positions. Linux Flutter geometry and interaction evidence only.

Compact inspection now prefers a complete UTC date and time, rather than
the short ruler tick. A narrower window can use month/day plus UTC time;
only a plot too narrow for both falls back to the ruler tick. The badge is
measured with the same font used to paint it, then clamped to the live
ruler. A synthetic 240 dp widget raster checks the date badge expands
beyond the formerly available 50 dp without claiming Android pixel parity.
