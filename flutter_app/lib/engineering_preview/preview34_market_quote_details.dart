import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import 'preview34_market_table.dart';
import 'preview34_ui.dart';
import 'preview34_watchlist_collections.dart' show PreviewWatchlistMoveResult;

bool preview34CanInspectPublicQuote(TradeSymbol symbol) =>
    symbol.source == TradeSource.binance &&
    const {'BTCUSDT', 'ETHUSDT'}.contains(symbol.code);

Future<bool> showPreview34PublicQuoteDetails(
  BuildContext context, {
  required TradeSymbol symbol,
  required Map<String, PreviewMarketStat> quotes,
  required int sampledAt,
  bool offerChart = false,
  Future<PreviewWatchlistMoveResult> Function(BuildContext)? moveToWatchlist,
}) async {
  if (!preview34CanInspectPublicQuote(symbol)) return false;
  FocusManager.instance.primaryFocus?.unfocus();
  final row = previewMarketSnapshot(
    [symbol], quotes, sampledAt, sort: PreviewMarketSort.listed, descending: false,
  ).single;
  final open = await showPreviewPanel<bool>(
    context, previewLabel(context, 'تفاصيل السوق', 'Quote details'),
    _QuoteDetailsRoute(
      symbol: row.symbol,
      admitted: row.stat,
      offerChart: offerChart,
      moveToWatchlist: moveToWatchlist,
    ),
    fitContent: true,
    waitForDismissal: true,
  );
  return open == true;
}

class _QuoteDetailsRoute extends StatefulWidget {
  const _QuoteDetailsRoute({
    required this.symbol,
    required this.admitted,
    required this.offerChart,
    required this.moveToWatchlist,
  });

  final TradeSymbol symbol;
  final PreviewMarketStat? admitted;
  final bool offerChart;
  final Future<PreviewWatchlistMoveResult> Function(BuildContext)? moveToWatchlist;

  @override
  State<_QuoteDetailsRoute> createState() => _QuoteDetailsRouteState();
}

class _QuoteDetailsRouteState extends State<_QuoteDetailsRoute> {
  bool _choosing = false;
  PreviewWatchlistMoveResult? _result;

  Future<void> _move() async {
    final action = widget.moveToWatchlist;
    if (action == null || _result != null || _choosing ||
        ModalRoute.of(context)?.isCurrent != true) return;
    _choosing = true;
    try {
      final result = await action(context);
      if (mounted && result != PreviewWatchlistMoveResult.cancelled) {
        setState(() => _result = result);
      }
    } finally {
      _choosing = false;
    }
  }

  @override
  Widget build(BuildContext context) => Preview34QuoteDetails(
    symbol: widget.symbol,
    admitted: widget.admitted,
    requestChart: widget.offerChart && _result == null ? () {
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
    } : null,
    requestMove: widget.moveToWatchlist == null || _result != null ? null : _move,
    moved: _result == PreviewWatchlistMoveResult.moved,
    moveStale: _result == PreviewWatchlistMoveResult.stale,
  );
}

/// Frozen, already-admitted Binance Spot ticker snapshot. Explicit chart
/// intent is returned to the owning route; no request starts from this panel.
class Preview34QuoteDetails extends StatelessWidget {
  const Preview34QuoteDetails({
    super.key,
    required this.symbol,
    required this.admitted,
    this.requestChart,
    this.requestMove,
    this.moved = false,
    this.moveStale = false,
  });
  final TradeSymbol symbol;
  final PreviewMarketStat? admitted;
  final VoidCallback? requestChart, requestMove;
  final bool moved, moveStale;

