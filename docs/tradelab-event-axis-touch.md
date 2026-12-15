# Kagi and Line Break: touch zoom on the event axis

A single touch retains the native horizontal ScrollView. Two touch pointers
temporarily own the event axis, holding scroll and suppressing an accidental
selection tap until all fingers lift. The pinch focal point maps to a
fractional rendered leg/line ordinal and restores that ordinal under the
same point after a bounded zoom step. As with the standard chart, clamping
at a scroll boundary prevents showing events outside the window.

The event axis is not a chronological market-candle axis. Gestures use only
the visual ordinal and do not change the pinned raw close or UTC, source
admission, replay cutoff, rendering limits, or execution prices. A replaced
projection invalidates a pending focal jump. Existing zoom buttons and
one-finger selection remain available. Mouse input is not converted into
fake touch contacts.

The focused Flutter test drives two independent touch pointers in each actual
panel; it compares pre/post focal slot, selected source UTC, native one-finger
drag, and button zoom. This does not replace Samsung visual/motion acceptance.
