# Compact crosshair OHLC readout

The compact chart legend now shows the highlighted candle's own open,
high, low, close, and verified volume while the crosshair is visible.
Without a visible selection it shows the newest revealed candle as before.
The legend and crosshair are separate repaint regions, so thumb movement
does not rebuild the chart plot. Older, unresolved, or offscreen selections
cannot substitute an unrevealed candle. Legacy reference chrome is unchanged.
