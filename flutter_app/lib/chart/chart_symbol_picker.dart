import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../data/watchlist_controller.dart';
import '../theme/tradelab_theme.dart';
import '../widgets/trade_components.dart';

/// Search the actual supported instruments. No invented provider symbols.
class ChartSymbolPicker extends StatefulWidget {
  const ChartSymbolPicker({required this.selected, this.watchlist, super.key});
  final String selected;
  final WatchlistController? watchlist;

  @override
  State<ChartSymbolPicker> createState() => _ChartSymbolPickerState();
}

class _ChartSymbolPickerState extends State<ChartSymbolPicker> {
  final _search = TextEditingController();
  late final WatchlistController _watchlist =
      widget.watchlist ?? WatchlistController();
  InstrumentKind? _category;
  bool _onlyFavorites = false;

  @override
  void dispose() {
    _search.dispose();
    if (widget.watchlist == null) _watchlist.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(child: Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16,
        MediaQuery.viewInsetsOf(context).bottom + 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
        child: AnimatedBuilder(animation: _watchlist, builder: (context, _) {
          final symbols = _watchlist.visible(query: _search.text,
            category: _category, favoritesOnly: _onlyFavorites);
          return Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              const TradeSectionTitle('تغيير الرمز'),
              TextField(
                key: const Key('chart-symbol-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(hintText: 'ابحث عن رمز أو سوق',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty ? null : IconButton(
                    tooltip: 'مسح البحث عن رمز',
                    onPressed: () => setState(_search.clear),
                    icon: const Icon(Icons.close))),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(scrollDirection: Axis.horizontal,
                child: Row(children: [
                  FilterChip(label: const Text('المفضلة'),
                    selected: _onlyFavorites,
                    onSelected: (value) => setState(() => _onlyFavorites = value)),
                  const SizedBox(width: 6),
                  for (final (label, category) in <(String, InstrumentKind?)>[
                    ('الكل', null), ('الذهب', InstrumentKind.gold),
                    ('فوركس', InstrumentKind.forex), ('كريبتو', InstrumentKind.crypto),
                  ]) Padding(padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ChoiceChip(label: Text(label), selected: _category == category,
                      onSelected: (_) => setState(() => _category = category))),
                ])),
              const Divider(height: 16),
              Flexible(child: symbols.isEmpty
                ? const Padding(padding: EdgeInsets.all(20),
                    child: Center(child: Text('لا توجد رموز مطابقة')))
                : SingleChildScrollView(
                    key: const Key('chart-symbol-list'),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      for (final item in symbols) ...[
                        ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        key: Key('chart-symbol-option-${item.code}'),
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(item.code == widget.selected
                          ? Icons.check_circle : Icons.show_chart,
                          color: item.code == widget.selected
                            ? TradeColors.blue : colors.onSurfaceVariant),
                        title: Text(item.code, textDirection: TextDirection.ltr,
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text('${item.title} · ${item.source == TradeSource.ctrader ? "cTrader" : "Binance"}'),
                        trailing: IconButton(
                          tooltip: _watchlist.isFavorite(item.code)
                            ? 'إزالة من المفضلة' : 'إضافة للمفضلة',
                          icon: Icon(_watchlist.isFavorite(item.code)
                            ? Icons.star : Icons.star_border,
                            color: _watchlist.isFavorite(item.code)
                              ? TradeColors.gold : colors.onSurfaceVariant),
                          onPressed: () => _watchlist.toggleFavorite(item.code)),
                        onTap: () => Navigator.pop(context, item),
                        ),
                        const Divider(height: 1),
                      ],
                    ]))),
            ]);
        }),
      ),
    ));
  }
}