  static String _utc(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
      .toIso8601String().replaceFirst('T', ' ').replaceFirst('Z', ' UTC');

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final candidate = admitted;
    final stat = preview34CanInspectPublicQuote(symbol) &&
        candidate != null && candidate.symbol == symbol.code &&
        candidate.closeTime > 0 && candidate.closeTime <= 253402300799999
        ? candidate : null;
    final window = stat?.rollingWindow;
    final base = symbol.code == 'BTCUSDT' ? 'BTC' : 'ETH';
    Widget metric(String key, String title, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: TextStyle(color: p.muted, fontSize: 12)),
          SelectableText(value, key: ValueKey('preview34-quote-$key'),
            textDirection: TextDirection.ltr,
            textAlign: Directionality.of(context) == TextDirection.rtl
              ? TextAlign.right : TextAlign.left,
            style: TextStyle(color: p.ink, fontWeight: FontWeight.w600)),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 2, 16, 14),
      key: const Key('preview34-quote-detail'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${previewVenue(symbol)} · ${symbol.code}',
            key: const Key('preview34-quote-identity'),
            textDirection: TextDirection.ltr,
            textAlign: Directionality.of(context) == TextDirection.rtl
              ? TextAlign.right : TextAlign.left,
            style: TextStyle(color: p.ink, fontSize: 17, fontWeight: FontWeight.w700)),
          if (requestChart != null && preview34CanInspectPublicQuote(symbol))
            PreviewAction(
              key: const Key('preview34-quote-open-chart'),
              label: l('افتح شارت ${symbol.code}', 'Open ${symbol.code} chart'),
              visibleLabel: l('فتح الشارت', 'Open chart'),
              showLabel: true,
              icon: Icons.show_chart,
              contentAlignment: AlignmentDirectional.centerStart,
              horizontalPadding: 0,
              onPressed: requestChart,
            ),
          if (requestMove != null)
            PreviewAction(
              key: const ValueKey('preview34-quote-move-symbol'),
              label: l('نقل إلى قائمة مراقبة', 'Move to watchlist'),
              showLabel: true,
              icon: Icons.drive_file_move_outlined,
              contentAlignment: AlignmentDirectional.centerStart,
              onPressed: requestMove,
            ),
          if (moved)
            Semantics(liveRegion: true, child: Text(
              l('نُقل الرمز إلى القائمة المختارة.', 'Symbol moved to the chosen list.'),
              key: const ValueKey('preview34-quote-symbol-moved'),
            )),
          if (moveStale)
            Semantics(liveRegion: true, child: Text(
              l('تغيّرت القائمة. أعد فتح تفاصيل الرمز.',
                'The watchlist changed. Reopen quote details.'),
              key: const Key('preview34-quote-move-stale'),
            )),
          if (stat == null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(l('لا توجد لقطة مؤكدة. حدّث من شاشة الأسواق.',
                'No verified snapshot. Refresh from Markets.'),
                key: const Key('preview34-quote-unavailable')),
            )
          else ...[
            Text(l('لقطة بتاريخ المصدر، وليست سعرًا مباشرًا أو سعر تنفيذ.',
              'Snapshot at provider time, not a live or executable quote.'),
              style: TextStyle(color: p.muted, fontSize: 12)),
            const SizedBox(height: 8),
            metric('end', l('نهاية نافذة المصدر', 'Provider window end'), _utc(stat.closeTime)),
            metric('last', l('آخر سعر · USDT', 'Last price · USDT'),
              window?.last ?? stat.last.toString()),
            metric('change', l('التغيّر في 24 ساعة', '24h change'), '${stat.changePercent}%'),
            Divider(height: 18, color: p.line),
            if (window == null)
              Text(l('تفاصيل نافذة 24 ساعة غير مؤكدة.',
                'The detailed 24-hour window is not verified.'),
                key: const Key('preview34-quote-window-unavailable'))
            else ...[
              metric('start', l('بداية نافذة 24 ساعة', '24h window start'), _utc(window.startTime)),
              metric('open', l('الافتتاح · USDT', 'Open · USDT'), window.open),
              metric('high', l('الأعلى · USDT', 'High · USDT'), window.high),
              metric('low', l('الأدنى · USDT', 'Low · USDT'), window.low),
              metric('base-volume', l('حجم الأصل · $base', 'Base volume · $base'), window.baseVolume),
              metric('quote-volume', l('حجم التسعير · USDT', 'Quote volume · USDT'), window.quoteVolume),
              metric('trades', l('عدد الصفقات في النافذة', 'Trades in window'), '${window.tradeCount}'),
              if (window.weightedAverage case final average?)
                metric('weighted-average',
                  l('متوسط السعر الموزون بالحجم · USDT',
                    'Volume-weighted trade price · USDT'), average),
              if (window.printRange case final range?) ...[
                metric('trade-id-range',
                  l('معرّفا أول وآخر صفقة في النافذة', 'First and last trade IDs'),
                  '#${range.first} / #${range.last}'),
                Text(l('معرّفات من لقطة السوق، وليست سجل صفقات محمّلًا.',
                  'IDs from the market snapshot, not a downloaded trade ledger.'),
                  key: const Key('preview34-quote-trade-id-note'),
                  style: TextStyle(color: p.muted, fontSize: 12)),
              ],
            ],
          ],
        ],
      ),
    );
  }
}
