import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Vertical price scaling keeps the original finger-down price anchored.
/// The reset and menu are separate from the drag; no source data is edited.
class ChartPriceAxisGesture extends StatefulWidget {
  const ChartPriceAxisGesture({super.key, required this.onStart,
    required this.onZoom, required this.onReset, required this.onMenu});
  final VoidCallback onStart, onReset, onMenu;
  final void Function(double deltaY, double anchorY) onZoom;

  @override
  State<ChartPriceAxisGesture> createState() => _ChartPriceAxisGestureState();
}

class _ChartPriceAxisGestureState extends State<ChartPriceAxisGesture> {
  double? _anchor;
  void _accessZoom(double delta, double height) {
    widget.onStart();
    widget.onZoom(delta, height / 2);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, bounds) {
    return Semantics(
      label: 'مقياس السعر',
      hint: 'اسحب رأسيًا للتكبير أو اضغط مرتين لإعادة الضبط',
      onIncrease: () => _accessZoom(-24, bounds.maxHeight),
      onDecrease: () => _accessZoom(24, bounds.maxHeight),
      onTap: widget.onReset,
      onLongPress: widget.onMenu,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (details) {
          _anchor = details.localPosition.dy;
          widget.onStart();
        },
        onVerticalDragUpdate: (details) {
          final anchor = _anchor;
          if (anchor != null && anchor.isFinite && details.delta.dy.isFinite) {
            widget.onZoom(details.delta.dy, anchor);
          }
        },
        onVerticalDragEnd: (_) => _anchor = null,
        onVerticalDragCancel: () => _anchor = null,
        onDoubleTap: widget.onReset,
        onLongPress: widget.onMenu,
        child: const SizedBox.expand(),
      ),
    );
  });
}
