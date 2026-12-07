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
  bool? _quoteAscending;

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

  double? _quoteFor(TradeSymbol symbol) {
    final value = symbol.source == TradeSource.ctrader
        ? widget.controller.forexPrices[symbol.code]
        : widget.controller.cryptoPrices[symbol.code];
    return value != null && value.isFinite && value > 0 ? value : null;
  }

  String _signed(double value) {
    if (value.abs() < .005) return '0.00';
    return '${value > 0 ? '+' : ''}${value.toStringAsFixed(2)}';
  }

  Widget _dailyLine(BuildContext context, TradeSymbol symbol, MarketDailyChange? change) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final neutral = Theme.of(context).colorScheme.onSurfaceVariant;
    final amount = change?.amount ?? 0;
    final ink = amount.abs() < .005 ? neutral : amount > 0
      ? (dark ? const Color(0xFF5ED6B7) : const Color(0xFF047660))
      : (dark ? const Color(0xFFFF8A95) : const Color(0xFFB02231));
    return Tooltip(
      message: change == null ? 'التغيّر اليومي غير متاح من المصدر'
        : 'التغيّر عن إغلاق اليوم السابق بتوقيت UTC · Binance',
      child: FittedBox(fit: BoxFit.scaleDown,
        child: Text(change == null ? '—' : '${_signed(change.amount)} (${_signed(change.percent)}%)',
          key: Key('watchlist-daily-${symbol.code}'),
          textDirection: TextDirection.ltr,
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: ink))),
    );
  }

  List<TradeSymbol> get _visible {
    final rows = _watchlist.visible(
      query: _search.text, favoritesOnly: _favoritesOnly,
      category: switch (_filter) {
        'الذهب' => InstrumentKind.gold,
        'فوركس' => InstrumentKind.forex,
        'كريبتو' => InstrumentKind.crypto,
        _ => null,
      });
    final ascending = _quoteAscending;
    if (ascending == null) return rows;
    final ranked = rows.indexed.toList();
    ranked.sort((a, b) {
      final left = _quoteFor(a.$2), right = _quoteFor(b.$2);
      if (left == null) return right == null ? a.$1.compareTo(b.$1) : 1;
      if (right == null) return -1;
      final result = ascending ? left.compareTo(right) : right.compareTo(left);
      return result == 0 ? a.$1.compareTo(b.$1) : result;
    });
    return ranked.map((entry) => entry.$2).toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rows = _visible;
    return Column(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
        color: colors.surface,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: TradePageHeading(title: 'الأسواق',
                subtitle: 'قائمة المراقبة وأسعار السوق')),
            IconButton(
              tooltip: 'تحديث أسعار السوق',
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
            onSelected: (value) {
              setState(() => _quoteAscending = null);
              _watchlist.setSort(value);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: WatchlistSort.sourceOrder, child: Text('الترتيب الأصلي')),
              PopupMenuItem(value: WatchlistSort.alphabetical, child: Text('أبجديًا')),
              PopupMenuItem(value: WatchlistSort.favoritesFirst, child: Text('المفضلة أولًا')),
            ],
            child: Row(children: [
              Flexible(child: Text('الرمز', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant))),
              const SizedBox(width: 4), const Icon(Icons.sort, size: 16),
            ]),
          )),
          Expanded(flex: 2, child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
            key: const Key('watchlist-price-sort'),
            onPressed: () => setState(() => _quoteAscending = !(_quoteAscending ?? true)),
            style: TextButton.styleFrom(foregroundColor: _quoteAscending == null
                ? colors.onSurfaceVariant : colors.primary,
                padding: const EdgeInsets.symmetric(horizontal: 5)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(switch (_quoteAscending) {
                  true => Icons.arrow_upward,
                  false => Icons.arrow_downward,
                  null => Icons.unfold_more,
                }, size: 14),
                const SizedBox(width: 4),
                const Flexible(child: Text('آخر سعر', maxLines: 1,
                  overflow: TextOverflow.ellipsis)),
              ]),
              const Text('تغيّر يومي', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10)),
            ]),
          ))),
          const SizedBox(width: 44),
        ])),
      const Divider(height: 1),
      Expanded(
        child: rows.isEmpty
            ? const TradeEmptyState(
                icon: Icons.search_off,
                title: 'لا توجد رموز مطابقة',
                description: 'غيّر كلمات البحث أو نوع السوق.',
              )
            : ListView.separated(
                padding: const EdgeInsets.only(bottom: 20),
                itemCount: rows.length,
                separatorBuilder: (context, index) => const Divider(height: 1, indent: 16, endIndent: 16),
                itemBuilder: (context, index) {
                  final symbol = rows[index];
                  final quote = _quoteFor(symbol);
                  final change = widget.controller.dailyChangeFor(symbol);
                  return Material(color: colors.surface, child: InkWell(
                    key: Key('watchlist-row-${symbol.code}'),
                    onTap: widget.onOpenSymbol == null ? null : () => widget.onOpenSymbol!(symbol),
                    child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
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
                      const SizedBox(width: 8),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                        Text(quote?.toStringAsFixed(symbol.code == 'USDJPY'
                            ? 3 : symbol.kind == InstrumentKind.forex ? 5 : 2) ?? '—',
                            key: Key('watchlist-quote-${symbol.code}'),
                            textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        if (quote != null) _dailyLine(context, symbol, change),
                        if (quote == null) Text(switch (symbol.source) {
                          TradeSource.ctrader => widget.controller.ctraderConnected
                              ? 'لم يصل سعر' : 'يتطلب الربط',
                          TradeSource.binance => 'لم يصل سعر',
                        }, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant)),
                      ])),
                      IconButton(
                        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                        padding: EdgeInsets.zero,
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
