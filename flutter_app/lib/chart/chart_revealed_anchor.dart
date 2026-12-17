/// Drawing anchors must identify actual bars in the currently revealed prefix.
/// A negative index is not a historical candle, even when off the viewport.
bool isRevealedDrawingAnchor(int index, int revealedCount) =>
    index >= 0 && index < revealedCount;
