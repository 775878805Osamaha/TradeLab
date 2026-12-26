import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'tradelab_data.dart';
import 'secure_record_queue.dart';

enum WatchlistSort { sourceOrder, alphabetical, favoritesFirst }

enum PreviewMarketSort { listed, symbol, price, change }

typedef WatchlistCollection = ({int id, String name, Set<String> symbols});
typedef PublicWatchlistTarget = ({int? id, String? name, bool saved});

/// A single explicit move between two independent local memberships.
/// Null is the built-in Favorites list, not a missing/deleted collection.
final class PublicWatchlistMove {
  PublicWatchlistMove._(this._owner, this._revision, this.code, this.sourceId,
      this.sourceName, Iterable<PublicWatchlistTarget> targets)
      : targets = List.unmodifiable(targets);

  final WatchlistController _owner;
  final int _revision;
  final String code;
  final int? sourceId;
  final String? sourceName;
  final List<PublicWatchlistTarget> targets;
}


/// A read-only edit lease for one active named collection, not symbol data.
final class WatchlistOrderDraft {
  WatchlistOrderDraft._(this._owner, this._revision, this.id, this.name,
      Iterable<String> symbols) : symbols = List.unmodifiable(symbols);

  final WatchlistController _owner;
  final int _revision, id;
  final String name;
  final List<String> symbols;
}

/// Immutable local membership/order snapshot for one copy dialog.
final class WatchlistCopyDraft {
  WatchlistCopyDraft._(this._owner, this._revision, this.name, this._manual,
      Iterable<String> symbols) : _symbols = List.unmodifiable(symbols);

  final WatchlistController _owner;
  final int _revision;
  final String name;
  final bool _manual;
  final List<String> _symbols;
  int get count => _symbols.length;
}

/// One device-local watchlist shared by Markets and the chart symbol search.
/// It persists preferences, never market data or broker credentials.
class WatchlistController extends ChangeNotifier {
  WatchlistController({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
    String preferenceKey = storageKey,
  })  : _storage = storage,
        _preferenceKey = preferenceKey;

  static const storageKey = 'tradelab-watchlist-v1';
  static const _defaults = {'XAUUSD', 'EURUSD'};
  static const maxCollections = 8;
  static const maxMembers = 1200;
  static const _maxCollectionId = 0x7fffffff;
  static final _invalidName =
      RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');
  final _collections = <WatchlistCollection>[];
  final _manualCollectionIds = <int>{};
  int? _activeCollection;
  int _nextCollectionId = 1;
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

  List<WatchlistCollection> get collections => [
        for (final item in _collections)
          (
            id: item.id,
            name: item.name,
            symbols: Set.unmodifiable(item.symbols)
          ),
      ];
  int? get activeCollectionId => _activeCollection;
  String? get activeCollectionName {
    final id = _activeCollection;
    for (final group in _collections) {
      if (group.id == id) return group.name;
    }
    return null;
  }

  Set<String> get _activeFavorites {
    final id = _activeCollection;
    for (final group in _collections) {
      if (group.id == id) return group.symbols;
    }
    return _favorites;
  }

  List<TradeSymbol> _spotCatalog = const [];
  List<TradeSymbol> get spotCatalog => _spotCatalog;
  Iterable<TradeSymbol> get _catalog sync* {
    final admitted = _spotCatalog.map((s) => s.code).toSet();
    yield* tradeSymbols.where((s) => s.source != TradeSource.binance ||
        !admitted.contains(s.code));
    yield* _spotCatalog;
  }

  void replaceSpotCatalog(List<TradeSymbol> values) {
    if (_disposed) return;
    final seen = <String>{};
    if (values.length > 1200 || values.any((symbol) =>
        !symbol.admittedPublicSpotFeed || !symbol.spotCatalogAdmitted ||
        tradeSymbols.any((s) => s.source != TradeSource.binance &&
            s.code == symbol.code) || !seen.add(symbol.code))) return;
    _spotCatalog = List.unmodifiable(values);
    notifyListeners();
  }

