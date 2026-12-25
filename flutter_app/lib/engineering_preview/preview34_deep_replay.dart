import 'dart:async';

import 'package:flutter/material.dart';

import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_workspace_chart.dart';
import 'preview34_deep_replay_driver.dart';
import 'preview34_history_jump.dart';
import 'preview34_ui.dart';
import 'preview34_replay_playback_range.dart';

export 'preview34_deep_replay_driver.dart';

/// Keeps geometry and drawings attached to one series between UTC seeks.
/// A rewind hides the old frame before I/O. Forward stepping or playback
/// retain only the previously verified, strictly older frame until commit, even
/// if the new position cannot be verified or the user stops the request.
final class Preview34DeepReplayPane extends StatefulWidget {
  const Preview34DeepReplayPane({
    super.key,
    required this.driver,
    required this.onExit,
    this.initialCloseUtcMs,
  });
  final Preview34DeepReplayDriver driver;
  final VoidCallback onExit;
  final int? initialCloseUtcMs;

  @override
  State<Preview34DeepReplayPane> createState() =>
      _Preview34DeepReplayPaneState();
}

class _Preview34DeepReplayPaneState extends State<Preview34DeepReplayPane>
    with WidgetsBindingObserver {
  List<PineChartCandle> _rows = const [];
  PineWorkspaceChart? _chart;

  // The page verifier returns an immutable list. Transport-only updates
  // (speed, play/pause, pending reads) must not refreeze its full prefix
  // or recreate candle/volume projections. A new verified page always
  // replaces the widget, even if its final UTC close has not changed.
  PineWorkspaceChart _pageChart(String series) {
    final current = _chart;
    if (current != null && identical(current.historicalCandles, _rows) &&
        current.fullWitnessLabel == series) {
      return current;
    }
    return _chart = PineWorkspaceChart(
      key: ValueKey(series),
      lanes: const [],
      historicalCandles: _rows,
      fillAvailableSpace: true,
      navigationWitness: true,
      drawingWitness: true,
      fullWitnessLabel: series,
    );
  }

  int? _target, _playbackStop;
  ({int cursor, int? anchor, bool checkpointSaved, String equity})? _outcome;
  int _generation = 0;
  bool _busy = false, _failed = false, _visible = false, _choosing = false;

  bool _retiring = false;
  bool _initialPending = false;
  bool _saving = false;
  bool _saveFailed = false;
  bool _reopenFailed = false;
  bool _reopening = false;
  bool _comparing = false, _compareFailed = false;
  Preview34ReplayEquityComparison? _comparison;
  Timer? _playbackTimer;
  bool _playing = false, _playbackSeek = false;
  bool _foreground = true, _manualResume = false;
  int _speed = 1;
  static const _speeds = [1, 2, 4];

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    final lifecycle = binding.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    binding.addObserver(this);
    _openInitialClose();
  }

  void _openInitialClose() {
    _initialPending = false;
    final close = widget.initialCloseUtcMs;
    final driver = widget.driver;
    if (close == null || driver is! Preview34BoundedDeepReplayDriver) return;
    final step = driver.durationMs;
    final difference = close - driver.firstOpenUtcMs;
    if (step <= 0 || difference < step || difference % step != 0 ||
        close > driver.sealedThroughMs) return;
    _initialPending = true;
    if (!_foreground || _retiring) return;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(widget.driver, driver) ||
          widget.initialCloseUtcMs != close || _generation != generation || _target != null) return;
      if (_initialPending && _foreground && !_retiring) {
        _initialPending = false;
        unawaited(_seek(close));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    setState(() {
      _foreground = foreground;
      if (!_foreground) {
        if (_playing || _playbackSeek) _manualResume = true;
        _stopPlayback();
      }
    });
    // A response crossing suspension cannot publish a cursor, even for
    // manual seeks. Only an undispatched initial selection may start on resume.
    if (!foreground && _busy) _cancel();
    if (foreground && _initialPending) _openInitialClose();
  }

  void _stopPlayback() {
    _playbackTimer?.cancel();
    _playbackTimer = null;
    _playing = false;
  }

  void _schedulePlayback() {
    _playbackTimer?.cancel();
    _playbackTimer = null;
    final driver = widget.driver;
    if (!_foreground || !_playing || _busy || !_visible) return;
    final next = preview34NextPlaybackClose(
      displayedClose: _rows.last.closeUtcMs,
      step: driver.durationMs,
      sealedThrough: driver.sealedThroughMs,
      stop: _playbackStop,
    );
    if (next == null) {
      setState(_stopPlayback);
      return;
    }
    final generation = _generation;
    _playbackTimer = Timer(Duration(milliseconds: 1000 ~/ _speed), () {
      _playbackTimer = null;
      if (!mounted ||
          !_foreground ||
          !_playing ||
          _busy ||
          generation != _generation ||
          !identical(driver, widget.driver)) {
        return;
      }
      // Schedule only after the previous verified seek has finished. Never
      // skip ahead to make up for a slow read, failed page, or archive gap.
      unawaited(_seek(next, fromPlayback: true, adjacent: true));
    });
  }

  void _togglePlayback() {
    if (!_foreground) return;
    if (_playing) {
      // An explicit pause owns the frame already on screen. Retire an
      // in-flight autoplay step before it can replace that verified frame.
      if (_busy && _playbackSeek) {
        _cancel();
      } else {
        setState(_stopPlayback);
      }
      return;
    }
    setState(() {
      _manualResume = false;
      _playing = true;
    });
    _schedulePlayback();
  }

  void _changeSpeed() {
    setState(
      () => _speed = _speeds[(_speeds.indexOf(_speed) + 1) % _speeds.length],
    );
    _schedulePlayback();
  }

  Future<void> _seek(
    int closeUtcMs, {
    bool persist = false,
    bool fromPlayback = false,
    bool adjacent = false,
    bool reopen = false,
  }) async {
    if (!_foreground || _busy || _retiring) return;
    final driver = widget.driver;
    final previous = _visible ? _rows.last.closeUtcMs : null;
    if (reopen && (previous == null || closeUtcMs > previous ||
        driver is! Preview34CheckpointReopenDriver ||
        !(driver as Preview34CheckpointReopenDriver).canReopenCheckpoint)) return;
    final stamp = ++_generation;
    final preserveSave =
        persist && _visible && _rows.last.closeUtcMs == closeUtcMs;
    driver.cancel();
    setState(() {
      if (!fromPlayback) _stopPlayback();
      // A strictly forward read can retain the last verified prefix.
      // Rewinds must hide those candles before dispatch.
      if (!reopen && !preserveSave && (!_visible || _rows.last.closeUtcMs >= closeUtcMs)) {
        _visible = false;
      }
      _busy = true;
      _playbackSeek = fromPlayback;
      _saving = preserveSave;
      _saveFailed = _failed = _reopenFailed = _compareFailed = false;
      _comparison = null;
      _reopening = reopen;
      _target = closeUtcMs;
    });
    try {
      final result = reopen
          ? await (driver as Preview34CheckpointReopenDriver).reopenLatestCheckpoint(closeUtcMs)
          : adjacent && previous != null &&
              (closeUtcMs - previous).abs() == driver.durationMs &&
              driver is Preview34AdjacentStrategyReplayDriver
          ? await (driver as Preview34AdjacentStrategyReplayDriver)
              .stepVerified(previous, forward: closeUtcMs > previous)
          : driver is Preview34VerifiedStrategyReplayDriver
          ? await driver.readVerified(closeUtcMs, persist: persist)
          : await driver.read(closeUtcMs);
      // A canceled or superseded worker completion has no authority to
      // consume CPU walking the returned page, even for a manual seek.
      if (!mounted || stamp != _generation || !identical(driver, widget.driver)) {
        return;
      }
      final actualClose = reopen && result.isNotEmpty ? result.last.closeUtcMs : closeUtcMs;
      if (reopen && (result.isEmpty || actualClose > closeUtcMs)) {
        throw const FormatException('Reopened Replay exceeds the selected close');
      }
      final rows = verifyPreview34DeepReplayPage(
        result,
        closeUtcMs: actualClose,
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
        _outcome = driver is Preview34VerifiedStrategyReplayDriver
            ? driver.outcome
            : null;
        _visible = true;
        _target = actualClose;
        _saveFailed = preserveSave && _outcome?.checkpointSaved != true;
        _busy = _saving = _reopening = _playbackSeek = false;
      });
      _schedulePlayback();
    } catch (_) {
      if (mounted && stamp == _generation && identical(driver, widget.driver)) {
        setState(() {
          _stopPlayback();
          // A failed or missing response cannot replace the displayed
          // verified prefix. Rewinds already hid their later frame.
          _busy = _saving = _reopening = _playbackSeek = false;
          _saveFailed = preserveSave;
          _failed = !preserveSave && !reopen;
          _reopenFailed = reopen;
          if (reopen) _target = previous;
        });
      }
    } finally {
      if (mounted &&
          _retiring &&
          stamp + 1 == _generation &&
          identical(driver, widget.driver)) {
        _finishRetirement();
      }
    }
  }

  Future<void> _compare(int displayedClose) async {
    final driver = widget.driver;
    if (!_foreground || _busy || _retiring || !_visible ||
        _rows.last.closeUtcMs != displayedClose ||
        driver is! Preview34CheckpointComparisonDriver ||
        !(driver as Preview34CheckpointComparisonDriver).canCompareCheckpoint) return;
    final stamp = ++_generation;
    setState(() {
      _stopPlayback();
      _busy = _comparing = true;
      _comparison = null;
      _compareFailed = false;
    });
    try {
      final comparison = await (driver as Preview34CheckpointComparisonDriver)
          .compareCheckpoint(displayedClose);
      if (!mounted || stamp != _generation || !identical(driver, widget.driver)) return;
      final earlier = comparison.checkpoint.closeUtcMs;
      final step = driver.durationMs;
      if (comparison.displayed.closeUtcMs != displayedClose ||
          step <= 0 || earlier < 0 || earlier >= displayedClose ||
          (displayedClose - earlier) % step != 0 ||
          (driver is Preview34BoundedDeepReplayDriver &&
              earlier - step < driver.firstOpenUtcMs)) {
        throw const FormatException('Unverified comparison window');
      }
      setState(() => _comparison = comparison);
    } catch (_) {
      if (mounted && stamp == _generation && identical(driver, widget.driver)) {
        setState(() => _compareFailed = true);
      }
    } finally {
      if (mounted && identical(driver, widget.driver)) {
        if (stamp == _generation) {
          setState(() => _busy = _comparing = false);
        } else if (_retiring && stamp + 1 == _generation) {
          _finishRetirement();
        }
      }
    }
  }

  void _finishRetirement() {
    setState(() => _retiring = false);
    if (_initialPending) _openInitialClose();
  }

  void _cancel() {
    if (!_busy) return;
    _generation++;
    widget.driver.cancel();
    setState(() {
      _stopPlayback();
      if (_visible) _target = _rows.last.closeUtcMs;
      _busy = _saving = _saveFailed = _reopening = _reopenFailed =
          _comparing = _compareFailed = _playbackSeek = false;
      // The native worker may still hold the session until its outstanding
      // call retires. Do not let a new seek race that disposal.
      _retiring = true;
      _failed = false;
    });
  }

  int? get _recoverableClose {
    if (_visible || _rows.isEmpty || _busy || _target == null) return null;
    final lastVerified = _rows.last.closeUtcMs;
    // A retry of that exact close already has its own action.
    return lastVerified != _target ? lastVerified : null;
  }

  void _recoverLastVerified() {
    final close = _recoverableClose;
    if (close == null || !_foreground || _retiring || _choosing) return;
    // Do not reveal cached candles from before an incomplete rewind.
    // The old UTC close is only a target for a new verified read.
    unawaited(_seek(close));
  }

  Future<void> _pickDate({bool reopen = false, bool playbackStop = false}) async {
    if (!_foreground || _choosing || _busy || _retiring) return;
    final driver = widget.driver;
    final generation = _generation;
    final visibleClose = _visible ? _rows.last.closeUtcMs : null;
    if (playbackStop && (visibleClose == null ||
        preview34NextPlaybackClose(displayedClose: visibleClose,
          step: driver.durationMs, sealedThrough: driver.sealedThroughMs) == null)) return;
    if (reopen && (visibleClose == null || driver is! Preview34CheckpointReopenDriver ||
        !(driver as Preview34CheckpointReopenDriver).canReopenCheckpoint)) return;

    if (_playing) setState(_stopPlayback);
    _choosing = true;
    try {
      final target = await showPreview34HistoryJump(
        context,
        interval: driver.interval,
        checkpointCeiling: reopen,
        playbackStop: playbackStop,
        initialOpenUtcMs: playbackStop ? (_playbackStop == null
            ? visibleClose : _playbackStop! - driver.durationMs)
            : _visible ? _rows.last.openUtcMs : null,
        firstOpenUtcMs: playbackStop ? visibleClose
            : driver is Preview34BoundedDeepReplayDriver
            ? driver.firstOpenUtcMs
            : null,
        clock: () => DateTime.fromMillisecondsSinceEpoch(
          reopen ? visibleClose! : driver.sealedThroughMs,
          isUtc: true,
        ),
      );
      if (mounted &&
          generation == _generation &&
          identical(driver, widget.driver) &&
          target != null && _foreground) {
        if (playbackStop) {
          final stop = preview34PlaybackStop(
            requestedClose: target.closeUtcMs, displayedClose: visibleClose!,
            step: driver.durationMs, sealedThrough: driver.sealedThroughMs,
          );
          if (stop != null) setState(() => _playbackStop = stop);
        } else {
          unawaited(_seek(target.closeUtcMs, reopen: reopen));
        }
      }
    } finally {
      _choosing = false;
    }
  }

  @override
  void didUpdateWidget(covariant Preview34DeepReplayPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    final replaced = !identical(oldWidget.driver, widget.driver);
    if (replaced || oldWidget.initialCloseUtcMs != widget.initialCloseUtcMs) {
      // One worker must drain before reuse. Several updates during retirement
      // replace only the desired close and preserve the retiring call's stamp.
      if (replaced) {
        _generation++;
        _retiring = false;
        oldWidget.driver.close();
      } else if (_busy) {
        _cancel();
      } else if (!_retiring) {
        _generation++;
      }
      _stopPlayback();
      _rows = const [];
      _chart = null;
      _outcome = null;
      _target = _playbackStop = null;
      _manualResume = false;
      _busy = _failed = _visible = _saving = _saveFailed =
          _reopenFailed = _reopening = _comparing = _compareFailed =
              _playbackSeek = false;
      _comparison = null;
      _openInitialClose();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _stopPlayback();
    widget.driver.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final driver = widget.driver;
    String l(String ar, String en) => previewLabel(context, ar, en);
    final requested = _target;
    final position = _visible ? _rows.last.closeUtcMs : null;
    final strategy =
        driver is Preview34VerifiedStrategyReplayDriver ? driver : null;
    final canConfirmCheckpoint = strategy is Preview34CheckpointConfirmationDriver &&
        (strategy as Preview34CheckpointConfirmationDriver).canConfirmCheckpoint;
    final canReopenCheckpoint = driver is Preview34CheckpointReopenDriver &&
        (driver as Preview34CheckpointReopenDriver).canReopenCheckpoint;
    String comparisonUtc(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
        .toIso8601String().substring(0, 16).replaceFirst('T', ' ');
    final verified = _visible ? _outcome : null;
    final step = driver.durationMs;
    final firstOpen =
        driver is Preview34BoundedDeepReplayDriver ? driver.firstOpenUtcMs : 0;
    final canStep =
        _foreground && _visible && !_busy && !_retiring && !_playing;
    final canPlay = _foreground &&
        _visible &&
        !_busy &&
        !_retiring &&
        position != null &&
        preview34NextPlaybackClose(displayedClose: position,
            step: step, sealedThrough: driver.sealedThroughMs,
            stop: _playbackStop) != null;
    final canSetStop = canStep && position != null &&
        preview34NextPlaybackClose(displayedClose: position,
            step: step, sealedThrough: driver.sealedThroughMs) != null;
    String transportStatus() {
      if (!_foreground) return l('متوقف في الخلفية', 'Paused in background');
      if (_retiring) return l('جارٍ إيقاف الطلب…', 'Stopping seek…');
      if (_comparing) return l('جارٍ التحقق من المقارنة…', 'Checking checkpoint comparison…');
      if (_compareFailed) return l('تعذّرت مقارنة نقطة سابقة موثقة', 'No earlier verified comparison');
      if (_reopening) return l('جارٍ فتح نقطة محفوظة…', 'Reopening checkpoint…');
      if (_reopenFailed) return l('لم تُفتح نقطة موثّقة', 'No verified checkpoint reopened');
      if (_saving) return l('جارٍ حفظ النقطة…', 'Saving checkpoint…');
      if (_busy) return l('جارٍ التحقق من الموضع…', 'Verifying Replay position…');
      if (_failed) {
        if (position == null) {
          return l('تعذّر التحقق · لا شموع معروضة',
            'Seek failed · no candles shown');
        }
        return l('تعذّر الانتقال · الموضع السابق الموثّق',
            'Seek failed · showing the last verified position');
      }
      if (_playing) return l('قيد التشغيل', 'Playing');
      if (position == null) return l('بانتظار اختيار البداية', 'Choose a start');
      if (_playbackStop != null && position >= _playbackStop!) {
        return l('بلغ حد التشغيل', 'Playback stop reached');
      }
      if (position >= driver.sealedThroughMs) {
        return l('بلغ نهاية الأرشيف', 'Archive end reached');
      }
      if (_manualResume) return l('استأنف يدويًا', 'Tap Play');
      return l('متوقف مؤقتًا', 'Paused');
    }

    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          PreviewRow(
            title: strategy == null
                ? l('Replay التاريخي · Binance', 'Historical Replay · Binance')
                : l(
                    'Replay الاستراتيجية الموثّق',
                    'Verified archive strategy Replay',
                  ),
            subtitle: strategy == null
                ? l(
                    'شموع Binance مغلقة فقط · دون نتائج استراتيجيات',
                    'Closed Binance candles only · no strategy results',
                  )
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
                // Keep the drawing subtree mounted. Hide it if a seek can
                // no longer display its previously verified causal prefix.
                Offstage(
                  offstage: !_visible,
                  child: TickerMode(
                    key: const Key('preview34-deep-replay-frame-ticker'),
                    enabled: _visible && _foreground,
                    child: ExcludeFocus(
                      excluding: !_visible || !_foreground,
                      child: RepaintBoundary(child: _pageChart(driver.seriesIdentity)),
                    ),
                  ),
                ),
                if (!_visible)
                  Center(
                    child: Text(
                      _retiring
                          ? l('بانتظار إغلاق طلب Replay…',
                              'Waiting for Replay to stop…')
                          : _busy
                              ? l(
                                  'التحقق من الشموع المغلقة…',
                                  'Verifying closed candles…',
                                )
                              : _failed
                                  ? l(
                                      'تعذر التحقق من الموضع. لم تُعرض شموع بديلة.',
                                      'Position could not be verified. No fallback candles shown.',
                                    )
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
              trailing: SizedBox(
                width: 132,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _saving
                          ? l('جارٍ الحفظ…', 'Saving…')
                          : _retiring
                              ? l('إيقاف الحفظ…', 'Stopping save…')
                              : _saveFailed
                                  ? l('لم تُحفظ النقطة', 'Point not saved')
                                  : verified.checkpointSaved && canConfirmCheckpoint
                                      ? l('تم الحفظ', 'Point saved')
                                      : verified.anchor == null
                                          ? l('من بداية الأرشيف',
                                              'From archive start')
                                          : l('من نقطة محفوظة',
                                              'From checkpoint'),
                      key: const Key('preview34-strategy-replay-anchor'),
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ),
          if (_comparison case final comparison?) ...[
            PreviewRow(
              key: const ValueKey('preview34-replay-equity-comparison'),
              title: l('حقوق المحاكاة عند النقطة: ${comparison.checkpoint.equity}',
                  'Saved paper equity: ${comparison.checkpoint.equity}'),
              subtitle: '${comparisonUtc(comparison.checkpoint.closeUtcMs)} UTC',
            ),
            PreviewRow(
              key: const ValueKey('preview34-replay-equity-comparison-displayed'),
              title: l('حقوق المحاكاة عند الإغلاق المعروض: ${comparison.displayed.equity}',
                  'Displayed paper equity: ${comparison.displayed.equity}'),
              subtitle: '${comparisonUtc(comparison.displayed.closeUtcMs)} UTC',
            ),
          ],
          // Keep one status line allocated before, during and after seeks:
          // the first verification must not pull the chart upward.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  flex: 3,
                  child: Text(
                    position == null
                        ? l('لا موضع موثّق بعد', 'No verified position')
                        : '${DateTime.fromMillisecondsSinceEpoch(position, isUtc: true).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC',
                    key: const Key('preview34-deep-replay-close'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: position == null ? null : TextDirection.ltr,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 2,
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      transportStatus(),
                      key: const Key('preview34-deep-replay-transport-status'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          LayoutBuilder(builder: (context, constraints) {
            final controls = <Widget>[
              PreviewAction(
                key: const Key('preview34-deep-replay-date'),
                icon: Icons.calendar_today_outlined,
                label: l('اختر تاريخ Replay', 'Choose Replay date'),
                onPressed: !_foreground || _busy || _retiring
                    ? null
                    : () => unawaited(_pickDate()),
              ),
              PreviewAction(
                key: const Key('preview34-deep-replay-back'),
                icon: Icons.skip_previous,
                label: l('الشمعة السابقة', 'Previous candle'),
                onPressed: canStep &&
                        position != null &&
                        position >= firstOpen + step * 2
                    ? () => unawaited(_seek(position - step, adjacent: true))
                    : null,
              ),
              PreviewAction(
                key: const Key('preview34-deep-replay-next'),
                icon: Icons.skip_next,
                label: l('الشمعة التالية', 'Next candle'),
                onPressed: canStep &&
                        position != null &&
                        position + step <= driver.sealedThroughMs
                    ? () => unawaited(_seek(position + step, adjacent: true))
                    : null,
              ),
              PreviewAction(
                key: const Key('preview34-deep-replay-play'),
                icon: _playing ? Icons.pause : Icons.play_arrow,
                label: _playing
                    ? l('إيقاف التشغيل مؤقتًا', 'Pause playback')
                    : _manualResume
                        ? l('استئناف Replay', 'Resume Replay')
                        : l('تشغيل Replay', 'Play Replay'),
                onPressed: _playing || canPlay ? _togglePlayback : null,
              ),
              PreviewAction(
                key: const Key('preview34-deep-replay-speed'),
                label: l(
                  'سرعة التشغيل $_speed×',
                  'Playback speed $_speed×',
                ),
                visibleLabel: '$_speed×',
                showLabel: true,
                onPressed: _changeSpeed,
              ),
            ];
            final extra = _busy
                ? PreviewAction(
                    key: const Key('preview34-deep-replay-cancel'),
                    icon: Icons.close,
                    label: l('إلغاء الانتقال', 'Cancel seek'),
                    onPressed: _cancel,
                  )
                : (!_visible || _failed) && requested != null
                    ? PreviewAction(
                        key: const Key('preview34-deep-replay-retry'),
                        icon: Icons.refresh,
                        label: l('إعادة المحاولة', 'Retry seek'),
                        onPressed: !_foreground || _retiring
                            ? null
                            : () => unawaited(_seek(requested)),
                      )
                    : canConfirmCheckpoint && canStep && position != null
                        ? PreviewAction(
                            key: const Key('preview34-strategy-replay-save'),
                            icon: verified?.checkpointSaved == true
                                ? Icons.check
                                : Icons.save_outlined,
                            label: l(
                              'احفظ إطار Replay المطابق',
                              'Save exact Replay frame',
                            ),
                            onPressed: verified?.checkpointSaved == true
                                ? null
                                : () =>
                                    unawaited(_seek(position, persist: true)),
                          )
                        : const SizedBox(width: 44, height: 44);
            final reopenAction = canReopenCheckpoint && canStep && position != null
                ? PreviewAction(
                    key: const Key('preview34-strategy-replay-reopen'),
                    icon: Icons.history,
                    label: l('افتح آخر نقطة حتى الإغلاق المعروض', 'Reopen at or before shown close'),
                    showLabel: true,
                    onPressed: () => unawaited(_seek(position, reopen: true)),
                  )
                : null;
            final compareAction = driver is Preview34CheckpointComparisonDriver &&
                (driver as Preview34CheckpointComparisonDriver).canCompareCheckpoint &&
                canStep && position != null
                ? PreviewAction(
                    key: const Key('preview34-strategy-replay-compare'),
                    icon: Icons.compare_arrows,
                    label: l('قارن حقوق المحاكاة بنقطة سابقة', 'Compare paper equity with checkpoint'),
                    showLabel: true,
                    onPressed: () => unawaited(_compare(position)),
                  )
                : null;
            final narrow = constraints.maxWidth < 280;
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  ...controls,
                  if (!narrow) extra,
                ],
              ),
              if (narrow) Center(child: extra),
              if (reopenAction != null)
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 6,
                  children: [
                    reopenAction,
                    PreviewAction(
                      key: const Key('preview34-strategy-replay-reopen-date'),
                      icon: Icons.event,
                      label: l('افتح نقطة سابقة حسب التاريخ', 'Reopen an earlier point by date'),
                      showLabel: true,
                      onPressed: () => unawaited(_pickDate(reopen: true)),
                    ),
                  ],
                ),
              // Reserve the controls while the verified candle remains visible;
              // disabling an action during a seek must not resize the chart.
              if (position != null || _playbackStop != null)
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PreviewAction(
                      key: const Key('preview34-replay-set-stop'),
                      label: l('تحديد إغلاق التوقف', 'Set playback stop'),
                      showLabel: true,
                      icon: Icons.flag_outlined,
                      onPressed: canSetStop
                          ? () => unawaited(_pickDate(playbackStop: true)) : null,
                    ),
                    if (_playbackStop case final stop?) ...[
                      Text(
                        position != null && position >= stop
                            ? l('التوقف عند ${comparisonUtc(stop)} UTC · بلغ الحد',
                                'Stop at ${comparisonUtc(stop)} UTC · reached')
                            : l('التوقف عند ${comparisonUtc(stop)} UTC',
                                'Stop at ${comparisonUtc(stop)} UTC'),
                        key: const Key('preview34-replay-stop-status'),
                      ),
                      PreviewAction(
                        key: const Key('preview34-replay-clear-stop'),
                        label: l('إزالة حد التشغيل', 'Clear playback stop'),
                        icon: Icons.clear,
                        onPressed: canStep
                            ? () => setState(() => _playbackStop = null) : null,
                      ),
                    ],
                  ],
                ),
              if (_recoverableClose case final close?) ...[
                PreviewAction(
                  key: const Key('preview34-replay-recover-verified'),
                  icon: Icons.history,
                  label: l('أعد التحقق من آخر إغلاق موثّق',
                      'Reverify last displayed close'),
                  showLabel: true,
                  onPressed: _foreground && !_retiring
                      ? _recoverLastVerified : null,
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(10, 0, 10, 4),
                  child: Text(
                    l('هدف الاستعادة: ${comparisonUtc(close)} UTC',
                        'Recovery target: ${comparisonUtc(close)} UTC'),
                    key: const Key('preview34-replay-recovery-target'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: PreviewPalette.of(context).muted),
                  ),
                ),
              ],
              if (compareAction != null) Center(child: compareAction),
            ]);
          }),
        ],
      ),
    );
  }
}
