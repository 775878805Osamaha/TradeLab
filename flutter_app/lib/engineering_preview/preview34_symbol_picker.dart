import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import 'preview34_ui.dart';

class Preview34SymbolPicker extends StatefulWidget {
  const Preview34SymbolPicker({super.key});
  @override
  State<Preview34SymbolPicker> createState() => _Preview34SymbolPickerState();
}

class _Preview34SymbolPickerState extends State<Preview34SymbolPicker> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final needle = _query.trim().toLowerCase();
    final choices = tradeSymbols
        .where(
          (s) =>
              s.code.toLowerCase().contains(needle) ||
              s.title.contains(needle) ||
              s.source.name.contains(needle),
        )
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
        if (choices.isEmpty)
          PreviewRow(
            title: previewLabel(context, 'لا توجد نتائج', 'No results'),
          ),
        for (final symbol in choices)
          PreviewRow(
            title: symbol.code,
            subtitle: symbol.source == TradeSource.binance
                ? 'Binance'
                : 'cTrader',
            onTap: () => Navigator.of(context).pop(symbol),
          ),
      ],
    );
  }
}
