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

/// Dispatches to the single chart session owner; has no worker authority.
final class PreviewQuantNativeLauncher {
  PreviewQuantOpen? _open;
  bool _opening = false;
  Object? _owner;

  void Function() attach(PreviewQuantOpen open) {
    if (_open != null) throw StateError('Research launcher already attached');
    final owner = Object();
    _owner = owner;
    _open = open;
    return () {
      if (!identical(_owner, owner)) return;
      _owner = null;
      _open = null;
    };
  }

  Future<PreviewQuantLaunch> openResearch(
    BuildContext context,
    PreviewQuantResearchScope scope,
    bool Function() current,
  ) async {
    if (_opening) return PreviewQuantLaunch.busy;
    final open = _open;
    if (open == null ||
        scope.timeframeMs == null ||
        !context.mounted ||
        !current()) return PreviewQuantLaunch.unavailable;
    final owner = _owner;
    _opening = true;
    try {
      return await open(
        context,
        scope,
        () => identical(_owner, owner) && current(),
      );
    } finally {
      _opening = false;
    }
  }
}
