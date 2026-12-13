import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import 'preview34_glyph.dart';
import 'preview34_market_table.dart';
import 'preview34_ui.dart';

final _symbolSeparators = RegExp(r'[\s/._-]+');
final _querySeparators = RegExp(r'[\s:/. _-]+');

/// Accepts familiar pasted forms such as XAU/USD and venue:code. The venue
/// qualifier only narrows the approved catalog; it never creates a provider.
List<TradeSymbol> previewFindSymbols(String raw, {InstrumentKind? category}) {
  final query = raw.toLowerCase().trim();
  final split = query.split(':');
  if (split.length > 2 || (split.length == 2 && split.first.trim().isEmpty)) {
    return const [];
  }
  final qualifier = split.length == 2 ? split.first.trim() : null;
  final name = split.last.trim();
  final compact = name.replaceAll(_symbolSeparators, '');
  final words = name.split(_querySeparators).where((word) => word.isNotEmpty);
  final matches = <({TradeSymbol symbol, int rank, int order})>[];
  for (final (order, symbol) in tradeSymbols.indexed) {
    if (category != null && symbol.kind != category) continue;
    if (qualifier != null) {
      final venue = previewVenue(symbol).toLowerCase();
      if (qualifier != venue && qualifier != venue.split(' ').first) continue;
    }
    if (name.isEmpty) {
      matches.add((symbol: symbol, rank: 3, order: order));
      continue;
    }
    final code = symbol.code.toLowerCase();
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

/// An owned full-height chart route. Results scroll separately from search
/// controls, so opening the keyboard does not drag the input off-screen.
Future<TradeSymbol?> showPreviewSymbolPicker(BuildContext context) =>
    Navigator.of(context).push<TradeSymbol>(
      PageRouteBuilder<TradeSymbol>(
        fullscreenDialog: true,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => const Preview34SymbolPicker(),
      ),
    );

class Preview34SymbolPicker extends StatefulWidget {
  const Preview34SymbolPicker({super.key});
  @override
  State<Preview34SymbolPicker> createState() => _Preview34SymbolPickerState();
}

class _Preview34SymbolPickerState extends State<Preview34SymbolPicker> {
  String _query = '';
  InstrumentKind? _category;
  bool _didSelect = false;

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
    final choices = previewFindSymbols(raw, category: _category);
    if (choices.length == 1) _select(choices.single);
  }

  @override
  Widget build(BuildContext context) {
    final choices = previewFindSymbols(_query, category: _category);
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
            final showCategories = room.maxHeight >= 232;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHeading)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: p.line)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 16,
                            ),
                            child: Semantics(
                              header: true,
                              child: Text(
                                l('البحث عن رمز', 'Symbol search'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: p.ink,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        PreviewAction(
                          label: l('إغلاق', 'Close'),
                          icon: Icons.close,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: PreviewSearch(
                          label:
                              l('ابحث عن رمز أو سوق', 'Search symbol or venue'),
                          onChanged: (value) => setState(() => _query = value),
                          onSubmitted: _submit,
                        ),
                      ),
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
                      onSelect: (kind) => setState(() => _category = kind),
                    ),
                  ),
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
                        );
                      }
                      final symbol = choices[index];
                      return _SymbolResult(
                        key: ValueKey('preview34-pick-${symbol.code}'),
                        symbol: symbol,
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

class _SymbolResult extends StatefulWidget {
  const _SymbolResult({
    super.key,
    required this.symbol,
    required this.onSelect,
  });
  final TradeSymbol symbol;
  final VoidCallback onSelect;

  @override
  State<_SymbolResult> createState() => _SymbolResultState();
}

class _SymbolResultState extends State<_SymbolResult> {
  bool _focusVisible = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final symbol = widget.symbol;
    final p = PreviewPalette.of(context);
    final venue = previewVenue(symbol);
    final name = previewInstrumentTitle(context, symbol);
    final kind = previewKind(context, symbol.kind);
    return FocusableActionDetector(
      onShowFocusHighlight: (value) => setState(() => _focusVisible = value),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onSelect();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        label: '${symbol.code} · $name · $venue · $kind',
        onTap: widget.onSelect,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onSelect,
          child: Container(
            decoration: BoxDecoration(
              color: _pressed || _focusVisible ? p.layer : null,
            ),
            foregroundDecoration: _focusVisible
                ? BoxDecoration(border: Border.all(color: p.accent))
                : null,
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
                    if (stacked) ...[
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        children: [
                          Text(venue,
                              textDirection: TextDirection.ltr,
                              style: venueStyle),
                          Text(kind, style: kindStyle),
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
                    key: ValueKey(stacked
                        ? 'preview34-symbol-stacked-${symbol.code}'
                        : 'preview34-symbol-inline-${symbol.code}'),
                    constraints: const BoxConstraints(minHeight: 52),
                    child: Padding(
                      padding:
                          const EdgeInsetsDirectional.fromSTEB(14, 6, 12, 6),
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
                                  Text(venue,
                                      textDirection: TextDirection.ltr,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: venueStyle),
                                  Text(kind,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: kindStyle),
                                ],
                              ),
                            ),
                          const SizedBox(width: 8),
                          PreviewGlyph(
                            Directionality.of(context) == TextDirection.rtl
                                ? Icons.chevron_left
                                : Icons.chevron_right,
                            color: p.muted,
                            size: 15,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