  static bool _storedCode(String code) =>
      tradeSymbols.any((s) => s.code == code) ||
      RegExp(r'^[A-Z0-9]{1,16}USDT$').stringMatch(code) == code;

  Set<String> get favorites => Set.unmodifiable(_activeFavorites);
  /// The built-in list remains distinct while a named watchlist is selected.
  Set<String> get builtInFavorites => Set.unmodifiable(_favorites);
  WatchlistSort get sort => _sort;
  bool get compactQuotes => _compactQuotes;
  ({PreviewMarketSort field, bool descending}) get quoteOrder => _quoteOrder;
  bool isFavorite(String code) => _activeFavorites.contains(code);
  bool hasMemberRoom(int? collectionId) {
    if (_disposed) return false;
    if (collectionId == null) return _favorites.length < maxMembers;
    for (final group in _collections) {
      if (group.id == collectionId) return group.symbols.length < maxMembers;
    }
    return false;
  }

  Future<void> get pendingWrites => _writes;

  String? _confirmed;
  static bool _validCodes(Object? raw) => raw is List && raw.length <= maxMembers &&
      raw.every((s) => s is String && _storedCode(s)) && raw.toSet().length == raw.length;

  bool _restoreBlocked = false, _restoring = false;
  bool get restoreBlocked => _restoreBlocked;
  bool get restoring => _restoring;

  Future<void> load() async {
    if (_disposed || _restoring) return;
    _restoring = true;
    final revision = _revision;
    try {
      await _writes;
      final raw = await SecureRecordQueue.run(_preferenceKey,
          () => _storage.read(key: _preferenceKey));
      if (_disposed) return;
      if (revision != _revision) {
        _restoreBlocked = true;
        return;
      }
      if (raw == null) {
        if (_confirmed != null) {
          _restoreBlocked = true;
          return;
        }
        _restoreBlocked = false;
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['version'] != 1 || !_validCodes(decoded['favorites']) ||
          decoded.keys.any((key) => !const {'version','favorites','collections',
            'activeCollection','nextCollectionId','sort','compactQuotes',
            'quoteOrder','quoteDescending'}.contains(key)) ||
          (decoded.containsKey('compactQuotes') && decoded['compactQuotes'] is! bool) ||
          (decoded.containsKey('quoteDescending') && decoded['quoteDescending'] is! bool) ||
          (decoded.containsKey('sort') && !WatchlistSort.values.any((s) => s.name == decoded['sort'])) ||
          (decoded.containsKey('quoteOrder') && !PreviewMarketSort.values.any((s) => s.name == decoded['quoteOrder']))) {
        _restoreBlocked = true;
        return;
      }
      final complete = _restoreCollections(
          decoded.containsKey('collections') ? decoded['collections'] : const [],
          decoded['activeCollection'], decoded['nextCollectionId']);
      // A v1 owner can still read valid Favorites on first open if newer
      // collection metadata is broken. Once a complete snapshot was loaded,
      // never mix its named lists with a partially valid later generation.
      if (complete || _confirmed == null) {
        _favorites
          ..clear()
          ..addAll((decoded['favorites'] as List).cast<String>());
      }
      if (!complete) {
        _restoreBlocked = true;
        return;
      }
      _confirmed = raw;
      _compactQuotes = decoded['compactQuotes'] == true;
      final marketField = PreviewMarketSort.values.firstWhere(
        (field) => field.name == decoded['quoteOrder'],
        orElse: () => PreviewMarketSort.listed,
      );
      _quoteOrder = (
        field: marketField,
        descending: marketField != PreviewMarketSort.listed &&
            decoded['quoteDescending'] == true
      );
      final savedSort = decoded['sort'];
      _sort = WatchlistSort.values.firstWhere(
        (s) => s.name == savedSort,
        orElse: () => WatchlistSort.sourceOrder,
      );
      _restoreBlocked = false;
      _revision++;
    } catch (_) {
      _restoreBlocked = true;
    } finally {
      _restoring = false;
      if (!_disposed) notifyListeners();
    }
  }

  void toggleFavorite(String code) {
    if (_disposed || !_catalog.any((s) => s.code == code)) return;
    final members = _activeFavorites;
    if (members.length >= maxMembers && !members.contains(code)) return;
    if (!members.add(code)) members.remove(code);
    _changed();
  }

