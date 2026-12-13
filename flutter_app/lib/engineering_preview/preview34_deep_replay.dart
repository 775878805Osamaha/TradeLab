import 'dart:async';

import 'package:flutter/material.dart';

import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_workspace_chart.dart';
import 'preview34_deep_replay_driver.dart';
import 'preview34_history_jump.dart';
import 'preview34_ui.dart';

export 'preview34_deep_replay_driver.dart';

/// Keeps geometry and drawings attached to one series between UTC seeks.
/// An older target blanks the previous chart before any I/O commits.
final class Preview34DeepReplayPane extends StatefulWidget {
  const Preview34DeepReplayPane({
    super.key,
    required this.driver,
    required this.onExit,
  });
  final Preview34DeepReplayDriver driver;
  final VoidCallback onExit;

  @override
  State<Preview34DeepReplayPane> createState() =>
      _Preview34DeepReplayPaneState();
}

class _Preview34DeepReplayPaneState extends State<Preview34DeepReplayPane> {
  List<PineChartCandle> _rows = const [];
  int? _target;
  int _generation = 0;
  bool _busy = false, _failed = false, _visible = false, _choosing = false;

  Future<void> _seek(int closeUtcMs, {bool persist = false}) async {
    final driver = widget.driver;
    final stamp = ++_generation;
    driver.cancel();
    setState(() {
      _visible = false;
      _busy = true;
      _failed = false;
      _target = closeUtcMs;
    });
    try {
      final result = driver is Preview34VerifiedStrategyReplayDriver
          ? await driver.readVerified(closeUtcMs, persist: persist)
          : await driver.read(closeUtcMs);
      final rows = verifyPreview34DeepReplayPage(
        result,
        closeUtcMs: closeUtcMs,
        durationMs: driver.durationMs,
        sealedThroughMs: driver.sealedThroughMs,
      );
      if (!mounted ||
          stamp != _generation ||
          !identical(driver, widget.driver)) {
        return;
      }
      setState(() {
        _rows = rows;
        _visible = true;
        _busy = false;
      });
    } catch (_) {
      if (mounted && stamp == _generation && identical(driver, widget.driver)) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
    }
  }

  void _cancel() {
    _generation++;
    widget.driver.cancel();
    setState(() {
      _busy = false;
      _failed = false;
    });
  }

  Future<void> _pickDate() async {
    if (_choosing) return;
    final driver = widget.driver;
    final generation = _generation;
    _choosing = true;
    try {
      final target = await showPreview34HistoryJump(
        context,
        interval: driver.interval,
        clock: () => DateTime.fromMillisecondsSinceEpoch(
          driver.sealedThroughMs,
          isUtc: true,
        ),
      );
      if (mounted &&
          generation == _generation &&
          identical(driver, widget.driver) &&
          target != null) {
        unawaited(_seek(target.closeUtcMs));
      }
    } finally {
      _choosing = false;
    }
  }

