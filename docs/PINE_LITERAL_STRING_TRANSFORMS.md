# Bounded literal Pine string transforms

Pine v5 and v6 scripts can use `str.replace` for one zero-based,
non-overlapping literal occurrence, `str.replace_all` for all occurrences
including empty-target character boundaries, and `str.repeat` with its
optional separator. An absent occurrence preserves the input.
The engine computes the resulting length before allocation and retains
its 4,096-character cap. The local profile rejects negative positions and
repeat counts, and measures Unicode scalar positions consistently with its
other literal string operations. It does not implement regex through this
path or claim native Unicode parity.

Checked in actual v5 and v6 scripts that build bilingual reports, with
independent boundaries, provisional update, and Replay checkpoint
continuation. See [Pine's official string guide](https://www.tradingview.com/pine-script-docs/concepts/strings/#modifying-strings).
