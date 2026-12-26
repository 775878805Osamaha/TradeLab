import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Vertical price scaling keeps the original finger-down price anchored.
/// The reset and menu are separate from the drag; no source data is edited.
class ChartPriceAxisGesture extends StatefulWidget {
  const ChartPriceAxisGesture(
      {super.key,
      required this.onStart,
      required this.onZoom,
      required this.onReset,
      required this.onMenu});
  final VoidCallback onStart, onReset, onMenu;
  final void Function(double deltaY, double anchorY) onZoom;

  @override
  State<ChartPriceAxisGesture> createState() => _ChartPriceAxisGestureState();
}

class _ChartPriceAxisGestureState extends State<ChartPriceAxisGesture> {
  double? _anchor;
  bool _showFocus = false;
  void _accessZoom(double delta, double height) {
    widget.onStart();
    widget.onZoom(delta, height / 2);
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, bounds) {
        final arabic =
            Localizations.maybeLocaleOf(context)?.languageCode == 'ar';
        return Semantics(
          label: arabic ? 'مقياس السعر' : 'Price scale',
          hint: arabic
              ? 'اسحب رأسيًا للتكبير أو اضغط مرتين لإعادة الضبط'
              : 'Drag vertically to zoom or double-tap to reset',
          onIncrease: () => _accessZoom(-24, bounds.maxHeight),
          onDecrease: () => _accessZoom(24, bounds.maxHeight),
          onTap: widget.onReset,
          onLongPress: widget.onMenu,
          child: FocusableActionDetector(
            onShowFocusHighlight: (visible) =>
                setState(() => _showFocus = visible),
            shortcuts: const <ShortcutActivator, Intent>{
              SingleActivator(LogicalKeyboardKey.arrowUp): _AxisZoom(-24),
              SingleActivator(LogicalKeyboardKey.arrowDown): _AxisZoom(24),
              SingleActivator(LogicalKeyboardKey.home): _AxisReset(),
              SingleActivator(LogicalKeyboardKey.f10, shift: true): _AxisMenu(),
            },
            actions: <Type, Action<Intent>>{
              _AxisZoom: CallbackAction<_AxisZoom>(onInvoke: (intent) {
                _accessZoom(intent.delta, bounds.maxHeight);
                return null;
              }),
              _AxisReset: CallbackAction<_AxisReset>(onInvoke: (_) {
                widget.onReset();
                return null;
              }),
              _AxisMenu: CallbackAction<_AxisMenu>(onInvoke: (_) {
                widget.onMenu();
                return null;
              }),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onVerticalDragStart: (details) {
                _anchor = details.localPosition.dy;
                widget.onStart();
              },
              onVerticalDragUpdate: (details) {
                final anchor = _anchor;
                if (anchor != null &&
                    anchor.isFinite &&
                    details.delta.dy.isFinite) {
                  widget.onZoom(details.delta.dy, anchor);
                }
              },
              onVerticalDragEnd: (_) => _anchor = null,
              onVerticalDragCancel: () => _anchor = null,
              onDoubleTap: widget.onReset,
              onLongPress: widget.onMenu,
              child:
                  _showFocus ? _axisOutline(context) : const SizedBox.expand(),
            ),
          ),
        );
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

class _AxisMenu extends Intent {
  const _AxisMenu();
}