  // The V1 schema stores a literal code, not a source pair. Do not write
  // through that schema if the catalog could represent this code twice.
  String? _unambiguousPublicCode(TradeSymbol symbol) {
    if (_disposed || !symbol.admittedPublicSpotFeed) return null;
    final catalog = _catalog.where((item) => item.code == symbol.code);
    return catalog.length == 1 && catalog.single.source == symbol.source
        ? symbol.code
        : null;
  }

  /// A bounded snapshot of local targets for the two admitted public pairs.
  /// This never selects a collection or uses broker/account data.
  List<PublicWatchlistTarget> publicTargets(TradeSymbol symbol) {
    final code = _unambiguousPublicCode(symbol);
    if (code == null) return const [];
    return List.unmodifiable([
      (id: null, name: null, saved: _favorites.contains(code)),
      for (final group in _collections)
        (id: group.id, name: group.name, saved: group.symbols.contains(code)),
    ]);
  }

  /// Explicit and idempotent; the selected collection never changes. A target
  /// deleted while its picker was open is rejected rather than defaulted.
  bool setPublicMembership(TradeSymbol symbol, {
    required int? collectionId,
    required bool saved,
  }) {
    final code = _unambiguousPublicCode(symbol);
    if (code == null) return false;
    final Set<String> members;
    if (collectionId == null) {
      members = _favorites;
    } else {
      final index = _collections.indexWhere((group) => group.id == collectionId);
      if (index < 0) return false;
      members = _collections[index].symbols;
    }
    if (saved && members.length >= maxMembers) return members.contains(code);
    if (saved ? members.add(code) : members.remove(code)) _changed();
    return true;
  }

  /// Only offer explicit destinations that do not already hold this exact
  /// public instrument. This does not alter either watchlist or request data.
  PublicWatchlistMove? draftPublicMove(TradeSymbol symbol) {
    final code = _unambiguousPublicCode(symbol);
    if (code == null || !_activeFavorites.contains(code)) return null;
    final targets = publicTargets(symbol).where(
        (row) => row.id != _activeCollection && !row.saved && hasMemberRoom(row.id)).toList();
    if (targets.isEmpty) return null;
    return PublicWatchlistMove._(this, _revision, code, _activeCollection,
        activeCollectionName, targets);
  }

  /// Commit both membership changes in one update/write, preserving the
  /// active list and all remaining orders. Never substitute a stale target.
  bool commitPublicMove(PublicWatchlistMove draft, int? destinationId) {
    if (_disposed ||
        !identical(draft._owner, this) ||
        draft._revision != _revision ||
        draft.sourceId != _activeCollection ||
        draft.sourceName != activeCollectionName ||
        draft.sourceId == destinationId ||
        !_catalog.any((s) => s.code == draft.code && s.admittedPublicSpotFeed) ||
        !_activeFavorites.contains(draft.code)) return false;
    final target = draft.targets.where((item) => item.id == destinationId)
        .firstOrNull;
    if (target == null) return false;
    final source = _activeFavorites;
    final Set<String> destination;
    if (destinationId == null) {
      destination = _favorites;
    } else {
      final index = _collections.indexWhere((item) => item.id == destinationId);
      if (index < 0 || _collections[index].name != target.name) return false;
      destination = _collections[index].symbols;
    }
    if (identical(source, destination) || destination.length >= maxMembers ||
        destination.contains(draft.code)) {
      return false;
    }
    destination.add(draft.code);
    source.remove(draft.code);
    _changed();
    return true;
  }

  static String? _cleanName(Object? input) {
    if (input is! String || input.length > 80 || _invalidName.hasMatch(input)) {
      return null;
    }
    final value = input.trim().replaceAll(RegExp(r' +'), ' ');
    return value.isEmpty || value.runes.length > 28 ? null : value;
  }

