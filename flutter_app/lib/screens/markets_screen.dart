import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../data/market_controller.dart';
import '../data/watchlist_controller.dart';
import '../theme/tradelab_theme.dart';
import '../widgets/trade_components.dart';

class MarketsScreen extends StatefulWidget {
  const MarketsScreen({required this.controller, this.watchlist, this.onOpenSymbol, super.key});
  final MarketController controller;
  final WatchlistController? watchlist;
  final ValueChanged<TradeSymbol>? onOpenSymbol;

  @override
  State<MarketsScreen> createState() => _MarketsScreenState();
}

class _MarketsScreenState extends State<MarketsScreen> {
  final _search = TextEditingController();
  late final _watchlist = widget.watchlist ?? WatchlistController();
  String _filter = 'الكل';
  bool _favoritesOnly = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_rebuild);
    _watchlist.addListener(_rebuild);
  }

  void _rebuild() {if (mounted) setState(() {});}

  @override
  void dispose() {
    widget.controller.removeListener(_rebuild);
    _watchlist.removeListener(_rebuild);
    if (widget.watchlist == null) _watchlist.dispose();
    _search.dispose();
    super.dispose();
  }

  List<TradeSymbol> get _visible => _watchlist.visible(
    query: _search.text, favoritesOnly: _favoritesOnly,
    category: switch (_filter) {
      'الذهب' => InstrumentKind.gold,
      'فوركس' => InstrumentKind.forex,
      'كريبتو' => InstrumentKind.crypto,
      _ => null,
    });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
        color: colors.surface,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: TradePageHeading(title: 'الأسواق',
                subtitle: 'قائمة المراقبة وأسعار السوق')),
            IconButton(
              tooltip: 'تحديث أسعار Binance',
              onPressed: widget.controller.loadingQuotes ? null : widget.controller.refreshQuotes,
              icon: widget.controller.loadingQuotes
                  ? const SizedBox(width: 18,height: 18,child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'عرض المفضلة فقط',
              icon: Icon(_favoritesOnly ? Icons.star : Icons.star_border,
                  color: _favoritesOnly ? TradeColors.gold : colors.onSurface),
              onPressed: () => setState(() => _favoritesOnly = !_favoritesOnly),
            ),
          ]),
          const SizedBox(height: 14),
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'البحث عن رمز',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _search.text.isEmpty ? null : IconButton(
                tooltip: 'مسح البحث', icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(_search.clear)),
            ),
          ),
          const SizedBox(height: 14),
          TradeTextTabs(labels: const ['الكل', 'الذهب', 'فوركس', 'كريبتو'],
            selected: const ['الكل', 'الذهب', 'فوركس', 'كريبتو'].indexOf(_filter),
            onSelect: (index) => setState(() => _filter =
              const ['الكل', 'الذهب', 'فوركس', 'كريبتو'][index])),
        ]),
      ),
      const Divider(height: 1),
      Container(color: colors.surface, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(children: [
          Expanded(child: PopupMenuButton<WatchlistSort>(
            key: const Key('watchlist-sort'),
            tooltip: 'ترتيب قائمة المراقبة',
            initialValue: _watchlist.sort,
            onSelected: _watchlist.setSort,
            itemBuilder: (_) => const [
              PopupMenuItem(value: WatchlistSort.sourceOrder, child: Text('الترتيب الأصلي')),
              PopupMenuItem(value: WatchlistSort.alphabetical, child: Text('أبجديًا')),
              PopupMenuItem(value: WatchlistSort.favoritesFirst, child: Text('المفضلة أولًا')),
            ],
            child: Row(children: [
              Text('الرمز', style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
              const SizedBox(width: 4), const Icon(Icons.sort, size: 16),
            ]),
          )),
          Text('آخر سعر موثّق', style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
          const SizedBox(width: 42),
        ])),
      const Divider(height: 1),
      Expanded(
        child: _visible.isEmpty
            ? const TradeEmptyState(
                icon: Icons.search_off,
                title: 'لا توجد رموز مطابقة',
                description: 'غيّر كلمات البحث أو نوع السوق.',
              )
            : ListView.separated(
                padding: const EdgeInsets.only(bottom: 20),
                itemCount: _visible.length,
                separatorBuilder: (context, index) => const Divider(height: 1, indent: 16, endIndent: 16),
                itemBuilder: (context, index) {
                  final symbol = _visible[index];
                  return Material(color: colors.surface, child: InkWell(
                    key: Key('watchlist-row-${symbol.code}'),
                    onTap: widget.onOpenSymbol == null ? null : () => widget.onOpenSymbol!(symbol),
                    child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(children: [
                      Container(
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: (symbol.kind == InstrumentKind.gold
                                  ? TradeColors.gold
                                  : TradeColors.blue)
                              .withValues(alpha: .1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          symbol.kind == InstrumentKind.gold
                              ? Icons.currency_exchange
                              : symbol.kind == InstrumentKind.crypto
                                  ? Icons.currency_bitcoin
                                  : Icons.show_chart,
                          color: symbol.kind == InstrumentKind.gold
                              ? TradeColors.gold
                              : TradeColors.blue,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(symbol.code, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15,
                                  fontWeight: FontWeight.w800)),
                          Text(symbol.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: colors.onSurfaceVariant,
                                  fontSize: 12)),
                        ],
                      )),
                      Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                        Text((symbol.source == TradeSource.ctrader
                            ? widget.controller.forexPrices[symbol.code]
                            : widget.controller.cryptoPrices[symbol.code]) == null
                            ? '—' : (symbol.source == TradeSource.ctrader
                            ? widget.controller.forexPrices[symbol.code]!
                            : widget.controller.cryptoPrices[symbol.code]!).toStringAsFixed(
                                symbol.code == 'USDJPY' ? 3 : symbol.kind == InstrumentKind.forex ? 5 : 2),
                            textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        Text(symbol.source == TradeSource.ctrader
                            ? widget.controller.forexPrices.containsKey(symbol.code)
                              ? 'cTrader · سعر BID فعلي'
                              : widget.controller.ctraderConnected ? 'cTrader · اضغط تحديث' : 'cTrader · يتطلب الربط'
                            : widget.controller.cryptoPrices.containsKey(symbol.code)
                                ? 'Binance · سعر فعلي' : 'Binance · اضغط تحديث',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10,
                                color: colors.onSurfaceVariant)),
                      ])),
                      IconButton(
                        tooltip: _watchlist.isFavorite(symbol.code)
                            ? 'إزالة من المفضلة' : 'إضافة للمفضلة',
                        icon: Icon(_watchlist.isFavorite(symbol.code)
                            ? Icons.star : Icons.star_border,
                            color: _watchlist.isFavorite(symbol.code)
                                ? TradeColors.gold : colors.onSurfaceVariant),
                        onPressed: () => _watchlist.toggleFavorite(symbol.code),
                      ),
                    ]),
                  )));
                },
              ),
      ),
    ]);
  }
}
