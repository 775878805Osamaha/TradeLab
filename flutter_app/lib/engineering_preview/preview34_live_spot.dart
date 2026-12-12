import 'package:flutter/material.dart';

import '../data/market_api.dart';
import 'preview34_closed_candles.dart';
import 'preview34_live_candles.dart';
import 'preview34_ui.dart';

/// Live label is a separate opt-in Preview lane; no shaping color/overlay can
/// accidentally make an unconfirmed price part of the Pine history.
class Preview34LiveSpot extends StatefulWidget {
  const Preview34LiveSpot({
    super.key,
    required this.pair,
    required this.initialClosed,
    required this.onClosed,
    required this.onRecover,
  });

  final Preview34LivePair pair;
  final List<MarketBar> initialClosed;
  final void Function(List<MarketBar>) onClosed;
  final void Function(int) onRecover;

  @override
  State<Preview34LiveSpot> createState() => _Preview34LiveSpotState();
}

class _Preview34LiveSpotState extends State<Preview34LiveSpot>
    with WidgetsBindingObserver {
  final _rest = Preview34ClosedCandles();
  late final _feed = Preview34LiveCandles(
    pair: widget.pair,
    loadSnapshot: () => _rest.load(widget.pair.symbol, widget.pair.interval),
    cancelSnapshot: _rest.cancel,
    report: (value) {
      if (!mounted) return;
      setState(() => _view = value);
      final recovered = value.recoveryMs;
      if (recovered != null) widget.onRecover(recovered);
      final closed = value.closed;
      if (closed != null) widget.onClosed(closed);
    },
  );

  Preview34LiveState? _view;
  bool _foreground = false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground = binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    binding.addPostFrameCallback((info) {
      if (mounted && _foreground && _view == null) {
        _feed.start(verifiedClosed: widget.initialClosed);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next = state == AppLifecycleState.resumed;
    if (_foreground == next) return;
    _foreground = next;
    if (!next) {
      _feed.pause();
      setState(() => _view = null);
      return;
    }
    // App resume always revalidates history, never reuses the visible price.
    _feed.start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _feed.stop();
    _rest.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quote = _view?.quote;
    final newerThanChart = quote != null &&
        quote.bar.timestamp >= widget.initialClosed.last.timestamp;
    final l = (String ar, String en) => previewLabel(context, ar, en);
    final status = newerThanChart
        ? l('Binance مباشر', 'Binance live')
        : _view?.status == Preview34LiveStatus.stale
            ? l('البث غير متاح · التاريخ فقط',
                'Feed unavailable · history only')
            : l('جارٍ التحقق من البث', 'Verifying live feed');
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 12, end: 12, bottom: 4),
      child: Row(children: [
        Expanded(
            child: Text(status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, color: PreviewPalette.of(context).muted))),
        if (newerThanChart)
          Text(quote.bar.candle.close.toStringAsFixed(2),
              textDirection: TextDirection.ltr,
              style: TextStyle(
                  fontSize: 13, color: PreviewPalette.of(context).ink)),
      ]),
    );
  }
}
