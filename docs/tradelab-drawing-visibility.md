# Session-local chart drawing visibility

Drawing tools now offers Hide drawings / Show drawings in Arabic and
English. A hidden drawing does not paint, participate in handle/body hit
testing, or intercept chart dragging. Revealing drawings restores their
original anchors and styles. Visibility does not create an undo entry or
delete drawings, and starting a new drawing reveals the layer to avoid
invisible placement. The action remains available at the existing
64-drawing limit.

The same menu supports clearing the current chart's drawings in one
operation. A confirmation displays the count, Cancel leaves all drawings
untouched, and a single Undo restores the whole batch. A stale confirmation
cannot clear drawings after the chart's series or drawing list has changed.
