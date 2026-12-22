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

/// Index only frames already admitted by the freshness and replay clock.
class DepthHeatmapWindow {
  DepthHeatmapWindow(List<DepthFrame> history) {
    for (final frame in history.skip(history.length > 24 ? history.length - 24 : 0)) {
      _columns.add((bids: _index(frame.bids), asks: _index(frame.asks)));
    }
  }

  final _columns = <({Map<BigInt, BigInt> bids, Map<BigInt, BigInt> asks})>[];
  BigInt _peak = BigInt.zero;
  BigInt get peak => _peak;

  Map<BigInt, BigInt> _index(List<DepthLevel> levels) {
    final map = <BigInt, BigInt>{};
    for (final level in levels) {
      map[level.price] = level.size;
      if (level.size > _peak) _peak = level.size;
    }
    return map;
  }

  Iterable<BigInt?> sizes(BigInt price, {required bool bid}) =>
      _columns.map((column) => (bid ? column.bids : column.asks)[price]);
}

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

  // Signed displayed quantity imbalance in hundredths of a percent.
  // Both sides must cover the requested number of levels.
  static int? imbalance(DepthFrame frame, int levels) {
    if (levels < 1 || levels > 20) throw RangeError.range(levels, 1, 20);
    if (frame.bids.length < levels || frame.asks.length < levels) return null;
    BigInt sum(List<DepthLevel> rows) =>
        rows.take(levels).fold(BigInt.zero, (v, row) => v + row.size);
    final bids = sum(frame.bids), asks = sum(frame.asks);
    final total = bids + asks;
    if (total == BigInt.zero) return null;
    final diff = bids - asks;
    final rounded = (diff.abs() * BigInt.from(10000) + (total >> 1)) ~/ total;
    return diff.sign.toInt() * rounded.toInt();
  }

  void disconnect() => _frames.clear();

  bool accept(Object? message, int now) {
    try {
      if (message is! String || message.length > 4096 || now < 0) throw const FormatException('size');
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
  late ObservedSpotDepth book = ObservedSpotDepth(widget.symbol.code);
  // Retain sequence numbers only. Never carry quotes into another market.
  final _recentIds = <String, int>{};
  final clock = Stopwatch()..start();
  Completer<void>? lease;
  PreviewTickerSocket? socket;
  StreamSubscription<Object?>? subscription;
  Timer? watchdog, silence, retry;
  final scroll = ScrollController();
  int attempts = 0;
  bool manualOnly = false;
  int imbalanceLevels = 5;
  bool paused = false, failed = false, cumulative = false;
  DateTime? availableUtc;
  bool get active => mounted && !paused && widget.symbol.admittedPublicSpotFeed && widget.current() && widget.symbol.code == book.symbol;
  String t(String ar, String en) => previewLabel(context, ar, en);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initial = WidgetsBinding.instance.lifecycleState;
    paused = initial != null && initial != AppLifecycleState.resumed;
    if (!paused) unawaited(connect());
  }

  @override
  void didUpdateWidget(covariant Preview34SpotDepth oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.symbol.code != widget.symbol.code;
    final admitted = widget.symbol.admittedPublicSpotFeed;
    if (changed || oldWidget.symbol.admittedPublicSpotFeed != admitted) {
      retire();
      if (changed) {
        if (book._high > 0) _recentIds[book.symbol] = book._high;
        final next = widget.symbol.code;
        book = ObservedSpotDepth(next).._high = _recentIds.remove(next) ?? 0;
        if (_recentIds.length > Preview34TickerPlan.limit) {
          _recentIds.remove(_recentIds.keys.first);
        }
      }
      // A symbol change cannot clear a provider refusal or revive an old lease.
      failed = manualOnly || !admitted;
      if (admitted && active && !manualOnly) unawaited(connect());
    }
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
    final window = DepthHeatmapWindow(history);
    final decimal = ObservedSpotDepth.decimal;
    BigInt total(List<DepthLevel> side) => side.fold(BigInt.zero, (sum, level) => sum + level.size);
    final buy = total(frame.bids), sell = total(frame.asks);
    final spread = decimal(frame.asks.first.price - frame.bids.first.price);
    final imbalance = ObservedSpotDepth.imbalance(frame, imbalanceLevels);
    final rows = [...frame.asks.reversed, ...frame.bids];
    final totals = cumulative ? [...ObservedSpotDepth.cumulative(frame.asks).reversed,
        ...ObservedSpotDepth.cumulative(frame.bids)] : null;
    final peak = window.peak;
    const bid = Color(0xff00856b), ask = Color(0xffcc4052);
    Widget number(String value, Color color) => Expanded(child: Align(
      alignment: Alignment.centerRight,
      child: FittedBox(fit: BoxFit.scaleDown, child: Text(value,
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(t('Binance Spot · لقطات مستلمة فقط · الأحدث يمينًا',
            'Binance Spot · received snapshots only · newest at right'), style: Theme.of(context).textTheme.labelMedium)),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(spacing: 12, children: [
          Text('${t("الفارق","Spread")} $spread'),
          Text('${t("طلب","Bid")} ${decimal(buy)}', style: const TextStyle(color: bid)),
          Text('${t("عرض","Ask")} ${decimal(sell)}', style: const TextStyle(color: ask)),
          Text('#${frame.sequence}', textDirection: TextDirection.ltr),
          if (availableUtc != null)
            Text('${t("استلام","Received")} ${availableUtc!.toIso8601String().substring(11,19)} UTC',
              key: const Key('depth-received'), style: Theme.of(context).textTheme.labelSmall),
        ])),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
        Expanded(child: Text(t('اختلال الكمية', 'Size imbalance'),
          style: Theme.of(context).textTheme.labelMedium)),
        Text(imbalance == null ? '—' :
            '${imbalance > 0 ? "+" : ""}${(imbalance / 100).toStringAsFixed(2)}%',
          key: const Key('depth-imbalance'), textDirection: TextDirection.ltr,
          style: TextStyle(color: imbalance == null || imbalance == 0 ? null :
              (imbalance > 0 ? bid : ask), fontWeight: FontWeight.bold)),
        const SizedBox(width: 8),
        PopupMenuButton<int>(
          key: const Key('depth-imbalance-levels'),
          initialValue: imbalanceLevels,
          tooltip: t('عدد المستويات لكل جانب', 'Levels per side'),
          onSelected: (value) => setState(() => imbalanceLevels = value),
          itemBuilder: (_) => [for (final n in [1, 5, 10, 20])
            PopupMenuItem(value: n, child: Text(t('$n لكل جانب', '$n per side')))],
          child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('$imbalanceLevels'), const Icon(Icons.arrow_drop_down)]))),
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
                for (final size in window.sizes(row.price, bid: isBid))
                  Expanded(child: Container(height: 26, margin: const EdgeInsets.only(right: 1),
                    color: size == null ? null : color.withValues(alpha: .12 + .88 * (size / peak)))),
              ])),
              number(decimal(row.price), color),
              number(decimal(totals == null ? row.size : totals[i]), Theme.of(context).colorScheme.onSurface),
            ])));
        })),
    ]);
  }
}
