import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'preview34_indicator_controls.dart';
import 'preview34_ui.dart';

/// Changes viewport allocation only. The supplied price chart and study retain
/// their identity, so resizing never requests Pine evaluation or Replay data.
class Preview34StudyFrame extends StatefulWidget {
  const Preview34StudyFrame({
    super.key,
    required this.price,
    required this.study,
    required this.preset,
    required this.replay,
    this.layoutScope,
  });

  final Widget price;
  final Widget? study;
  final Preview34StudyHeight preset;
  final bool replay;
  final ({String symbol, String interval})? layoutScope;

  @override
  State<Preview34StudyFrame> createState() => _Preview34StudyFrameState();
}

class _Preview34StudyFrameState extends State<Preview34StudyFrame> {
  static const _priceFloor = 128.0;
  static const _handleExtent = 44.0;
  static const _studyCeiling = 300.0;
  static const _step = 20.0;
  double? _preferredHeight;
  bool _focused = false;
  int _revision = 0;
  bool _canPersist = false;
  bool _dragging = false;
  static const _storage = FlutterSecureStorage();
  // Drain completed gestures in order, including across a fast remount.
  static Future<void>? _writes;

  String? _keyFor(Preview34StudyFrame frame) {
    final scope = frame.layoutScope;
    if (scope == null || frame.replay) return null;
    return 'preview34.study.height.v1.${scope.symbol}.${scope.interval}.${frame.preset.name}';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    final key = _keyFor(widget);
    _canPersist = false;
    final revision = ++_revision;
    if (key == null) return;
    try {
      final pending = _writes;
      if (pending != null) await pending;
      if (!mounted || revision != _revision) return;
      final raw = await _storage.read(key: key);
      if (!mounted || revision != _revision) return;
      if (raw == null) {
        _canPersist = true;
        return;
      }
      final saved = double.tryParse(raw);
      if (saved == null ||
          !saved.isFinite || saved < Preview34StudyHeight.compact.logicalPixels ||
          saved > _studyCeiling) return;
      _canPersist = true;
      setState(() => _preferredHeight = saved);
    } on Object {
      // Optional geometry must never block chart startup.
    }
  }

  void _remember() {
    final key = _keyFor(widget);
    final height = _preferredHeight;
    if (!_canPersist || key == null || height == null) return;
    final previous = _writes;
    late final Future<void> current;
    current = Future<void>.microtask(() async {
      if (previous != null) await previous;
      try {
        await _storage.write(key: key, value: height.toString());
      } on Object {
        // Keep this resize in memory if secure storage is unavailable.
      } finally {
        if (identical(_writes, current)) _writes = null;
      }
    });
    _writes = current;
  }

  @override
  void didUpdateWidget(covariant Preview34StudyFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preset != widget.preset || _keyFor(oldWidget) != _keyFor(widget)) {
      _dragging = false;
      _preferredHeight = null;
      unawaited(_restore());
    }
  }

  void _resize(double desired, double minimum, double maximum) {
    if (!desired.isFinite) return;
    final next = desired.clamp(minimum, maximum).toDouble();
    if (next == _preferredHeight) return;
    _revision++;
    setState(() => _preferredHeight = next);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, limits) {
        final available = limits.maxHeight;
        final study = widget.study;
        final fallback = study == null ? null : preview34StudyHeightFor(
          available,
          replay: widget.replay,
          setting: widget.preset,
        );
        // Keep the same price slot when studies temporarily disappear (tab
        // retirement or a short viewport); don't replace the candle Element.
        if (fallback == null || study == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [Expanded(child: widget.price)],
          );
        }

        final minimum = Preview34StudyHeight.compact.logicalPixels;
        final maximum = math.min(
          _studyCeiling,
          available - _priceFloor - _handleExtent,
        );
        final resizable = !widget.replay && maximum > minimum;
        final height = resizable
            ? (_preferredHeight ?? fallback).clamp(minimum, maximum).toDouble()
            : fallback;
        void changeBy(double amount, {bool persist = true}) {
          final effective = (_preferredHeight ?? fallback)
              .clamp(minimum, maximum)
              .toDouble();
          _resize(effective + amount, minimum, maximum);
          if (persist) _remember();
        }

        final colors = PreviewPalette.of(context);
        final label = previewLabel(
          context,
          'ارتفاع لوحة المؤشر',
          'Study pane height',
        );
        final hint = previewLabel(
          context,
          'اسحب لأعلى للتكبير ولأسفل للتصغير',
          'Drag up for a larger pane, or down for a smaller pane',
        );
        String value(double extent) => '${extent.round()}';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: widget.price),
            if (resizable)
              Semantics(
                label: label,
                hint: hint,
                value: value(height),
                increasedValue: height < maximum
                    ? value(math.min(maximum, height + _step))
                    : null,
                decreasedValue: height > minimum
                    ? value(math.max(minimum, height - _step))
                    : null,
                onIncrease: height < maximum ? () => changeBy(_step) : null,
                onDecrease: height > minimum ? () => changeBy(-_step) : null,
                child: Focus(
                  onFocusChange: (focused) =>
                      setState(() => _focused = focused),
                  onKeyEvent: (node, event) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      changeBy(_step);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      changeBy(-_step);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeUpDown,
                    child: GestureDetector(
                      key: const Key('preview34-study-resize-handle'),
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragStart: (_) => _dragging = true,
                      onVerticalDragCancel: () => _dragging = false,
                      onVerticalDragUpdate: (details) {
                        if (_dragging) changeBy(-(details.primaryDelta ?? 0), persist: false);
                      },
                      onVerticalDragEnd: (_) {
                        if (_dragging) _remember();
                        _dragging = false;
                      },
                      child: SizedBox(
                        height: _handleExtent,
                        width: double.infinity,
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: _focused ? colors.accent : colors.muted,
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: const SizedBox(width: 32, height: 4),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            SizedBox(height: height, child: study),
          ],
        );
      },
    );
  }
}

/// The chosen preset and per-preset drag offsets have different lifetimes.
/// Chart data and Replay never wait for an optional layout read.
abstract final class Preview34StudyPresets {
  static const _storage = FlutterSecureStorage();
  static Future<void>? _tail;

  static String _key(String symbol, String interval) =>
      'preview34.study.preset.v1.$symbol.$interval';

  static Future<Preview34StudyHeight?> read(String symbol, String interval) async {
    try {
      final pending = _tail;
      if (pending != null) await pending;
      final value = await _storage.read(key: _key(symbol, interval));
      return Preview34StudyHeight.values.where((p) => p.name == value).firstOrNull;
    } on Object {
      return null;
    }
  }

  static Future<void> save(String symbol, String interval, Preview34StudyHeight height) {
    final previous = _tail;
    late final Future<void> current;
    current = Future<void>.microtask(() async {
      if (previous != null) await previous;
      try {
        final key = _key(symbol, interval);
        // Recheck on the serialized write path. A future enum value, or an
        // inaccessible preference, must survive edits in this version.
        final prior = await _storage.read(key: key);
        if (prior != null &&
            !Preview34StudyHeight.values.any((item) => item.name == prior)) {
          return;
        }
        await _storage.write(key: key, value: height.name);
      } on Object {
        // A failed preference write must not fail a Pine edit.
      } finally {
        if (identical(_tail, current)) _tail = null;
      }
    });
    _tail = current;
    return current;
  }
}
