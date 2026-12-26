# Pine Editor: follow a local function declaration

From the Pine editor, place the caret on an unqualified function call at the
top level and choose **Line commands → Go to function declaration**, or
press **F12** in the code field. **Return to call site** (Shift+F12)
restores the full selection, including orientation, and the viewport.
The editor never changes, compiles, persists or shares the source as a
side effect of navigating. A source edit, even one undone to the same
bytes, invalidates the temporary return point.

This aid indexes uniquely named earlier local function declarations using
the existing lexical outline. Calls or definitions that are ambiguous,
qualified methods/imports, forward declarations, nested scopes, uncertain
continuations, comments, strings, and documents beyond the existing outline
limit do not get a guessed destination. It does not claim compiler-level
binding, variable navigation, or full language coverage.

Local verification covers the actual Pine editor at 240dp and 1.25 text
scale in Arabic and English, and the native runtime executes the same
controlled public test source to a plotted value of 26. Optional Linux
captures show the real editor after navigating, not an Android or
TradingView parity result.
