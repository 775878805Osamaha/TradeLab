import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// The time ruler owns horizontal scaling, not panning. Keep the first
/// contact fixed even when Flutter accepts the drag after touch slop.
class ChartTimeAxisGesture extends StatefulWidget {
  const ChartTimeAxisGesture({super.key, required this.onStart,
    required this.onZoom, required this.onReset, required this.child,
    this.plotWidth});
  final VoidCallback onStart, onReset;
  final void Function(double deltaX, double anchorX) onZoom;
  final Widget child;
  final double? plotWidth;

  @override
  State<ChartTimeAxisGesture> createState() => _ChartTimeAxisGestureState();
}

class _ChartTimeAxisGestureState extends State<ChartTimeAxisGesture> {
  double? _anchor;

  void _zoomFromCenter(double delta, double width) {
    widget.onStart();
    widget.onZoom(delta, width / 2);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, bounds) {
    final width = (widget.plotWidth ?? bounds.maxWidth)
      .clamp(0.0, bounds.maxWidth).toDouble();
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      if (width.isFinite && width > 0)
        Positioned(left: 0, top: 0, bottom: 0, width: width,
          child: Semantics(
            label: 'مقياس الزمن',
            hint: 'اسحب أفقيًا للتكبير أو اضغط مرتين لإعادة الضبط',
            onIncrease: () => _zoomFromCenter(24, width),
            onDecrease: () => _zoomFromCenter(-24, width),
            onTap: widget.onReset,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: (details) {
                _anchor = details.localPosition.dx;
                widget.onStart();
              },
              onHorizontalDragUpdate: (details) {
                final anchor = _anchor;
                if (anchor != null && anchor.isFinite && details.delta.dx.isFinite) {
                  widget.onZoom(details.delta.dx, anchor);
                }
              },
              onHorizontalDragEnd: (_) => _anchor = null,
              onHorizontalDragCancel: () => _anchor = null,
              onDoubleTap: widget.onReset,
              child: const SizedBox.expand(),
            ),
          ),
        ),
    ]);
  });
}
