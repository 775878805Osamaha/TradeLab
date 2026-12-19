# Return to the latest revealed candle

The compact chart shows a 44 dp return action inside the plot when its
view has moved meaningfully away from the newest available candle.
It returns to the right edge while retaining bar spacing, the configured
right padding, manual price scaling and committed drawings. It retires
a pending automatic older-history approach, never a manual history
request, and does not advance the Replay cursor or ask for future rows.
The action disappears at the edge.
