import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../data/watchlist_controller.dart';
import 'preview34_market_table.dart';
import 'preview34_market_quote_details.dart';
import 'preview34_symbol_picker.dart';
import 'preview34_ui.dart';

/// The public preview catalog. Broker lists are never implied by the static
/// watchlist symbols; this destination requests no account-backed data.
class Preview34MarketsBrowse extends StatefulWidget {
  const Preview34MarketsBrowse({
    super.key,
    required this.quotes,
    required this.refreshing,
    required this.onRefresh,
    required this.onChart,
    this.watch,
    this.clock = DateTime.now,
  });

  final Map<String, PreviewMarketStat> quotes;
  final bool refreshing;
  final VoidCallback onRefresh;
  final ValueChanged<TradeSymbol> onChart;
  final WatchlistController? watch;
  final DateTime Function() clock;

  @override
  State<Preview34MarketsBrowse> createState() => _Preview34MarketsBrowseState();
}

class _Preview34MarketsBrowseState extends State<Preview34MarketsBrowse> {
  static final _catalog = List<TradeSymbol>.unmodifiable(
    tradeSymbols.where((symbol) =>
        symbol.source == TradeSource.binance &&
        const {'BTCUSDT', 'ETHUSDT'}.contains(symbol.code)),
  );
  String _query = '';

  Iterable<TradeSymbol> _search(String query) {
    if (query.trim().isEmpty) return _catalog;
    final matched =
        previewFindSymbols(query).map((s) => (s.source, s.code)).toSet();
    return _catalog.where((s) => matched.contains((s.source, s.code)));
  }

  void _submit(String raw) {
    final exact =
        _search(raw).where((s) => previewExplicitTicker(raw, s)).toList();
    if (exact.length == 1) _open(exact.single);
  }

  void _open(TradeSymbol symbol) {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onChart(symbol);
  }

