import 'package:flutter/material.dart';

import '../data/preview_spot_catalog.dart' show PreviewSpotCatalog;
import '../data/tradelab_data.dart';
import 'preview34_glyph.dart';
import 'preview34_market_table.dart';
import 'preview34_ui.dart';

final _symbolSeparators = RegExp(r'[\s/._-]+');
final _querySeparators = RegExp(r'[\s:/. _-]+');

/// Reuse the public market snapshot, including provider display precision.
/// Before discovery, the chart retains the two bundled public markets.
/// A supplied catalog is authoritative; missing pairs must not reappear.
List<TradeSymbol> previewChartSpotCatalog(List<TradeSymbol> values) {
  if (values.isEmpty) {
    return tradeSymbols.where((s) => s.admittedPublicSpotFeed).toList(growable: false);
  }
  final seen = <String>{};
  if (values.length > PreviewSpotCatalog.maxSpotRows ||
      values.any((s) => !s.admittedPublicSpotFeed ||
          (!s.spotCatalogAdmitted && !tradeSymbols.contains(s)) ||
          !seen.add(s.code))) {
    return const [];
  }
  return List.unmodifiable(values);
}

String _compactTicker(String value) =>
    value.toLowerCase().trim().replaceAll(_symbolSeparators, '');

/// Match an explicit ticker, including separators. The caller must still
/// resolve the venue/category against its approved search results.
bool previewExplicitTicker(String query, TradeSymbol symbol) {
  final parts = query.split(':');
  if (parts.length > 2 || (parts.length == 2 && parts.first.trim().isEmpty)) {
    return false;
  }
  final candidate = _compactTicker(parts.last);
  return candidate.isNotEmpty && candidate == _compactTicker(symbol.code);
}

/// Accepts familiar pasted forms such as XAU/USD and venue:code. The venue
/// qualifier only narrows the approved catalog; it never creates a provider.
List<TradeSymbol> previewFindSymbols(
  String raw, {
  InstrumentKind? category,
  List<TradeSymbol> extra = const [],
  bool showLocalBroker = true,
  bool showLocalSpot = true,
}) {
  final query = raw.toLowerCase().trim();
  final split = query.split(':');
  if (split.length > 2 || (split.length == 2 && split.first.trim().isEmpty)) {
    return const [];
  }
  final qualifier = split.length == 2 ? split.first.trim() : null;
  final name = split.last.trim();
  final compact = _compactTicker(name);
  final words = name.split(_querySeparators).where((word) => word.isNotEmpty);
  final matches = <({TradeSymbol symbol, int rank, int order})>[];
  // A provider can list first-party markets already present in the local
  // catalog. Merge by provider + normalized code before filtering, retaining
  // the known local labels while keeping identically named other venues distinct.
  final catalog = <(TradeSource, String), TradeSymbol>{};
  for (final symbol in [
    ...tradeSymbols.where((symbol) =>
        symbol.source == TradeSource.ctrader ? showLocalBroker : showLocalSpot),
    ...extra,
  ]) {
    catalog.putIfAbsent((
      symbol.source,
      symbol.kind == InstrumentKind.brokerMarket ? symbol.code : symbol.code.toUpperCase(),
    ), () => symbol);
  }
  for (final (order, symbol) in catalog.values.indexed) {
    if (category != null && symbol.kind != category) continue;
    if (qualifier != null) {
      final venue = previewVenue(symbol).toLowerCase();
      if (qualifier != venue && qualifier != venue.split(' ').first) continue;
    }
    if (name.isEmpty) {
      matches.add((symbol: symbol, rank: 3, order: order));
      continue;
    }
    final code = _compactTicker(symbol.code);
    final exact = compact == code;
    final prefix = compact.isNotEmpty && code.startsWith(compact);
    final descriptive =
        words.isNotEmpty && words.every((word) => previewMatches(symbol, word));
    if (exact || prefix || descriptive) {
      matches.add((
        symbol: symbol,
        rank: exact ? 0 : (prefix ? 1 : 2),
        order: order,
      ));
    }
  }
  matches.sort((a, b) {
    final rank = a.rank.compareTo(b.rank);
    return rank == 0 ? a.order.compareTo(b.order) : rank;
  });
  return List.unmodifiable(matches.map((entry) => entry.symbol));
}

bool _sameMarket(TradeSymbol? current, TradeSymbol result) =>
    current?.source == result.source && current?.code == result.code;

