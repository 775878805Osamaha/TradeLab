# Session-local chart drawing visibility

Drawing tools now offers Hide drawings / Show drawings in Arabic and
English. A hidden drawing does not paint, participate in handle/body hit
testing, or intercept chart dragging. Revealing drawings restores their
original anchors and styles. Visibility does not create an undo entry or
delete drawings, and starting a new drawing reveals the layer to avoid
invisible placement. The action remains available at the existing
64-drawing limit.
