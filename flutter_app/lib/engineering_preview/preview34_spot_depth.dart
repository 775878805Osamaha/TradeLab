import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../data/tradelab_data.dart';
import 'preview34_market_table.dart';
import 'preview34_spot_ticker_feed.dart';
import 'preview34_spot_ticker_wire.dart';
import 'preview34_ui.dart';

typedef DepthLevel = ({BigInt price, BigInt size});
typedef DepthFrame = ({int sequence, int received, List<DepthLevel> bids, List<DepthLevel> asks});

/// Binance partial depth messages replace the whole visible ladder. IDs are
/// not contiguous deltas. Never splice these samples into a diff-depth book.
class ObservedSpotDepth {
  ObservedSpotDepth(this.symbol);
  final String symbol;
  static const maxSilence = 4000;
  static final unit = BigInt.from(100000000);
  final _frames = <DepthFrame>[];
  int _high = 0;

  static BigInt _amount(Object? value) {
    if (value is! String || !RegExp(r'^[0-9]{1,18}(?:\.[0-9]{1,8})?$').hasMatch(value)) {
      throw const FormatException('unexpected precision');
    }
    final parts = value.split('.');
    final n = BigInt.parse(parts.first) * unit +
        (parts.length == 1 ? BigInt.zero : BigInt.parse(parts.last.padRight(8, '0')));
    if (n <= BigInt.zero) throw const FormatException('nonpositive level');
    return n;
  }

  static String decimal(BigInt n) {
    final fraction = (n.abs() % unit).toString().padLeft(8, '0').replaceFirst(RegExp(r'0+$'), '');
    return '${n.isNegative ? '-' : ''}${n.abs() ~/ unit}${fraction.isEmpty ? '' : '.$fraction'}';
  }

  static List<DepthLevel> _side(Object? rows, bool bid) {
    if (rows is! List || rows.isEmpty || rows.length > 20) throw const FormatException('depth');
    final levels = <DepthLevel>[];
    for (final row in rows) {
      if (row is! List || row.length != 2) throw const FormatException('level');
      final price = _amount(row[0]);
      if (levels.isNotEmpty && (bid ? price >= levels.last.price : price <= levels.last.price)) {
        throw const FormatException('unordered levels');
      }
      levels.add((price: price, size: _amount(row[1])));
    }
    return List.unmodifiable(levels);
  }

  // Exchange ordering is nearest quote first for each side.
  static List<BigInt> cumulative(List<DepthLevel> levels) {
    var running = BigInt.zero;
    return [for (final level in levels) running += level.size];
  }

  void disconnect() => _frames.clear();

  bool accept(Object? message, int now) {
    try {
      if (message is! String ||
          message.length > Preview34TickerPlan.maxEventBytes ||
          now < 0) throw const FormatException('size');
      final envelope = jsonDecode(message);
      if (envelope is! Map || envelope.length != 2 ||
          envelope['stream'] != '${symbol.toLowerCase()}@depth20') throw const FormatException('market');
      final data = envelope['data'];
      if (data is! Map || data.length != 3) throw const FormatException('snapshot only');
      final id = data['lastUpdateId'];
      if (id is! int || id <= 0 || id < _high) throw const FormatException('sequence');
      final bids = _side(data['bids'], true), asks = _side(data['asks'], false);
      if (bids.first.price >= asks.first.price) throw const FormatException('crossed');
      final prior = _frames.lastOrNull;
      if (prior != null && now < prior.received) throw const FormatException('clock');
      if (id == _high) {
        if (prior != null && (!_same(bids, prior.bids) || !_same(asks, prior.asks))) {
          throw const FormatException('conflicting snapshot');
        }
        return false;
      }
      if (prior != null && now - prior.received >= maxSilence) disconnect();
      _frames.add((sequence: id, received: now, bids: bids, asks: asks));
      _high = id;
      if (_frames.length > 120) _frames.removeAt(0);
      return true;
    } on Object {
      disconnect();
      rethrow;
    }
  }

  static bool _same(List<DepthLevel> a, List<DepthLevel> b) =>
      a.length == b.length && a.indexed.every((p) => p.$2 == b[p.$1]);

  List<DepthFrame> through(int now) {
    final visible = _frames.where((frame) => frame.received <= now).toList(growable: false);
    if (visible.isEmpty || now - visible.last.received >= maxSilence) return const [];
    return List.unmodifiable(visible);
  }
}

class Preview34SpotDepth extends StatefulWidget {
  const Preview34SpotDepth({super.key, required this.symbol, required this.current,
      this.open = openPreviewTickerSocket});
  final TradeSymbol symbol;
  final bool Function() current;
  final PreviewTickerOpener open;

  @override
  State<Preview34SpotDepth> createState() => _SpotDepthState();
}