  bool _restoreCollections(Object? raw, Object? selected, Object? next) {
    if (raw is! List || raw.length > maxCollections) return false;
    final nextGroups = <WatchlistCollection>[];
    final manualIds = <int>{};
    var highest = 0;
    for (final item in raw) {
      if (item is! Map) return false;
      final id = item['id'], name = _cleanName(item['name']);
      final symbols = item['symbols'];
      if (id is! int ||
          id < 1 ||
          id >= _maxCollectionId ||
          name == null ||
          symbols is! List ||
          !_validCodes(symbols) ||
          item.keys.any((key) => !const {'id','name','symbols','manualOrder'}.contains(key)) ||
          (item.containsKey('manualOrder') && item['manualOrder'] is! bool) ||
          nextGroups.any((entry) =>
              entry.id == id || entry.name.toLowerCase() == name.toLowerCase()))
        return false;
      if (item['manualOrder'] == true) manualIds.add(id);
      if (highest < id) highest = id;
      nextGroups.add((
        id: id,
        name: name,
        symbols: symbols.cast<String>().toSet()
      ));
    }
    if (selected != null && !nextGroups.any((g) => g.id == selected)) return false;
    if (next != null && (next is! int || next <= highest || next > _maxCollectionId)) return false;
    _collections
      ..clear()
      ..addAll(nextGroups);
    _manualCollectionIds
      ..clear()
      ..addAll(manualIds);
    if (selected is int && nextGroups.any((group) => group.id == selected)) {
      _activeCollection = selected;
    } else {
      _activeCollection = null;
    }
    _nextCollectionId =
        next is int && next > highest && next <= _maxCollectionId
            ? next
            : highest + 1;
    return true;
  }

  bool canNameCollection(String raw, {int? exceptId}) {
    final name = _cleanName(raw);
    return name != null &&
        !_collections.any((group) =>
            group.id != exceptId &&
            group.name.toLowerCase() == name.toLowerCase());
  }

  bool get _hasCollectionRoom => !_disposed &&
      _collections.length < maxCollections &&
      _nextCollectionId < _maxCollectionId;

  int? createCollection(String raw) {
    if (!_hasCollectionRoom || !canNameCollection(raw)) return null;
    final id = _nextCollectionId++;
    _collections.add((id: id, name: _cleanName(raw)!, symbols: <String>{}));
    _activeCollection = id;
    _changed();
    return id;
  }

  WatchlistCopyDraft? draftCollectionCopy(int sourceId) {
    if (!_hasCollectionRoom) return null;
    final index = _collections.indexWhere((group) => group.id == sourceId);
    if (index < 0) return null;
    final source = _collections[index];
    return WatchlistCopyDraft._(this, _revision, source.name,
        _manualCollectionIds.contains(sourceId), source.symbols);
  }

  /// Add a new independent collection without selecting it or changing
  /// the source. Reject stale dialogs and reuse existing preference bounds.
  int? copyCollection(WatchlistCopyDraft draft, String raw) {
    if (!_hasCollectionRoom || !identical(draft._owner, this) ||
        draft._revision != _revision || !canNameCollection(raw)) return null;
    final id = _nextCollectionId++;
    _collections.add((
      id: id, name: _cleanName(raw)!, symbols: draft._symbols.toSet(),
    ));
    if (draft._manual) _manualCollectionIds.add(id);
    _changed();
    return id;
  }

  bool renameCollection(int id, String raw) {
    if (_disposed || !canNameCollection(raw, exceptId: id)) return false;
    final index = _collections.indexWhere((group) => group.id == id);
    if (index == -1) return false;
    final before = _collections[index], updated = _cleanName(raw)!;
    if (updated == before.name) return true;
    _collections[index] = (id: id, name: updated, symbols: before.symbols);
    _changed();
    return true;
  }

  bool selectCollection(int? id) {
    if (_disposed ||
        (id != null && !_collections.any((group) => group.id == id))) {
      return false;
    }
    if (_activeCollection == id) return true;
    _activeCollection = id;
    _changed();
    return true;
  }

  bool removeCollection(int id) {
    if (_disposed) return false;
    final index = _collections.indexWhere((group) => group.id == id);
    if (index == -1) return false;
    _collections.removeAt(index);
    _manualCollectionIds.remove(id);
    if (_activeCollection == id) _activeCollection = null;
    _changed();
    return true;
  }

