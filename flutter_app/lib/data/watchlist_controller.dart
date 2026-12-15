import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'tradelab_data.dart';

enum WatchlistSort { sourceOrder, alphabetical, favoritesFirst }
enum PreviewMarketSort { listed, symbol, price, change }

/// One device-local watchlist shared by Markets and the chart symbol search.
/// It persists preferences, never market data or broker credentials.
class WatchlistController extends ChangeNotifier {
  WatchlistController({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
    String preferenceKey = storageKey,
  }) : _storage = storage,
       _preferenceKey = preferenceKey;

  static const storageKey = 'tradelab-watchlist-v1';
  static const _defaults = {'XAUUSD', 'EURUSD'};
  final FlutterSecureStorage _storage;
  final String _preferenceKey;
  final Set<String> _favorites = {..._defaults};
  WatchlistSort _sort = WatchlistSort.sourceOrder;
  bool _compactQuotes = false;
  ({PreviewMarketSort field, bool descending}) _quoteOrder =
      (field: PreviewMarketSort.listed, descending: false);
  int _revision = 0;
  bool _disposed = false;
  Future<void> _writes = Future.value();

  Set<String> get favorites => Set.unmodifiable(_favorites);
  WatchlistSort get sort => _sort;
  bool get compactQuotes => _compactQuotes;
  ({PreviewMarketSort field, bool descending}) get quoteOrder => _quoteOrder;
  bool isFavorite(String code) => _favorites.contains(code);
  Future<void> get pendingWrites => _writes;

  Future<void> load() async {
    final revision = _revision;
    try {
      final raw = await _storage.read(key: _preferenceKey);
      if (_disposed || revision != _revision || raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['version'] != 1) return;
      final names = decoded['favorites'];
      if (names is List) {
        final allowed = tradeSymbols.map((s) => s.code).toSet();
        _favorites
          ..clear()
          ..addAll(names.whereType<String>().where(allowed.contains));
      }
      _compactQuotes = decoded['compactQuotes'] == true;
      final marketField = PreviewMarketSort.values.firstWhere(
        (field) => field.name == decoded['quoteOrder'],
        orElse: () => PreviewMarketSort.listed,
      );
      _quoteOrder = (field: marketField,
        descending: marketField != PreviewMarketSort.listed &&
            decoded['quoteDescending'] == true);
      final savedSort = decoded['sort'];
      _sort = WatchlistSort.values.firstWhere(
        (s) => s.name == savedSort,
        orElse: () => WatchlistSort.sourceOrder,
      );
      notifyListeners();
    } catch (_) {
      // Default preferences remain usable without device storage.
    }
  }

  void toggleFavorite(String code) {
    if (_disposed || !tradeSymbols.any((s) => s.code == code)) return;
    if (!_favorites.add(code)) _favorites.remove(code);
    _changed();
  }

  void setSort(WatchlistSort value) {
    if (_disposed || _sort == value) return;
    _sort = value;
    _changed();
  }

  void setCompactQuotes(bool value) {
    if (_disposed || _compactQuotes == value) return;
    _compactQuotes = value;
    _changed();
  }

  void setQuoteOrder(PreviewMarketSort field, {required bool descending}) {
    final next = (field: field,
      descending: field != PreviewMarketSort.listed && descending);
    if (_disposed || next == _quoteOrder) return;
    _quoteOrder = next;
    _changed();
  }

  void _changed() {
    _revision++;
    final snapshot = jsonEncode({
      'version': 1,
      'favorites': _favorites.toList(),
      'sort': _sort.name,
      'compactQuotes': _compactQuotes,
      'quoteOrder': _quoteOrder.field.name,
      'quoteDescending': _quoteOrder.descending,
    });
    _writes = _writes.then((_) async {
      try {
        await _storage.write(key: _preferenceKey, value: snapshot);
      } catch (_) {
        // A failed write cannot poison later updates.
      }
    });
    notifyListeners();
  }

  List<TradeSymbol> visible({
    String query = '',
    InstrumentKind? category,
    bool favoritesOnly = false,
  }) {
    final needle = query.trim().toLowerCase();
    final result = tradeSymbols
        .where(
          (s) =>
              (category == null || s.kind == category) &&
              (!favoritesOnly || isFavorite(s.code)) &&
              (s.code.toLowerCase().contains(needle) ||
                  s.title.toLowerCase().contains(needle)),
        )
        .toList();
    if (_sort == WatchlistSort.alphabetical) {
      result.sort((a, b) => a.code.compareTo(b.code));
    } else if (_sort == WatchlistSort.favoritesFirst) {
      // Stable original instrument ordering within each group.
      result.sort((a, b) {
        final priority =
            (isFavorite(b.code) ? 1 : 0) - (isFavorite(a.code) ? 1 : 0);
        return priority != 0
            ? priority
            : tradeSymbols.indexOf(a).compareTo(tradeSymbols.indexOf(b));
      });
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