  Future<void> _watchlists(TradeSymbol symbol) async {
    final watch = widget.watch;
    if (watch == null || watch.publicTargets(symbol).isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final selected = await showPreviewPanel<PublicWatchlistTarget>(
      context,
      previewLabel(context, 'حفظ في قوائم المراقبة', 'Save to watchlists'),
      AnimatedBuilder(
        animation: watch,
        builder: (panel, _) {
          String l(String ar, String en) => previewLabel(panel, ar, en);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                child: Text(
                  'Binance Spot · ${symbol.code}',
                  key: const Key('preview34-markets-watchlist-symbol'),
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.start,
                ),
              ),
              for (final target in watch.publicTargets(symbol))
                PreviewRow(
                  key: ValueKey('preview34-markets-watchlist-target-${target.id ?? 0}'),
                  title: target.name ?? l('المفضلة', 'Favorites'),
                  subtitle: target.saved ? l('محفوظ', 'Saved') : l('غير محفوظ', 'Not saved'),
                  trailing: PreviewAction(
                    key: ValueKey('preview34-markets-watchlist-edit-${target.id ?? 0}'),
                    label: target.saved
                        ? l('أزل ${symbol.code} من ${target.name ?? 'المفضلة'}',
                            'Remove ${symbol.code} from ${target.name ?? 'Favorites'}')
                        : l('أضف ${symbol.code} إلى ${target.name ?? 'المفضلة'}',
                            'Add ${symbol.code} to ${target.name ?? 'Favorites'}'),
                    visibleLabel: target.saved ? l('إزالة', 'Remove') : l('إضافة', 'Add'),
                    showLabel: true,
                    onPressed: () {
                      if (ModalRoute.of(panel)?.isCurrent == true) {
                        Navigator.pop(panel, target);
                      }
                    },
                  ),
                ),
            ],
          );
        },
      ),
      fitContent: true,
    );
    if (!mounted || !identical(widget.watch, watch) || selected == null) return;
    final saved = !selected.saved;
    final updated = watch.setPublicMembership(
      symbol, collectionId: selected.id, saved: saved,
    );
    final message = !updated
        ? previewLabel(context, 'القائمة غير متاحة الآن.', 'That list is no longer available.')
        : saved
            ? previewLabel(context, 'تم حفظ ${symbol.code} في القائمة.',
                '${symbol.code} saved to the list.')
            : previewLabel(context, 'تمت إزالة ${symbol.code} من القائمة.',
                '${symbol.code} removed from the list.');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _details(TradeSymbol symbol) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final row = previewMarketSnapshot(
      [symbol], widget.quotes, widget.clock().millisecondsSinceEpoch,
      sort: PreviewMarketSort.listed, descending: false,
    ).single;
    // Re-admit at tap time; a card built moments earlier is not authority.
    await showPreviewPanel<void>(
      context,
      previewLabel(context, 'تفاصيل السوق', 'Quote details'),
      Preview34QuoteDetails(symbol: row.symbol, admitted: row.stat),
      fitContent: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final rows = previewMarketSnapshot(
      _search(_query),
      widget.quotes,
      widget.clock().millisecondsSinceEpoch,
      sort: PreviewMarketSort.listed,
      descending: false,
    );
    return Column(
      key: const Key('preview34-markets-browse'),
      children: [
        PreviewChromeBar(title: l('الأسواق', 'Markets'), actions: [
          PreviewAction(
            key: const Key('preview34-markets-refresh'),
            label: l('تحديث الأسعار', 'Refresh prices'),
            icon: Icons.refresh,
            onPressed: widget.refreshing ? null : widget.onRefresh,
          ),
        ]),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 6),
          child: PreviewSearch(
            label: l('ابحث بالرمز أو المصدر', 'Search symbol or source'),
            onChanged: (query) => setState(() => _query = query),
            onSubmitted: _submit,
          ),
        ),
        Expanded(
          child: ListView(
            key: const Key('preview34-markets-browse-scroll'),
            padding: const EdgeInsetsDirectional.fromSTEB(12, 5, 12, 15),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Text('Binance Spot',
                  textDirection: TextDirection.ltr,
                  textAlign: Directionality.of(context) == TextDirection.rtl
                      ? TextAlign.right
                      : TextAlign.left,
                  style: TextStyle(
                      color: p.ink, fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(
                  l('أزواج عامة للقراءة فقط. لا تُعرض حسابات الوسيط هنا.',
                      'Public, read-only pairs. Broker accounts are not shown here.'),
                  style: TextStyle(color: p.muted, fontSize: 12)),
              if (widget.refreshing)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(
                            l('جارٍ تحديث بيانات السوق…',
                                'Refreshing market data…'),
                            key: const Key('preview34-markets-loading'),
                            style: TextStyle(color: p.muted, fontSize: 12)))),
              const SizedBox(height: 10),
              if (rows.isEmpty)
                Text(
                    l('لا توجد أزواج عامة تطابق بحثك.',
                        'No matching public pairs.'),
                    key: const Key('preview34-markets-empty'),
                    style: TextStyle(color: p.ink))
              else
                for (final row in rows)
                  _PublicMarketCard(
                    key: ValueKey('preview34-markets-row-${row.symbol.code}'),
                    symbol: row.symbol,
                    stat: row.stat,
                    onChart: () => _open(row.symbol),
                    onDetails: () => _details(row.symbol),
                    onWatchlists: widget.watch == null
                        ? null : () => _watchlists(row.symbol),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PublicMarketCard extends StatelessWidget {
  const _PublicMarketCard(
      {super.key,
      required this.symbol,
      required this.stat,
      required this.onChart,
      required this.onDetails,
      this.onWatchlists});
  final TradeSymbol symbol;
  final PreviewMarketStat? stat;
  final VoidCallback onChart;
  final VoidCallback onDetails;
  final VoidCallback? onWatchlists;

  static String _asOf(int timestamp) {
    final iso = DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true)
        .toIso8601String();
    return '${iso.substring(0, 10)} ${iso.substring(11, 19)} UTC';
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final quote = stat;
    final change = quote?.changePercent;
    final up = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xff57d1a9)
        : const Color(0xff00775f);
    final down = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xffff8e95)
        : const Color(0xffb72336);
    final code = symbol.code;
    Widget data(String key, String label, String value, {Color? ink}) =>
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: p.muted, fontSize: 11)),
            Text(value,
                key: ValueKey('preview34-markets-$key-$code'),
                textDirection: TextDirection.ltr,
                style: TextStyle(
                    color: ink ?? p.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700)),
          ]),
        );

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsetsDirectional.fromSTEB(11, 9, 11, 3),
      decoration: BoxDecoration(
          color: p.layer,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(code,
                textDirection: TextDirection.ltr,
                textAlign: Directionality.of(context) == TextDirection.rtl
                    ? TextAlign.right : TextAlign.left,
                style: TextStyle(
                    color: p.ink, fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          PreviewAction(
            key: ValueKey('preview34-markets-details-$code'),
            label: l('تفاصيل سوق $code', '$code quote details'),
            icon: Icons.info_outline,
            onPressed: onDetails,
          ),
          if (onWatchlists != null)
            PreviewAction(
              key: ValueKey('preview34-markets-watchlists-$code'),
              label: l('قوائم مراقبة $code', '$code watchlists'),
              icon: Icons.bookmark_border,
              onPressed: onWatchlists,
            ),
        ]),
        Text(previewInstrumentTitle(context, symbol),
            style: TextStyle(color: p.muted, fontSize: 12)),
        if (quote == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(l('لا يوجد سعر حديث مؤكد', 'No verified recent price'),
                key: ValueKey('preview34-markets-unavailable-$code'),
                style: TextStyle(color: p.muted, fontSize: 12)),
          )
        else ...[
          Wrap(spacing: 18, children: [
            data('price', l('آخر سعر · USDT', 'Last price · USDT'),
                quote.last.toString()),
            data('change', l('تغير 24 ساعة', '24h change'),
                '${change! > 0 ? '+' : ''}${change.toStringAsFixed(2)}%',
                ink: change > 0
                    ? up
                    : change < 0
                        ? down
                        : p.ink),
          ]),
          data('time', l('وقت المصدر', 'Provider timestamp'),
              _asOf(quote.closeTime)),
        ],
        PreviewAction(
          key: ValueKey('preview34-markets-chart-$code'),
          label: l('افتح شارت $code', 'Open $code chart'),
          visibleLabel: l('فتح الشارت', 'Open chart'),
          showLabel: true,
          icon: Icons.show_chart,
          contentAlignment: AlignmentDirectional.centerStart,
          horizontalPadding: 0,
          onPressed: onChart,
        ),
      ]),
    );
  }
}
