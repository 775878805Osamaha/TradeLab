# Submit an exact chart symbol

The chart symbol picker's keyboard Search action can open an exact
verified ticker even when longer broker symbols appear as suggestions.
A unique literal match takes precedence over normalized/prefix matches.
If two permitted symbols share the same literal or normalized spelling
and the input does not select one, the results stay open for an explicit
tap. The selected venue and category filters still apply.

Clearing a nonempty search keeps its input focused so a new symbol can
be entered without reopening the keyboard. The on-screen clear action
and hardware Escape use the same path and report the empty query once.
Escape on a blank field is not consumed by the search control.