/// An owned full-height chart route. Results scroll separately from search
/// controls, so opening the keyboard does not drag the input off-screen.
Future<TradeSymbol?> showPreviewSymbolPicker(
  BuildContext context, {
  Future<List<TradeSymbol>>? brokerIndices,
  List<TradeSymbol> spotCatalog = const [],
  bool authoritativeBrokerCatalog = false,
  TradeSymbol? currentSymbol,
}) => Navigator.of(context).push<TradeSymbol>(
  PageRouteBuilder<TradeSymbol>(
    fullscreenDialog: true,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, __, ___) =>
        Preview34SymbolPicker(
          brokerIndices: brokerIndices,
          spotCatalog: spotCatalog,
          currentSymbol: currentSymbol,
          authoritativeBrokerCatalog: authoritativeBrokerCatalog,
        ),
  ),
);

class Preview34SymbolPicker extends StatefulWidget {
  const Preview34SymbolPicker({
    super.key,
    this.brokerIndices,
    this.spotCatalog = const [],
    this.authoritativeBrokerCatalog = false,
    this.currentSymbol,
  });
  final Future<List<TradeSymbol>>? brokerIndices;
  final List<TradeSymbol> spotCatalog;
  final bool authoritativeBrokerCatalog;
  final TradeSymbol? currentSymbol;
  @override
  State<Preview34SymbolPicker> createState() => _Preview34SymbolPickerState();
}

class _Preview34SymbolPickerState extends State<Preview34SymbolPicker> {
  bool _hasKind(InstrumentKind kind) => _extra.any((symbol) => symbol.kind == kind);

  String _query = '';
  InstrumentKind? _category;
  bool _didSelect = false;
  List<TradeSymbol> _extra = const [];
  int _catalogGeneration = 0;
  bool _catalogPending = false;
  bool _catalogUnavailable = false;
  late List<TradeSymbol> _spot = previewChartSpotCatalog(widget.spotCatalog);

  List<TradeSymbol> _matches(String raw) => previewFindSymbols(
    raw, category: _category, extra: [..._spot, ..._extra],
    showLocalBroker: !widget.authoritativeBrokerCatalog,
    showLocalSpot: false,
  );

  @override
  void initState() {
    super.initState();
    _loadBrokerIndices();
  }

