# Drawing Objects

Open **Drawing tools → Drawing objects** to manage individual annotations
without needing to find their handles on the chart. The list identifies each
currently revealed drawing by its type and position in the list, along with
its hidden/shown and position-lock states and any note. Button accessibility
labels specify both the action and drawing.

- **Hide / Show** changes only the selected object's visibility. Hidden
  drawings have no chart paint, selection handle, semantic note or pointer-hit
  region. The rest of the chart remains interactive. Showing a hidden object
  does not override the separate Hide all drawings control.
- **Select** is enabled only for a currently shown object that intersects the
  existing viewport; it does not pan or synthesize new data.
- Manager **Delete** asks for confirmation. Undo restores the object in the
  same order; cancel does not consume an undo entry. The existing immediate
  on-chart Delete action remains undoable.
- A change in revealed candles refreshes the roster. A rewind cannot reveal
  the name, state, note or controls of an object whose original anchors are
  unavailable, including an open manager.
- The verified Spot shelf v1 keeps optional per-object hidden state. Earlier
  v1 records stay visible by default; the separate legacy workspace and
  Replay storage behavior are unchanged.

Evidence is from matching Linux Flutter fixtures (English/light and
Arabic/dark) against exact baseline `9cc39f80d95e575df64dda77737962f0814dd498`.
Capture the actual local widget with `TRADELAB_OBJECT_RENDER` and full
Noto Sans and Noto Sans Arabic via `TRADELAB_OBJECT_FONT_DIR`. No native
Android or TradingView parity is implied.