class _SpotDepthState extends State<Preview34SpotDepth> with WidgetsBindingObserver {
  late ObservedSpotDepth book;
  final clock = Stopwatch()..start();
  Completer<void>? lease;
  PreviewTickerSocket? socket;
  StreamSubscription<Object?>? subscription;
  Timer? watchdog, silence, retry;
  final scroll = ScrollController();
  int attempts = 0;
  bool manualOnly = false;
  bool paused = false, failed = false, cumulative = false;
  DateTime? availableUtc;
  bool get active => mounted && !paused && widget.symbol.admittedPublicSpotFeed &&
      widget.current() && widget.symbol.code == book.symbol;
  String t(String ar, String en) => previewLabel(context, ar, en);

  @override
  void initState() {
    super.initState();
    book = ObservedSpotDepth(widget.symbol.code);
    WidgetsBinding.instance.addObserver(this);
    final initial = WidgetsBinding.instance.lifecycleState;
    paused = initial != null && initial != AppLifecycleState.resumed;
    if (!paused) unawaited(connect());
  }

  @override
  void didUpdateWidget(covariant Preview34SpotDepth oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = widget.symbol.code != book.symbol;
    if (!changed &&
        oldWidget.symbol.admittedPublicSpotFeed == widget.symbol.admittedPublicSpotFeed) {
      return;
    }
    // Revoke the old socket before the new market can render. Re-admitting
    // the same symbol retains the high-water mark across this interruption.
    retire();
    if (changed) book = ObservedSpotDepth(widget.symbol.code);
    failed = manualOnly;
    if (active && !manualOnly) unawaited(connect());
  }

  void retire() {
    lease?.complete();
    lease = null;
    watchdog?.cancel();
    silence?.cancel();
    retry?.cancel();
    unawaited(subscription?.cancel().catchError((Object _) {}));
    subscription = null;
    unawaited(socket?.close().catchError((Object _) {}));
    socket = null;
    book.disconnect();
    availableUtc = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    paused = state != AppLifecycleState.resumed;
    retire();
    if (mounted) setState(() {});
    if (active) unawaited(connect());
  }

