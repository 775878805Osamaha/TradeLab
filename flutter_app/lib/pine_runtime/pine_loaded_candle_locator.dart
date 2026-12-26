part of 'pine_viewport_gesture_pane.dart';

/// An exact lookup into the already loaded, revealed raw prefix. It never
/// rounds to a bucket, chooses a nearest candle, or accesses a provider.
abstract final class PineLoadedCandleLocator {
  static PineChartCandle? lookup(String input,
      List<int> opens, List<PineChartCandle> rows, List<TradeCandle> market) {
    if (input.length > 32 || opens.length != rows.length ||
        rows.length != market.length) return null;
    var normalized = PinePositionScenario._normalizeNumber(input);
    if (RegExp(r'^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}$').hasMatch(normalized)) {
      normalized += ':00';
    }
    final index = PineDrawingMarketCoordinates.candleIndex(normalized, opens);
    if (index == null) return null;
    final row = rows[index];
    final raw = market[index];
    if (!row.confirmed || !identical(row.candle, raw) ||
        row.openUtcMs != opens[index] || row.closeUtcMs <= row.openUtcMs ||
        !raw.close.isFinite) return null;
    return row;
  }
}

final class _PineLoadedCandleLocatorPanel extends StatefulWidget {
  const _PineLoadedCandleLocatorPanel({
    required this.lookup,
    required this.first,
    required this.last,
  });

  final PineChartCandle? Function(String) lookup;
  final int first, last;

  @override
  State<_PineLoadedCandleLocatorPanel> createState() => _LocatorPanelState();
}

final class _LocatorPanelState extends State<_PineLoadedCandleLocatorPanel> {
  final _input = TextEditingController();
  bool _missing = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    final row = widget.lookup(_input.text);
    if (row == null) {
      setState(() => _missing = true);
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context, row);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    String time(int ms) => PineDrawingMarketCoordinates.utcLabel(ms);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('أدخل وقت افتتاح شمعة مؤكدة ومحمّلة. لن تُجلب بيانات إضافية.',
            'Enter the open time of a confirmed, loaded candle. No data is downloaded.')),
        const SizedBox(height: 8),
        Text(l('حدود النافذة المحمّلة · UTC', 'Loaded window bounds · UTC')),
        Text('${time(widget.first)}\n${time(widget.last)}',
            textDirection: TextDirection.ltr),
        TextField(
          key: const Key('loaded-candle-utc'),
          controller: _input,
          textDirection: TextDirection.ltr,
          maxLength: 32,
          keyboardType: TextInputType.datetime,
          textInputAction: TextInputAction.go,
          decoration: InputDecoration(counterText: '',
            labelText: l('افتتاح الشمعة · UTC', 'Candle open · UTC'),
            hintText: 'YYYY-MM-DD HH:mm:ss'),
          onChanged: (_) {
            if (_missing) setState(() => _missing = false);
          },
          onSubmitted: (_) => _submit(),
        ),
        if (_missing)
          Semantics(liveRegion: true, child: Text(
            l('لا توجد شمعة مؤكدة في هذا الوقت ضمن البيانات المحمّلة.',
                'No confirmed loaded candle at that exact time.'),
            key: const Key('loaded-candle-not-found'),
          )),
        const SizedBox(height: 6),
        PreviewAction(
          key: const Key('loaded-candle-locate'),
          label: l('انتقل إلى الشمعة', 'Locate candle'),
          showLabel: true,
          icon: Icons.search,
          onPressed: _submit,
        ),
      ]),
    );
  }
}
