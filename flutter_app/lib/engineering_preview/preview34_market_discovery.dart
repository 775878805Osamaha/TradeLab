import '../data/tradelab_data.dart';
import 'preview34_symbol_picker.dart';

enum PreviewMarketCategory { all, favorites, activeWatchlist }

typedef PreviewMarketDiscoveryPage = ({
  List<TradeSymbol> symbols,
  int matches,
  int index,
  int pages,
});

/// View of the provider-admitted public Spot catalog, not a second loader.
final class PreviewMarketDiscovery {
  PreviewMarketDiscovery(Iterable<TradeSymbol> catalog)
      : _catalog = {
          for (final symbol in catalog)
            if (symbol.admittedPublicSpotFeed)
              (symbol.source, symbol.code): symbol,
        };

  final Map<(TradeSource, String), TradeSymbol> _catalog;
  static const pageSize = 20;

  List<TradeSymbol> search(
    String query, {
    PreviewMarketCategory category = PreviewMarketCategory.all,
    Set<String> favorites = const {},
    Set<String> watchlist = const {},
  }) {
    final members = switch (category) {
      PreviewMarketCategory.all => null,
      PreviewMarketCategory.favorites => favorites,
      PreviewMarketCategory.activeWatchlist => watchlist,
    };
    final eligible = {
      for (final entry in _catalog.entries)
        if (members == null || members.contains(entry.value.code))
          entry.key: entry.value,
    };
    if (query.trim().isEmpty) return List.unmodifiable(eligible.values);
    // The existing picker ranks an exact ticker before prefixes. Always use
    // the catalog's own admitted object, not a static look-alike.
    final resolved = previewFindSymbols(
      query,
      extra: eligible.values.toList(),
      showLocalBroker: false,
    )
        .map((symbol) => eligible[(symbol.source, symbol.code)])
        .whereType<TradeSymbol>()
        .toList(growable: false);
    final exact = resolved
        .where((symbol) => previewExplicitTicker(query, symbol))
        .toList();
    return List.unmodifiable(exact.isEmpty ? resolved : exact);
  }

  static PreviewMarketDiscoveryPage page(
      List<TradeSymbol> matches, int wanted) {
    final pages =
        matches.isEmpty ? 1 : (matches.length + pageSize - 1) ~/ pageSize;
    final index = wanted.clamp(0, pages - 1);
    return (
      symbols: List.unmodifiable(matches.skip(index * pageSize).take(pageSize)),
      matches: matches.length,
      index: index,
      pages: pages,
    );
  }
}