  @override
  void didUpdateWidget(covariant Preview34DeepReplayPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.driver, widget.driver)) {
      _generation++;
      oldWidget.driver.close();
      _rows = const [];
      _target = null;
      _busy = _failed = _visible = false;
    }
  }

  @override
  void dispose() {
    _generation++;
    widget.driver.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final driver = widget.driver;
    String l(String ar, String en) => previewLabel(context, ar, en);
    final position = _target;
    final strategy =
        driver is Preview34VerifiedStrategyReplayDriver ? driver : null;
    final verified = _visible ? strategy?.outcome : null;
    final step = driver.durationMs;
    final canStep = _visible && !_busy;
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          PreviewRow(
            title: strategy == null
                ? l('Replay التاريخي · Binance', 'Historical Replay · Binance')
                : l('Replay الاستراتيجية الموثّق',
                    'Verified archive strategy Replay'),
            subtitle: strategy == null
                ? l('شموع Binance مغلقة فقط · دون نتائج استراتيجيات',
                    'Closed Binance candles only · no strategy results')
                : strategy.strategyTitle,
            trailing: PreviewAction(
              key: const Key('preview34-deep-replay-exit'),
              label: l('إغلاق Replay التاريخي', 'Exit historical Replay'),
              icon: Icons.close,
              onPressed: widget.onExit,
            ),
          ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Keep a drawing-owning subtree mounted but not rendered,
                // exposed to semantics, or interactive during a pending seek.
                Offstage(
                  offstage: !_visible,
                  child: PineWorkspaceChart(
                    key: ValueKey(driver.seriesIdentity),
                    lanes: const [],
                    historicalCandles: _rows,
                    fillAvailableSpace: true,
                    navigationWitness: true,
                    drawingWitness: true,
                    fullWitnessLabel: driver.seriesIdentity,
                  ),
                ),
                if (!_visible)
                  Center(
                    child: Text(
                      _busy
                          ? l('التحقق من الشموع المغلقة…',
                              'Verifying closed candles…')
                          : _failed
                              ? l('تعذر التحقق من الموضع. لم تُعرض شموع بديلة.',
                                  'Position could not be verified. No fallback candles shown.')
                              : l('اختر بداية UTC', 'Choose a UTC start'),
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
          if (verified != null)
            PreviewRow(
              title: l('حقوق المحاكاة عند الإغلاق', 'Paper equity at close'),
              subtitle: verified.equity,
              trailing: Text(
                verified.anchor == null
                    ? l('من بداية الأرشيف', 'From archive start')
                    : l('من نقطة محفوظة', 'From checkpoint'),
                key: const Key('preview34-strategy-replay-anchor'),
              ),
            ),
          if (position != null)
            Text(
              '${DateTime.fromMillisecondsSinceEpoch(position, isUtc: true).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC',
              key: const Key('preview34-deep-replay-close'),
              textDirection: TextDirection.ltr,
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              PreviewAction(
                key: const Key('preview34-deep-replay-date'),
                icon: Icons.calendar_today_outlined,
                label: l('اختر تاريخ Replay', 'Choose Replay date'),
                onPressed: _busy ? null : () => unawaited(_pickDate()),
              ),
              PreviewAction(
                key: const Key('preview34-deep-replay-back'),
                icon: Icons.skip_previous,
                label: l('الشمعة السابقة', 'Previous candle'),
                onPressed: canStep && position != null && position >= step * 2
                    ? () => unawaited(_seek(position - step))
                    : null,
              ),
              PreviewAction(
                key: const Key('preview34-deep-replay-next'),
                icon: Icons.skip_next,
                label: l('الشمعة التالية', 'Next candle'),
                onPressed: canStep &&
                        position != null &&
                        position + step <= driver.sealedThroughMs
                    ? () => unawaited(_seek(position + step))
                    : null,
              ),
              if (strategy != null && _visible && position != null)
                PreviewAction(
                  key: const Key('preview34-strategy-replay-save'),
                  icon: verified?.checkpointSaved == true
                      ? Icons.check
                      : Icons.save_outlined,
                  label: l('احفظ نقطة Replay ضمن حدود التخزين',
                      'Save Replay point within cache limits'),
                  onPressed: verified?.checkpointSaved == true
                      ? null
                      : () => unawaited(_seek(position, persist: true)),
                ),
              if (_busy)
                PreviewAction(
                  key: const Key('preview34-deep-replay-cancel'),
                  icon: Icons.close,
                  label: l('إلغاء الانتقال', 'Cancel seek'),
                  onPressed: _cancel,
                )
              else if (!_visible && position != null)
                PreviewAction(
                  key: const Key('preview34-deep-replay-retry'),
                  icon: Icons.refresh,
                  label: l('إعادة المحاولة', 'Retry seek'),
                  onPressed: () => unawaited(_seek(position)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
