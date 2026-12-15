# Compact viewport continuity

Changing the grid or enabling/disabling gesture capabilities no longer
resets a user's timeline zoom, pan, or manual price domain. Changed
capabilities retire any active gesture or inertia and discard only an
unfinished drawing when drawing editing is removed. Resizing the price or
time ruler uses the existing candle-anchor remapping instead of a full reset.

The regression starts with deliberately modified time and price scales,
toggles capabilities and grid, and changes the price ruler width. It
checks exact candle-center continuity and preserves the manual price
domain. Legacy witness behavior remains unchanged.
