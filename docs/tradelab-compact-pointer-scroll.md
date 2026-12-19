# Compact chart external pointing-device scrolling

The compact chart now handles mouse scroll through Flutter's pointer signal
resolver. A vertical wheel over the plot changes bar spacing around the
pointer; horizontal scrolling pans the timeline. On the price ruler the
wheel changes only the price scale around the pointed price, and on the
time ruler it changes only the timeline. The lower-right gutter does
nothing. Touch, pending drawing placement and retired panes keep ownership,
and wheel zoom never starts a background history request. Horizontal
plot scrolling may request a page through the existing admitted history
port when it approaches the oldest loaded candle. Repeated notches at the
edge do not queue another page; leaving the edge or a verified prepend
re-arms the request.

This supports compatible external pointing-device input; Linux Flutter
tests are not physical Android/TradingView interaction evidence.

An explicit chart Reset retires a pending older-page approach before
continuing at the default view. It uses the same automatic-only history
cancellation port as moving away from the history edge, so it does not
cancel an independently initiated manual history command.
