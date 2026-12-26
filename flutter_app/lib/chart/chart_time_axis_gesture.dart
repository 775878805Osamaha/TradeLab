import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The time ruler owns horizontal scaling, not panning. Keep the first
/// contact fixed even when Flutter accepts the drag after touch slop.
class ChartTimeAxisGesture extends StatefulWidget {
  const ChartTimeAxisGesture(
      {super.key,
      required this.onStart,
      required this.onZoom,
      required this.onReset,
      required this.child,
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
  bool _showFocus = false;

  void _zoomFromCenter(double delta, double width) {
    widget.onStart();
    widget.onZoom(delta, width / 2);
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, bounds) {
        final arabic =
            Localizations.maybeLocaleOf(context)?.languageCode == 'ar';
        final width = (widget.plotWidth ?? bounds.maxWidth)
            .clamp(0.0, bounds.maxWidth)
            .toDouble();
        return Stack(fit: StackFit.expand, children: [
          widget.child,
          if (width.isFinite && width > 0)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: width,
              child: Semantics(
                label: arabic ? 'مقياس الزمن' : 'Time scale',
                hint: arabic
                    ? 'اسحب أفقيًا للتكبير أو اضغط مرتين لإعادة الضبط'
                    : 'Drag horizontally to zoom or double-tap to reset',
                onIncrease: () => _zoomFromCenter(24, width),
                onDecrease: () => _zoomFromCenter(-24, width),
                onTap: widget.onReset,
                child: FocusableActionDetector(
                  onShowFocusHighlight: (visible) =>
                      setState(() => _showFocus = visible),
                  shortcuts: const <ShortcutActivator, Intent>{
                    SingleActivator(LogicalKeyboardKey.arrowRight):
                        _AxisZoom(24),
                    SingleActivator(LogicalKeyboardKey.arrowLeft):
                        _AxisZoom(-24),
                    SingleActivator(LogicalKeyboardKey.home): _AxisReset(),
                  },
                  actions: <Type, Action<Intent>>{
                    _AxisZoom: CallbackAction<_AxisZoom>(onInvoke: (intent) {
                      _zoomFromCenter(intent.delta, width);
                      return null;
                    }),
                    _AxisReset: CallbackAction<_AxisReset>(onInvoke: (_) {
                      widget.onReset();
                      return null;
                    }),
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onHorizontalDragStart: (details) {
                      _anchor = details.localPosition.dx;
                      widget.onStart();
                    },
                    onHorizontalDragUpdate: (details) {
                      final anchor = _anchor;
                      if (anchor != null &&
                          anchor.isFinite &&
                          details.delta.dx.isFinite) {
                        widget.onZoom(details.delta.dx, anchor);
                      }
                    },
                    onHorizontalDragEnd: (_) => _anchor = null,
                    onHorizontalDragCancel: () => _anchor = null,
                    onDoubleTap: widget.onReset,
                    child: _showFocus
                        ? _axisOutline(context)
                        : const SizedBox.expand(),
                  ),
                ),
              ),
            ),
        ]);
      });
}

class _AxisZoom extends Intent {
  const _AxisZoom(this.delta);
  final double delta;
}

class _AxisReset extends Intent {
  const _AxisReset();
}

Widget _axisOutline(BuildContext context) => IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).colorScheme.secondary),
        ),
        child: const SizedBox.expand(),
      ),
    );
