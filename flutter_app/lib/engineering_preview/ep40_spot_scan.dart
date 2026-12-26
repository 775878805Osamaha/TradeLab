import 'package:flutter/material.dart';

import 'preview34_market_table.dart';
import 'preview34_ui.dart';

/// Applies only to the provider-checked, time-filtered rows of the current
/// Spot page. An absent 24h window cannot satisfy a trade-count filter.
final class Ep40SpotScan {
  const Ep40SpotScan({this.minPrice, this.maxPrice,
      this.minChange, this.maxChange, this.minTrades});
  final double? minPrice, maxPrice, minChange, maxChange;
  final int? minTrades;

  bool get active => minPrice != null || maxPrice != null ||
      minChange != null || maxChange != null || minTrades != null;

  bool accepts(PreviewMarketStat? row) {
    if (!active) return true;
    if (row == null || !row.last.isFinite || row.last <= 0 ||
        !row.changePercent.isFinite) {
      return false;
    }
    final count = row.rollingWindow?.tradeCount;
    return (minPrice == null || row.last >= minPrice!) &&
        (maxPrice == null || row.last <= maxPrice!) &&
        (minChange == null || row.changePercent >= minChange!) &&
        (maxChange == null || row.changePercent <= maxChange!) &&
        (minTrades == null || count != null && count >= minTrades!);
  }

  List<String> get values => [
    for (final n in [minPrice, maxPrice, minChange, maxChange, minTrades])
      n?.toString() ?? '',
  ];

  static Ep40SpotScan? parse(List<String> raw) {
    if (raw.length != 5) return null;
    final numbers = <double?>[];
    for (final (index, input) in raw.indexed) {
      final value = input.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹٫]'), (m) {
        final n = m[0]!.codeUnitAt(0);
        return n == 0x66b ? '.' : (n - (n >= 0x6f0 ? 0x6f0 : 0x660)).toString();
      });
      if (value.isEmpty) {
        numbers.add(null);
        continue;
      }
      final valid = index == 4 ? RegExp(r'^[0-9]{1,15}$')
          : RegExp(r'^-?[0-9]{1,16}(?:\.[0-9]{1,18})?(?:e-[0-9]{1,2})?$');
      final n = double.tryParse(value);
      if (!valid.hasMatch(value) || n == null || !n.isFinite ||
          index < 2 && n <= 0 || index >= 2 && n < -100) {
        return null;
      }
      numbers.add(n);
    }
    for (final start in [0, 2]) {
      final low = numbers[start], high = numbers[start + 1];
      if (low != null && high != null && low > high) return null;
    }
    return Ep40SpotScan(minPrice: numbers[0], maxPrice: numbers[1],
        minChange: numbers[2], maxChange: numbers[3], minTrades: numbers[4]?.toInt());
  }
}

final class Ep40SpotScanEditor extends StatefulWidget {
  const Ep40SpotScanEditor(this.initial, {super.key});
  final Ep40SpotScan initial;

  @override
  State<Ep40SpotScanEditor> createState() => _ScanEditorState();
}

class _ScanEditorState extends State<Ep40SpotScanEditor> {
  late final _fields = widget.initial.values;
  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final scan = Ep40SpotScan.parse(_fields);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('يفحص الأسعار الحديثة في الصفحة الحالية فقط. اترك الحقل فارغًا لتجاهله.',
            'Scans fresh quotes on this page only. Blank fields impose no limit.')),
        for (final (i, label) in [
          l('أدنى سعر USDT', 'Minimum price in USDT'),
          l('أقصى سعر USDT', 'Maximum price in USDT'),
          l('أدنى تغير 24 ساعة %', 'Minimum 24h change %'),
          l('أقصى تغير 24 ساعة %', 'Maximum 24h change %'),
          l('أدنى عدد صفقات 24 ساعة', 'Minimum 24h trades'),
        ].indexed)
          TextFormField(
            key: ValueKey('ep40-scan-field-$i'),
            initialValue: _fields[i],
            textDirection: TextDirection.ltr,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.numberWithOptions(
                signed: i == 2 || i == 3, decimal: i != 4),
            maxLength: 40,
            decoration: InputDecoration(labelText: label, counterText: ''),
            onChanged: (text) => setState(() => _fields[i] = text),
          ),
        if (scan == null)
          Text(l('تحقق من الأرقام وترتيب الحدود.', 'Check numbers and range order.'),
              key: const Key('ep40-scan-error')),
        Wrap(children: [
          PreviewAction(key: const Key('ep40-scan-apply'),
            label: l('تطبيق', 'Apply'), showLabel: true,
            onPressed: scan == null ? null : () => Navigator.pop(context, scan)),
          PreviewAction(key: const Key('ep40-scan-clear'),
            label: l('مسح الشروط', 'Clear filters'), showLabel: true,
            onPressed: () => Navigator.pop(context, const Ep40SpotScan())),
        ]),
      ]),
    );
  }
}
