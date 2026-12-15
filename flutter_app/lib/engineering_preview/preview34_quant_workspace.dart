import 'package:flutter/material.dart';

import 'preview34_ui.dart';

typedef PreviewQuantWindowId = (String, int, int);

/// Summary only. No candles, credentials, strategies or broker/account data.
@immutable
final class PreviewQuantWindow {
  const PreviewQuantWindow({
    required this.interval,
    required this.firstClose,
    required this.lastClose,
    required this.samples,
    required this.btc,
    required this.eth,
    required this.correlation,
  });

  final String interval;
  final int firstClose, lastClose, samples;
  final double btc, eth;
  final double? correlation;

  PreviewQuantWindowId get id => (interval, firstClose, lastClose);

  bool get isValid {
    final size = switch (interval) { '5m' => 300000, '15m' => 900000, _ => 0 };
    final r = correlation;
    return size > 0 &&
        firstClose > 0 &&
        lastClose <= 253402300799999 &&
        firstClose % size == 0 &&
        lastClose - firstClose == samples * size &&
        samples >= 7 &&
        samples <= 255 &&
        btc.isFinite &&
        eth.isFinite &&
        (r == null || (r.isFinite && r.abs() <= 1));
  }
}

enum PreviewQuantAdd { added, existing, full, invalid }

/// App-session research shelf. Clearing or exiting the app removes summaries.
class PreviewQuantWorkspace extends ChangeNotifier {
  final _windows = <PreviewQuantWindow>[];
  List<PreviewQuantWindow> get windows => List.unmodifiable(_windows);

  PreviewQuantAdd add(PreviewQuantWindow candidate) {
    if (!candidate.isValid) return PreviewQuantAdd.invalid;
    if (_windows.any((w) => w.id == candidate.id))
      return PreviewQuantAdd.existing;
    if (_windows.length >= 2) return PreviewQuantAdd.full;
    _windows.add(candidate);
    notifyListeners();
    return PreviewQuantAdd.added;
  }

  void remove(PreviewQuantWindowId id) {
    final original = _windows.length;
    _windows.removeWhere((w) => w.id == id);
    if (original != _windows.length) notifyListeners();
  }
}

class Preview34QuantWorkspaceScreen extends StatefulWidget {
  const Preview34QuantWorkspaceScreen({super.key, required this.workspace});
  final PreviewQuantWorkspace workspace;

  @override
  State<Preview34QuantWorkspaceScreen> createState() =>
      _Preview34QuantWorkspaceScreenState();
}

