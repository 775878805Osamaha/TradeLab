import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Adds two-touch focal zoom without replacing the route's one-finger
/// horizontal ScrollView. It owns only a visual event ordinal, never source
/// UTC, raw price, or the renderer's selection.
class Preview34EventAxisPinch extends StatefulWidget {
  const Preview34EventAxisPinch({
    super.key,
    required this.controller,
    required this.eventCount,
    required this.projection,
    required this.zoom,
    required this.steps,
    required this.onZoom,
    required this.builder,
  });

  final ScrollController controller;
  final Object projection;
  final int eventCount, zoom;
  final List<double> steps;
  final ValueChanged<int> onZoom;
  final Widget Function(BuildContext context, ScrollPhysics? physics,
      bool Function() suppressTap) builder;

  @override
  State<Preview34EventAxisPinch> createState() =>
      _Preview34EventAxisPinchState();
}

class _Preview34EventAxisPinchState extends State<Preview34EventAxisPinch> {
  final _touches = <int, Offset>{};
  bool _ownsSequence = false, _suppressTap = false, _retiredSequence = false;
  ScrollHoldController? _hold;
  ({double event, double span, int zoom})? _anchor;
  int _epoch = 0;
  int? _pendingZoom;

  @override
  void didUpdateWidget(covariant Preview34EventAxisPinch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.projection, oldWidget.projection) ||
        widget.controller != oldWidget.controller) {
      _anchor = null;
      _pendingZoom = null;
      _retiredSequence = _ownsSequence;
      _epoch++;
    }
  }

  ({double x, double span})? _pair() {
    if (_touches.length != 2) return null;
    final a = _touches.values.first, b = _touches.values.last;
    final span = (a - b).distance;
    if (span < 10 || !span.isFinite) return null;
    return (x: (a.dx + b.dx) / 2, span: span);
  }

  void _start() {
    final scroll = widget.controller;
    final pair = _pair();
    if (pair == null || widget.eventCount <= 1 || !scroll.hasClients) return;
    final pos = scroll.position;
    if (!pos.hasContentDimensions || !pos.hasViewportDimension) return;
    final viewport = pos.viewportDimension;
    final step =
        math.max(widget.steps[widget.zoom], viewport / widget.eventCount);
    final left = (widget.eventCount * step - viewport - pos.pixels)
        .clamp(0.0, pos.maxScrollExtent);
    _pendingZoom = widget.zoom;
    _anchor = (
      event: (left + pair.x.clamp(0.0, viewport)) / step,
      span: pair.span,
      zoom: widget.zoom
    );
  }

  void _down(PointerDownEvent event) {
    if (_touches.isEmpty) {
      _suppressTap = false;
      _retiredSequence = false;
    }
    if (event.kind != PointerDeviceKind.touch || _touches.length >= 8) return;
    _touches[event.pointer] = event.localPosition;
    if (_touches.length < 2) return;
    if (!_ownsSequence) {
      setState(() {
        _ownsSequence = true;
        _suppressTap = true;
      });
      final scroll = widget.controller;
      if (scroll.hasClients) _hold = scroll.position.hold(() => _hold = null);
    }
    _epoch++;
    _anchor = null;
    if (_touches.length == 2) _start();
  }

  void _move(PointerMoveEvent event) {
    if (!_touches.containsKey(event.pointer)) return;
    _touches[event.pointer] = event.localPosition;
    if (!_ownsSequence || _retiredSequence || _touches.length != 2) return;
    if (_anchor == null) _start();
    final anchor = _anchor;
    final pair = _pair();
    if (anchor == null || pair == null) return;
    final desired = widget.steps[anchor.zoom] * pair.span / anchor.span;
    var zoom = 0;
    for (var i = 1; i < widget.steps.length; i++) {
      if ((widget.steps[i] - desired).abs() <
          (widget.steps[zoom] - desired).abs()) zoom = i;
    }
    if (zoom != (_pendingZoom ?? widget.zoom)) {
      _pendingZoom = zoom;
      widget.onZoom(zoom);
    }
    final stamp = ++_epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          stamp != _epoch ||
          !widget.controller.hasClients ||
          widget.zoom != zoom) return;
      final pos = widget.controller.position;
      final viewport = pos.viewportDimension;
      final step = math.max(widget.steps[zoom], viewport / widget.eventCount);
      final want = widget.eventCount * step -
          viewport -
          (anchor.event * step - pair.x.clamp(0.0, viewport));
      final next = want.clamp(0.0, pos.maxScrollExtent);
      if ((pos.pixels - next).abs() > .25) widget.controller.jumpTo(next);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _finish(PointerEvent event) {
    if (_touches.remove(event.pointer) == null) return;
    if (!_ownsSequence) return;
    // Keep the last two-pointer move when fingers lift before the frame.
    // Only a new projection or new multi-touch pair cancels its queued offset.
    _anchor = null;
    if (_touches.isNotEmpty) return;
    _hold?.cancel();
    setState(() => _ownsSequence = false);
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _finish,
        onPointerCancel: _finish,
        child: widget.builder(
            context,
            _ownsSequence ? const NeverScrollableScrollPhysics() : null,
            () => _suppressTap),
      );
}
