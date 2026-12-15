# Pine editor block indentation

Pressing Enter after a recognized, complete Pine block header adds an
indentation level. The scoped cases include conditionals, loops, switch
headers, type/enum declarations and block function arrows. An unclosed
delimiter, dangling continuation operator, quoted literal or comment is not
treated as a header. Existing tabs keep tab-based indentation and a CRLF
document keeps its line-ending style.

The Line commands sheet also provides Indent and Outdent. Ctrl/Cmd+] and
Ctrl/Cmd+[ call the same actions without consuming Tab completion. Multiple
selected lines change in a single undo step, preserving UTF-16 selection
direction. Compiler annotations, editor region markers, triple-quoted
multiline literal lines and active IME composition are left untouched.
There is no clipboard upload, compiler automation or change outside the
currently edited buffer.

[TradingView script structure](https://www.tradingview.com/pine-script-docs/language/script-structure/)
is the reference for local blocks, continuations and multiline strings. This
is syntax-aware indentation for a conservative subset, not editor folding,
a general formatter or native TradingView parity.
