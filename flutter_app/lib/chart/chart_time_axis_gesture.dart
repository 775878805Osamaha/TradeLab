import 'package:flutter/material.dart';

/// Horizontal scaling is owned by the chart screen, never by a study pane.
/// The ruler captures the starting x so a drag does not accidentally pan.
class ChartTimeAxisGesture extends StatefulWidget {
  const ChartTimeAxisGesture({super.key, required this.onStart,
    required this.onZoom, required this.onReset, required this.child});
  final VoidCallback onStart, onReset;
  final void Function(double deltaX, double anchorX) onZoom;
  final Widget child;

  @override
  State<ChartTimeAxisGesture> createState() => _ChartTimeAxisGestureState();
}

class _ChartTimeAxisGestureState extends State<ChartTimeAxisGesture> {
  double? _anchor;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onHorizontalDragStart: (details) {
      _anchor = details.localPosition.dx;
      widget.onStart();
    },
    onHorizontalDragUpdate: (details) {
      final anchor = _anchor;
      if (anchor != null) widget.onZoom(details.delta.dx, anchor);
    },
    onHorizontalDragEnd: (_) => _anchor = null,
    onHorizontalDragCancel: () => _anchor = null,
    onDoubleTap: widget.onReset,
    child: widget.child,
  );
}