  Future<void> connect() async {
    retire();
    if (!active || manualOnly) return;
    final ticket = lease = Completer<void>();
    bool owns() => active && identical(ticket, lease);
    void lost([Object? error]) {
      if (!identical(ticket, lease)) return;
      retire();
      if (!mounted) return;
      setState(() => failed = true);
      // Foreground transitions are not consent to retry a provider refusal.
      manualOnly = attempts >= 3 ||
          (error is PreviewSpotFailure && error.requiresManualRetry);
      if (!active || manualOnly) return;
      retry = Timer(Duration(seconds: 2 << attempts++), () => unawaited(connect()));
    }
    try {
      // Revoke the transport while DNS/TLS is pending, before any book exists.
      watchdog = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!owns()) lost();
      });
      silence = Timer(const Duration(seconds: 12), lost);
      final opened = await widget.open(Preview34TickerPlan.depth(widget.symbol), ticket.future);
      if (!owns()) {
        await opened.close();
        return;
      }
      watchdog?.cancel();
      socket = opened;
      int? stableSince;
      var deadline = clock.elapsedMilliseconds + ObservedSpotDepth.maxSilence;
      void armSilenceLimit() {
        silence?.cancel();
        final remaining = deadline - clock.elapsedMilliseconds;
        silence = Timer(Duration(milliseconds: remaining), () => lost());
      }
      armSilenceLimit();
      watchdog = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!owns() || clock.elapsedMilliseconds >= deadline) lost();
      });
      subscription = opened.messages.listen((event) {
        if (!owns()) return lost();
        try {
          final now = clock.elapsedMilliseconds;
          if (now >= deadline) return lost();
          final first = book.through(now).isEmpty;
          if (!book.accept(event, now)) return;
          if (first) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!owns() || !scroll.hasClients) return;
              final position = scroll.position;
              final spread = book.through(clock.elapsedMilliseconds).lastOrNull;
              if (spread == null) return;
              scroll.jumpTo((spread.asks.length * 32 - position.viewportDimension / 2)
                  .clamp(0.0, position.maxScrollExtent).toDouble());
            });
          }
          availableUtc = DateTime.now().toUtc();
          // A duplicate never extends freshness or replenishes retries.
          final start = stableSince ??= now;
          if (now - start >= 30000) attempts = 0;
          deadline = now + ObservedSpotDepth.maxSilence;
          armSilenceLimit();
          setState(() => failed = false);
        } on Object catch (e) {
          lost(e);
        }
      }, onError: (Object e) => lost(e), onDone: lost);
    } on Object catch (error) {
      lost(error);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    retire();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frames = active ? book.through(clock.elapsedMilliseconds) : <DepthFrame>[];
    return Scaffold(
      appBar: AppBar(title: FittedBox(fit: BoxFit.scaleDown, child:
          Text('${widget.symbol.code} · DOM', textDirection: TextDirection.ltr)),
        actions: [IconButton(key: const Key('depth-cumulative'),
          tooltip: cumulative ? t('كمية المستوى','Level size') : t('الكمية التراكمية','Cumulative size'),
          onPressed: frames.isEmpty ? null : () => setState(() => cumulative = !cumulative),
          isSelected: cumulative, icon: const Icon(Icons.functions))]),
      body: SafeArea(child: frames.isEmpty ? Center(child: !active
          ? Text(t('انتهى سياق الشارت', 'Chart context expired'))
          : failed ? TextButton.icon(key: const Key('depth-retry'), onPressed: () {
              manualOnly = false;
              attempts = 0;
              setState(() => failed = false);
              unawaited(connect());
            }, icon: const Icon(Icons.refresh), label: Text(t('انقطع الدفتر · إعادة الاتصال', 'Depth unavailable · Retry')))
          : const CircularProgressIndicator()) : ladder(frames)),
    );
  }

  Widget ladder(List<DepthFrame> history) {
    final frame = history.last;
    final visible = history.skip(history.length > 24 ? history.length - 24 : 0).toList();
    final decimal = ObservedSpotDepth.decimal;
    BigInt total(List<DepthLevel> side) => side.fold(BigInt.zero, (sum, level) => sum + level.size);
    final buy = total(frame.bids), sell = total(frame.asks);
    final spread = decimal(frame.asks.first.price - frame.bids.first.price);
    final rows = [...frame.asks.reversed, ...frame.bids];
    final totals = cumulative ? [...ObservedSpotDepth.cumulative(frame.asks).reversed,
        ...ObservedSpotDepth.cumulative(frame.bids)] : null;
    final peak = visible.expand((f) => [...f.bids, ...f.asks]).map((l) => l.size)
        .reduce((a, b) => a > b ? a : b);
    const bid = Color(0xff00856b), ask = Color(0xffcc4052);
    Widget side(String key, String priceLabel, String sizeLabel,
        DepthLevel best, BigInt displayedSize, Color color) {
      return Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text('$priceLabel ${decimal(best.price)}',
                key: Key('depth-best-$key'),
                style: TextStyle(color: color, fontWeight: FontWeight.w700)),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text('$sizeLabel ${decimal(displayedSize)}',
                key: Key('depth-size-$key'),
                style: Theme.of(context).textTheme.labelMedium),
          ),
        ]),
      );
    }
    Widget number(String value, Color color) => Expanded(child: Align(
      alignment: Alignment.centerRight,
      child: FittedBox(fit: BoxFit.scaleDown, child: Text(value,
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(t('Binance Spot · اللقطات المعروضة ${visible.length} · الأحدث يمينًا',
            'Binance Spot · Snapshots shown ${visible.length} · newest at right'),
            key: const Key('depth-samples'), style: Theme.of(context).textTheme.labelMedium)),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          side('bid', t('أفضل طلب', 'Best bid'), t('كمية الطلب الظاهرة', 'Visible bid size'),
              frame.bids.first, buy, bid),
          const SizedBox(width: 12),
          side('ask', t('أفضل عرض', 'Best ask'), t('كمية العرض الظاهرة', 'Visible ask size'),
              frame.asks.first, sell, ask),
        ])),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(spacing: 12, children: [
          Text('${t("الفارق","Spread")} $spread'),
          Text('#${frame.sequence}', textDirection: TextDirection.ltr),
          if (availableUtc != null)
            Text('${t("استلام","Received")} ${availableUtc!.toIso8601String().substring(11,19)} UTC',
              key: const Key('depth-received'), style: Theme.of(context).textTheme.labelSmall),
        ])),
      Padding(padding: const EdgeInsets.all(12), child: Row(textDirection: TextDirection.ltr,
        children: [for (final title in [t('السيولة','Liquidity'),t('السعر','Price'),cumulative ? t('التراكمي','Cumulative') : t('الكمية','Size')])
          Expanded(child: Text(title, textAlign: TextAlign.right))])),
      Expanded(child: ListView.builder(controller: scroll, key: const Key('spot-depth-ladder'),
        itemCount: rows.length, itemBuilder: (context, i) {
          final row = rows[i];
          final isBid = i >= frame.asks.length;
          final color = isBid ? bid : ask;
          return Container(height: 32, padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(border: i == frame.asks.length
                ? Border(top: BorderSide(color: Theme.of(context).dividerColor, width: 2)) : null),
            child: Directionality(textDirection: TextDirection.ltr, child: Row(children: [
              Expanded(child: Row(children: [
                for (final sample in visible)
                  Expanded(child: Builder(builder: (_) {
                    final match = (isBid ? sample.bids : sample.asks).where((l) => l.price == row.price).firstOrNull;
                    return Container(height: 26, margin: const EdgeInsets.only(right: 1),
                      color: match == null ? null : color.withValues(alpha: .12 + .88 * (match.size / peak)));
                  })),
              ])),
              number(decimal(row.price), color),
              number(decimal(totals == null ? row.size : totals[i]), Theme.of(context).colorScheme.onSurface),
            ])));
        })),
    ]);
  }
}
