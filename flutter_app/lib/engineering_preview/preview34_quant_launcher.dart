import 'package:flutter/widgets.dart';

import 'preview34_closed_candles.dart' show preview34Timeframes;

enum PreviewQuantLaunch { opened, unavailable, noStrategy, busy }

/// Binance Spot archive request. Structural compatibility is not coverage.
final class PreviewQuantResearchScope {
  const PreviewQuantResearchScope(this.symbol, this.interval);
  static const symbols = ['BTCUSDT', 'ETHUSDT'];
  static Iterable<String> get intervals => preview34Timeframes.keys;
  final String symbol, interval;
  int? get timeframeMs {
    final minutes = preview34Timeframes[interval];
    return symbols.contains(symbol) && minutes != null ? minutes * 60000 : null;
  }
}

typedef PreviewQuantOpen = Future<PreviewQuantLaunch> Function(
  BuildContext,
  PreviewQuantResearchScope,
  bool Function(),
);

typedef PreviewQuantOpenHistory = Future<PreviewQuantLaunch> Function(
  BuildContext,
  bool Function(),
);

/// Dispatches to the single chart session owner; has no worker authority.
final class PreviewQuantNativeLauncher {
  PreviewQuantOpen? _open;
  PreviewQuantOpenHistory? _history;
  bool _opening = false;
  Object? _owner;

  bool get hasSavedRuns => _history != null;

  void Function() attach(PreviewQuantOpen open,
      {PreviewQuantOpenHistory? openHistory}) {
    if (_open != null) throw StateError('Research launcher already attached');
    final owner = Object();
    _owner = owner;
    _open = open;
    _history = openHistory;
    return () {
      if (!identical(_owner, owner)) return;
      _owner = null;
      _open = null;
      _history = null;
    };
  }

  Future<PreviewQuantLaunch> openResearch(
    BuildContext context,
    PreviewQuantResearchScope scope,
    bool Function() current,
  ) async {
    final open = _open;
    if (open == null || scope.timeframeMs == null) {
      return PreviewQuantLaunch.unavailable;
    }
    return _invoke(context, current, (owned) => open(context, scope, owned));
  }

  Future<PreviewQuantLaunch> openSavedRuns(
      BuildContext context, bool Function() current) async {
    final open = _history;
    if (open == null) return PreviewQuantLaunch.unavailable;
    return _invoke(context, current, (owned) => open(context, owned));
  }

  Future<PreviewQuantLaunch> _invoke(
    BuildContext context,
    bool Function() current,
    Future<PreviewQuantLaunch> Function(bool Function()) action,
  ) async {
    if (_opening) return PreviewQuantLaunch.busy;
    if (!context.mounted || !current()) return PreviewQuantLaunch.unavailable;
    final owner = _owner;
    _opening = true;
    try {
      return await action(
          () => identical(_owner, owner) && context.mounted && current());
    } finally {
      _opening = false;
    }
  }
}