class _Preview34QuantWorkspaceScreenState
    extends State<Preview34QuantWorkspaceScreen> {
  PreviewQuantWindowId? _selection;
  bool _compare = false;

  static String _date(int ms) =>
      '${DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC';
  static String _log(double n) =>
      '${n > 0 ? '+' : ''}${(100 * n).toStringAsFixed(3)}%';

  Widget _window(BuildContext context, PreviewQuantWindow window) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    Widget field(String label, String value, {bool literal = true}) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: p.muted, fontSize: 12)),
              Text(value,
                  textDirection: literal ? TextDirection.ltr : null,
                  style: TextStyle(
                      color: p.ink, fontSize: 14, fontWeight: FontWeight.w600)),
            ],
          ),
        );
    final r = window.correlation;
    return Container(
      key: ValueKey(
          'preview-quant-window-${window.interval}-${window.firstClose}-${window.lastClose}'),
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
          color: p.layer,
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Binance Spot · ${window.interval}',
            textDirection: TextDirection.ltr,
            style: TextStyle(
                color: p.ink, fontSize: 16, fontWeight: FontWeight.w700)),
        field(l('نطاق الإغلاقات', 'Closed window'),
            '${_date(window.firstClose)}\n${_date(window.lastClose)}'),
        field(l('أزواج العوائد / الشموع', 'Return pairs / candles'),
            '${window.samples} / ${window.samples + 1}'),
        field('BTCUSDT · ln(Cₙ/C₀)', _log(window.btc)),
        field('ETHUSDT · ln(Cₙ/C₀)', _log(window.eth)),
        field(
            l('ارتباط بيرسون للعوائد', 'Pearson return correlation'),
            r?.toStringAsFixed(4) ??
                l('غير معرّف: التباين صفري', 'Undefined: zero variance'),
            literal: r != null),
        TextButton(
          key: ValueKey(
              'preview-quant-remove-${window.interval}-${window.firstClose}-${window.lastClose}'),
          onPressed: () {
            setState(() {
              if (_selection == window.id) _selection = null;
              _compare = false;
            });
            widget.workspace.remove(window.id);
          },
          child: Text(l('إزالة هذه النافذة', 'Remove this window')),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Scaffold(
      key: const Key('preview-quant-workspace'),
      backgroundColor: p.surface,
      body: SafeArea(
          child: Column(children: [
        PreviewChromeBar(
            title: l('مختبر الأبحاث الكمية', 'Quant research lab'),
            actions: [
              PreviewAction(
                  key: const Key('preview-quant-back'),
                  label: l('رجوع', 'Back'),
                  icon: Icons.arrow_back,
                  onPressed: () => Navigator.pop(context)),
            ]),
        Expanded(
            child: ListenableBuilder(
          listenable: widget.workspace,
          builder: (context, _) {
            final entries = widget.workspace.windows;
            final selected =
                entries.where((w) => w.id == _selection).firstOrNull ??
                    entries.firstOrNull;
            return ListView(
              key: const Key('preview-quant-scroll'),
              padding: const EdgeInsets.all(12),
              children: [
                Text(l('سجل أبحاث هذه الجلسة', 'Research in this session'),
                    style: TextStyle(
                        color: p.ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                    l('أضف نافذتين كحد أقصى من بحث مقارنة الأسواق. لا تنزيل جديد ولا توقعات.',
                        'Add up to two verified windows from Market comparison research. No new downloads or forecasts.'),
                    style: TextStyle(color: p.muted)),
                const SizedBox(height: 12),
                if (selected == null)
                  Text(l('لم تُضف نوافذ بعد.', 'No windows added yet.'),
                      key: const Key('preview-quant-empty'),
                      style: TextStyle(color: p.ink))
                else ...[
                  if (entries.length == 2) ...[
                    LayoutBuilder(builder: (context, bounds) {
                      final controls = <Widget>[
                        for (final (index, window) in entries.indexed)
                          PreviewAction(
                            key: ValueKey('preview-quant-select-$index'),
                            label:
                                l('نافذة ${index + 1}', 'Window ${index + 1}'),
                            showLabel: true,
                            selected: !_compare && selected.id == window.id,
                            onPressed: () => setState(() {
                              _selection = window.id;
                              _compare = false;
                            }),
                          ),
                      ];
                      if (bounds.maxWidth < 250)
                        return Column(children: controls);
                      return Row(children: [
                        Expanded(child: controls.first),
                        const SizedBox(width: 6),
                        Expanded(child: controls.last),
                      ]);
                    }),
                    OutlinedButton(
                      key: const Key('preview-quant-compare'),
                      onPressed: () => setState(() => _compare = !_compare),
                      child: Text(_compare
                          ? l('عرض نافذة واحدة', 'Show one window')
                          : l('عرض النافذتين', 'Show both windows')),
                    ),
                    const SizedBox(height: 5),
                  ],
                  if (_compare && entries.length == 2)
                    LayoutBuilder(builder: (context, constraints) {
                      final cards = [
                        for (final window in entries) _window(context, window)
                      ];
                      if (constraints.maxWidth < 560) {
                        return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: cards);
                      }
                      return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: cards.first),
                            const SizedBox(width: 10),
                            Expanded(child: cards.last),
                          ]);
                    })
                  else
                    _window(context, selected),
                ],
              ],
            );
          },
        )),
      ])),
    );
  }
}
