# Compact chart external pointing-device scrolling

The compact chart now handles mouse scroll through Flutter's pointer signal
resolver. A vertical wheel over the plot changes bar spacing around the
pointer; horizontal scrolling pans the timeline. On the price ruler the
wheel changes only the price scale around the pointed price, and on the
time ruler it changes only the timeline. The lower-right gutter does
nothing. Touch, pending drawing placement and retired panes keep ownership,
and scrolling never starts a new background history request by itself.

This supports compatible external pointing-device input; Linux Flutter
tests are not physical Android/TradingView interaction evidence.
