# Compact chart hold ownership

A hold that starts on a chart ruler remains a ruler contact: moving the
finger into the plot does not create a crosshair. A hold begun inside the
plot can inspect candles even when drawing tools are unavailable. The hold
follows the original geometry, and interruption or an added touch releases
its inspection authority. Ordinary touch rules for drawings and the legacy
non-compact viewport are unchanged.

Once a hold owns the plot, a thumb may overshoot the chart. The crosshair
continues to the nearest visible candle center and price edge, including
past the empty right margin. It never selects a candle hidden offscreen
or an unrevealed timestamp. A touch beginning on a ruler still cannot
acquire the plot's crosshair.