  @override
  void didUpdateWidget(covariant Preview34SymbolPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.spotCatalog, widget.spotCatalog)) {
      _spot = previewChartSpotCatalog(widget.spotCatalog);
    }
    if (!identical(oldWidget.brokerIndices, widget.brokerIndices)) {
      _extra = const [];
      if (_category == InstrumentKind.equityIndex ||
          _category == InstrumentKind.brokerMarket) {
        _category = null;
      }
      _loadBrokerIndices();
    }
  }

  Future<void> _loadBrokerIndices() async {
    final generation = ++_catalogGeneration;
    final source = widget.brokerIndices;
    _catalogPending = source != null;
    _catalogUnavailable = false;
    if (source == null) return;
    try {
      final symbols = await source;
      if (!mounted || generation != _catalogGeneration) return;
      setState(() {
        _extra = List.unmodifiable(symbols.where((s) => s.source == TradeSource.ctrader));
        _catalogPending = false;
      });
    } catch (_) {
      if (!mounted || generation != _catalogGeneration) return;
      setState(() {
        _catalogPending = false;
        _catalogUnavailable = true;
      });
    }
  }

  void _select(TradeSymbol symbol) {
    // A rapid second activation must not pop the underlying chart route.
    if (_didSelect || ModalRoute.of(context)?.isCurrent != true) return;
    _didSelect = true;
    Navigator.of(context).pop(symbol);
  }

  void _submit(String raw) {
    // Do not pick on a blank or provider-only search, even if the category
    // or catalog currently contains just one symbol.
    if (raw.split(':').last.replaceAll(_symbolSeparators, '').isEmpty) return;
    // An outstanding provider catalog may still contain the same ticker.
    // Tapping the specific row or specifying its venue remains available.
    if (_catalogPending && !raw.contains(':')) return;
    final choices = _matches(raw);
    // An exact catalog code must not be blocked by prefix suggestions, but
    // never resolve a collision between venues or between normalized codes.
    final enteredCode = raw.split(':').last.trim().toLowerCase();
    final literal = choices
        .where((symbol) => symbol.code.toLowerCase() == enteredCode)
        .take(2)
        .toList(growable: false);
    if (literal.isNotEmpty) {
      if (literal.length == 1) _select(literal.single);
      return;
    }
    final exact = choices.where((symbol) => previewExplicitTicker(raw, symbol))
        .take(2)
        .toList(growable: false);
    if (exact.isNotEmpty) {
      if (exact.length == 1) _select(exact.single);
      return;
    }
    if (choices.length == 1) _select(choices.single);
  }

  Future<void> _chooseCategory() async {
    FocusManager.instance.primaryFocus?.unfocus();
    // The selected All item (kind:null) is distinct from dismissing the sheet.
    final selected = await showPreviewPanel<({InstrumentKind? kind})>(
      context,
      previewLabel(context, 'فئات الأصول', 'Asset categories'),
      Builder(
        builder: (panel) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final kind in <InstrumentKind?>[
              null,
              InstrumentKind.crypto,
              InstrumentKind.forex,
              InstrumentKind.gold,
              if (_hasKind(InstrumentKind.equityIndex)) InstrumentKind.equityIndex,
              if (_hasKind(InstrumentKind.brokerMarket)) InstrumentKind.brokerMarket,
            ])
              Semantics(
                selected: _category == kind,
                child: PreviewRow(
                  key: ValueKey(
                    'preview34-search-option-${kind?.name ?? 'all'}',
                  ),
                  title: previewKind(panel, kind),
                  trailing: _category == kind
                      ? Padding(
                          padding: const EdgeInsetsDirectional.only(end: 14),
                          child: PreviewGlyph(
                            Icons.check,
                            size: 16,
                            color: PreviewPalette.of(panel).accent,
                          ),
                        )
                      : null,
                  onTap: () => Navigator.pop(panel, (kind: kind)),
                ),
              ),
          ],
        ),
      ),
      fitContent: true,
    );
    if (mounted &&
        selected != null &&
        ModalRoute.of(context)?.isCurrent == true) {
      setState(() => _category = selected.kind);
    }
  }

  Widget _compactCategory(BuildContext context) => PreviewAction(
    key: const ValueKey('preview34-search-compact-category'),
    label: previewLabel(
      context,
      'فئة الأصول: ${previewKind(context, _category)}',
      'Asset category: ${previewKind(context, _category)}',
    ),
    icon: Icons.tune,
    selected: _category != null,
    flatSelection: true,
    tabIndicator: true,
    onPressed: _chooseCategory,
  );

  @override
  Widget build(BuildContext context) {
    final choices = _matches(_query).toList();
    // Prefer the active admitted instrument only for the empty search. Do
    // not synthesize a catalog entry or override exact typed-match ranking.
    if (_query.trim().isEmpty) {
      final active = choices.indexWhere((s) => _sameMarket(widget.currentSymbol, s));
      if (active > 0) choices.insert(0, choices.removeAt(active));
    }
    final codeCounts = <String, int>{};
    for (final symbol in choices) {
      codeCounts.update(
        symbol.code.toUpperCase(),
        (value) => value + 1,
        ifAbsent: () => 1,
      );
    }
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: p.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, room) {
            // Keep the input and a result viewport on a very short window,
            // such as a landscape phone with its keyboard open.
            final showHeading = room.maxHeight >= 184;
            final largeText = MediaQuery.textScalerOf(context).scale(13) > 20;
            final showCategories =
                room.maxHeight >= 232 &&
                room.maxWidth >= (largeText ? 360 : 285);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHeading)
                  PreviewChromeBar(
                    key: const ValueKey('preview34-symbol-search-header'),
                    title: l('البحث عن رمز', 'Symbol search'),
                    actions: [
                      if (!showCategories) _compactCategory(context),
                      PreviewAction(
                        label: l('إغلاق', 'Close'),
                        icon: Icons.close,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: PreviewSearch(
                          label: l(
                            'ابحث عن رمز أو سوق',
                            'Search symbol or venue',
                          ),
                          onChanged: (value) => setState(() => _query = value),
                          onSubmitted: _submit,
                        ),
                      ),
                      if (!showHeading && !showCategories)
                        _compactCategory(context),
                      if (!showHeading)
                        PreviewAction(
                          key: const Key('preview34-symbol-compact-close'),
                          label: l('إغلاق', 'Close'),
                          icon: Icons.close,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                    ],
                  ),
                ),
                if (showCategories)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8, end: 8),
                    child: PreviewMarketFilters(
                      selected: _category,
                      includeIndices: _hasKind(InstrumentKind.equityIndex),
                      includeBrokerMarkets: _hasKind(InstrumentKind.brokerMarket),
                      onSelect: (kind) => setState(() => _category = kind),
                    ),
                  ),
                if (room.maxHeight >= 300)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 14, 6),
                    child: Semantics(
                      liveRegion: _catalogPending || _catalogUnavailable,
                      child: Text(
                        _catalogPending
                            ? l(
                                'جارٍ تحميل رموز الوسيط',
                                'Loading broker symbols',
                              )
                            : _catalogUnavailable
                            ? l(
                                'كتالوج الوسيط غير متاح؛ البحث المحلي متاح',
                                'Broker catalog unavailable; local search is available',
                              )
                            : l(
                                '${choices.length} نتيجة',
                                '${choices.length} results',
                              ),
                        key: const ValueKey('preview34-symbol-results-status'),
                        style: TextStyle(color: p.muted, fontSize: 12),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 4),
                Expanded(
                  child: ListView.builder(
                    // Switching query/category must start a distinct result
                    // list at the beginning, not retain the old scroll offset.
                    key: ValueKey((_query, _category)),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: choices.isEmpty ? 1 : choices.length,
                    itemBuilder: (context, index) {
                      if (choices.isEmpty) {
                        return PreviewRow(
                          title: l('لا توجد نتائج', 'No matches'),
                          subtitle: l(
                            'جرّب رمزًا آخر أو غيّر الفئة.',
                            'Try another symbol or change the category.',
                          ),
                          trailing: _category == null
                              ? null
                              : PreviewAction(
                                  key: const ValueKey(
                                    'preview34-search-clear-category',
                                  ),
                                  label: l('كل الفئات', 'All categories'),
                                  icon: Icons.close,
                                  onPressed: () =>
                                      setState(() => _category = null),
                                ),
                        );
                      }
                      final symbol = choices[index];
                      return _SymbolResult(
                        key: ValueKey(
                          codeCounts[symbol.code.toUpperCase()] == 1
                              ? 'preview34-pick-${symbol.code}'
                              : 'preview34-pick-${symbol.source.name}-${symbol.code}',
                        ),
                        symbol: symbol,
                        current: _sameMarket(widget.currentSymbol, symbol),
                        onSelect: () => _select(symbol),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SymbolResult extends StatelessWidget {
  const _SymbolResult({
    super.key,
    required this.symbol,
    required this.current,
    required this.onSelect,
  });
  final TradeSymbol symbol;
  final bool current;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final venue = previewVenue(symbol);
    final name = previewInstrumentTitle(context, symbol);
    final kind = [
      if (symbol.brokerAssetClass case final assetClass?) assetClass,
      if (symbol.brokerCategory case final category?)
        if (category != symbol.brokerAssetClass) category,
    ].join(' · ');
    final classification = kind.isEmpty ? previewKind(context, symbol.kind) : kind;
    final currentLabel = previewLabel(context, 'الرمز الحالي', 'Current symbol');
    final identityLabel = '${symbol.code} · $name · $venue · $classification';
    return PreviewTapRegion(
      label: current ? '$identityLabel · $currentLabel' : identityLabel,
      selected: current,
      onTap: onSelect,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final scale = MediaQuery.textScalerOf(context).scale(11) / 11;
          // Keep identity and venue available on elevated text sizes
          // instead of letting the subtitle and provider compete.
          final stacked = bounds.maxWidth < 240 * scale;
          final venueStyle = TextStyle(
            color: p.ink,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          );
          final kindStyle = TextStyle(color: p.muted, fontSize: 10);
          final identity = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                symbol.code,
                textDirection: TextDirection.ltr,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                name,
                maxLines: stacked ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
              if (current)
                Text(
                  currentLabel,
                  key: const Key('preview34-symbol-current-marker'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.accent, fontSize: 11, fontWeight: FontWeight.w600,
                  ),
                ),
              if (stacked) ...[
                const SizedBox(height: 3),
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    Text(
                      venue,
                      textDirection: TextDirection.ltr,
                      style: venueStyle,
                    ),
                    Text(classification, style: kindStyle),
                  ],
                ),
              ],
            ],
          );
          return DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.line)),
            ),
            child: ConstrainedBox(
              key: ValueKey(
                stacked
                    ? 'preview34-symbol-stacked-${symbol.code}'
                    : 'preview34-symbol-inline-${symbol.code}',
              ),
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 12, 6),
                child: Row(
                  children: [
                    Expanded(child: identity),
                    if (!stacked)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: bounds.maxWidth * .33,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              venue,
                              textDirection: TextDirection.ltr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: venueStyle,
                            ),
                            Text(
                              classification,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: kindStyle,
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(width: 8),
                    PreviewGlyph(
                      current ? Icons.check : Icons.chevron_right,
                      color: current ? p.accent : p.muted,
                      size: 15,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