  WatchlistOrderDraft? draftNamedOrder(int id) {
    if (_disposed || _activeCollection != id) return null;
    final index = _collections.indexWhere((group) => group.id == id);
    if (index < 0) return null;
    final group = _collections[index];
    if (group.symbols.length < 2) return null;
    // Preserve saved codes not in today's public catalog. They are order
    // entries only, never an admission to a market feed.
    final order = <String>{
      if (!_manualCollectionIds.contains(id))
        ..._catalog.map((symbol) => symbol.code).where(group.symbols.contains),
      ...group.symbols,
    };
    return WatchlistOrderDraft._(this, _revision, id, group.name, order);
  }

  /// Commit a permutation only to the unchanged active collection. Nothing
  /// is written for duplicate/extra symbols, a no-op or a stale edit lease.
  bool saveNamedOrder(WatchlistOrderDraft draft, List<String> order) {
    if (_disposed || !identical(draft._owner, this) ||
        draft._revision != _revision || _activeCollection != draft.id ||
        order.length != draft.symbols.length) return false;
    final index = _collections.indexWhere((group) => group.id == draft.id);
    if (index < 0) return false;
    final group = _collections[index];
    final members = order.toSet();
    if (members.length != order.length || members.length != group.symbols.length ||
        !members.containsAll(group.symbols)) return false;
    if (listEquals(order, draft.symbols)) return true;
    _collections[index] = (id: group.id, name: group.name, symbols: members);
    _manualCollectionIds.add(group.id);
    _changed();
    return true;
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
    final next = (
      field: field,
      descending: field != PreviewMarketSort.listed && descending
    );
    if (_disposed || next == _quoteOrder) return;
    _quoteOrder = next;
    _changed();
  }

  void _changed() {
    _revision++;
    if (_restoreBlocked || _restoring) {
      _restoreBlocked = true;
      notifyListeners();
      return;
    }
    final snapshot = jsonEncode({
      'version': 1,
      'favorites': _favorites.toList(),
      'collections': [
        for (final group in _collections)
          {
            'id': group.id,
            'name': group.name,
            'symbols': group.symbols.toList(),
            if (_manualCollectionIds.contains(group.id)) 'manualOrder': true,
          },
      ],
      'activeCollection': _activeCollection,
      'nextCollectionId': _nextCollectionId,
      'sort': _sort.name,
      'compactQuotes': _compactQuotes,
      'quoteOrder': _quoteOrder.field.name,
      'quoteDescending': _quoteOrder.descending,
    });
    _writes = _writes.then((_) async {
      if (_restoreBlocked) return;
      try {
        await SecureRecordQueue.replace(_storage, _preferenceKey, _confirmed,
            snapshot, () => !_restoreBlocked);
        _confirmed = snapshot;
      } catch (_) {
        // Later drafts must not overwrite an intervening save or uncertain commit.
        _restoreBlocked = true;
        if (!_disposed) notifyListeners();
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
    final catalog = _catalog.toList(growable: false);
    final result = catalog
        .where(
          (s) =>
              (category == null || s.kind == category) &&
              (!favoritesOnly || isFavorite(s.code)) &&
              (s.code.toLowerCase().contains(needle) ||
                  s.title.toLowerCase().contains(needle)),
        )
        .toList();
    if (favoritesOnly && _sort != WatchlistSort.alphabetical &&
        _manualCollectionIds.contains(_activeCollection)) {
      final rank = {
        for (final (index, code) in _activeFavorites.indexed) code: index,
      };
      result.sort((a, b) => rank[a.code]!.compareTo(rank[b.code]!));
    } else if (_sort == WatchlistSort.alphabetical) {
      result.sort((a, b) => a.code.compareTo(b.code));
    } else if (_sort == WatchlistSort.favoritesFirst) {
      // Stable partition without a linear catalog search per comparison.
      final saved = _activeFavorites;
      return [
        for (final s in result) if (saved.contains(s.code)) s,
        for (final s in result) if (!saved.contains(s.code)) s,
      ];
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
