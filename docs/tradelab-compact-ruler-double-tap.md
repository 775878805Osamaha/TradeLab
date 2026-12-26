# Compact chart double-tap ownership

The touch recognizer allows nearby taps to form a double-tap. In the compact
chart a reset now also requires both physical contacts to start in the same
chart region. Two contacts straddling the price or time ruler cannot reset
that scale or the whole chart. A real double-tap within the intended region
still resets that scale, and input interruption clears the prior ownership.
Legacy viewport behavior is unchanged.
