# Pinch into older loaded market history

A deliberate two-finger plot zoom-out can now request one page when it
reveals the leading edge of the admitted candle window. This is the same
bounded history request used by an ordinary touch pan; it is not a new
data source. Pointer changes, price/time ruler gestures and drawing mode
cannot start that request. Additional samples in the same pinch do not
queue another page, and loading or rendering the view alone does not fetch.

The Flutter witness uses two touch pointers and asserts that candle spacing
decreases before the older-edge request, with no duplicate request.

When a verified page arrives during a two-finger plot pinch, shared
candles retain their screen projection and the held fingers stay active.
The pinch re-anchors to the remapped viewport before applying more zoom,
so old gesture offsets cannot replay against the new page. Gestures on
rulers, synthetic trackpad contacts and unfinished drawing edits are not
carried across the update. Unverified or replaced windows still retire
touches.
