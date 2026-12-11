import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import 'preview34_ui.dart';
import 'preview34_market_table.dart';

class Preview34SymbolPicker extends StatefulWidget {
  const Preview34SymbolPicker({super.key});
  @override
  State<Preview34SymbolPicker> createState() => _Preview34SymbolPickerState();
}

class _Preview34SymbolPickerState extends State<Preview34SymbolPicker> {
  String _query = '';
  InstrumentKind? _category;
  @override
  Widget build(BuildContext context) {
    final choices = tradeSymbols
        .where((symbol) =>
            (_category == null || symbol.kind == _category) &&
            previewMatches(symbol, _query))
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: PreviewSearch(
            label: previewLabel(context, 'ابحث عن رمز', 'Search symbols'),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        PreviewMarketFilters(
            selected: _category,
            onSelect: (kind) => setState(() => _category = kind)),
        if (choices.isEmpty)
          PreviewRow(
            title: previewLabel(context, 'لا توجد نتائج', 'No results'),
          ),
        for (final symbol in choices)
          PreviewRow(
            title: symbol.code,
            subtitle:
                '${previewInstrumentTitle(context, symbol)} · ${previewVenue(symbol)}',
            trailing: Padding(
                padding: const EdgeInsetsDirectional.only(end: 12),
                child: Text(previewKind(context, symbol.kind),
                    style: Theme.of(context).textTheme.labelSmall)),
            onTap: () => Navigator.of(context).pop(symbol),
          ),
      ],
    );
  }
}
