import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard;

import '../widgets/trade_design_system.dart';
import 'ep40_market_intelligence_capture.dart';
import 'preview34_ui.dart';

Ep40MarketCapture _decodeSnapshot((String, int) data) =>
    Ep40MarketCapture.parse(data.$1, nowMs: data.$2);

/// Research-only local viewer. Clipboard reads require a deliberate tap.
/// Nothing is written to the archive, the trading desk or the model context.
class Ep40MarketIntelligence extends StatefulWidget {
  const Ep40MarketIntelligence({super.key, this.current});

  final bool Function()? current;

  @override
  State<Ep40MarketIntelligence> createState() => _Ep40MarketIntelligenceState();
}

class _Ep40MarketIntelligenceState extends State<Ep40MarketIntelligence> {
  Ep40MarketCapture? _capture;
  bool _loading = false, _bids = true;
  Ep40CaptureFault? _failure;
  final _filter = TextEditingController();

  bool get _active => mounted && ModalRoute.of(context)?.isCurrent == true &&
      (widget.current?.call() ?? true);

  void _reset() {
    _filter.clear();
    _capture = null;
    _failure = null;
    _bids = true;
  }

  Future<void> _paste() async {
    if (_loading || !_active) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _reset();
      _loading = true;
    });
    Ep40MarketCapture? result;
    var fault = Ep40CaptureFault.malformed;
    try {
      final raw = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!_active || raw == null) return;
      if (raw.length > Ep40MarketCapture.maxBytes) {
        fault = Ep40CaptureFault.limit;
        return;
      }
      final input = (raw, DateTime.now().millisecondsSinceEpoch);
      result = raw.length > 8192
          ? await compute(_decodeSnapshot, input)
          : _decodeSnapshot(input);
    } on Ep40CaptureError catch (error) {
      fault = error.fault;
    } on Object {
      // No provider text or platform errors in diagnostics.
      result = null;
    } finally {
      if (mounted) {
        final valid = _active;
        setState(() {
          _loading = false;
          _capture = valid ? result : null;
          _failure = valid && result == null ? fault : null;
        });
      }
    }
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  String l(String ar, String en) => previewLabel(context, ar, en);

  String _reason(Ep40CaptureFault fault) => switch (fault) {
    Ep40CaptureFault.timing => l('وقت غير صالح أو تاريخ لاحق للاستلام أو الاستيراد.',
        'Invalid timestamp or event after receipt or import.'),
    Ep40CaptureFault.source => l('المصدر أو الأداة لا يطابقان نوع اللقطة.',
        'Source or instrument conflicts with the snapshot type.'),
    Ep40CaptureFault.scope => l('يقبل المختبر بيانات البحث المحفوظة فقط.',
        'Only offline research data is accepted.'),
    Ep40CaptureFault.identity => l('معرّف مكرر أو سوق توقعات مغلق.',
        'Duplicate identity or closed prediction market.'),
    Ep40CaptureFault.book => l('ترتيب المستويات أو الفارق يتعارض مع دفتر الأوامر.',
        'Levels or spread conflict with the order book.'),
    Ep40CaptureFault.limit => l('حجم اللقطة يتجاوز مليوني بايت.',
        'Snapshot exceeds 2,000,000 bytes.'),
    Ep40CaptureFault.malformed => l('تعذّر قبول اللقطة. تحقق من صيغة البيانات.',
        'Snapshot rejected. Check the data format.'),
  };

  Widget _metric(String title, String value) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: TextStyle(color: PreviewPalette.of(context).muted, fontSize: 12)),
      Text(value, textDirection: TextDirection.ltr,
          style: const TextStyle(fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _depth(Ep40Depth book) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _metric(l('الأداة', 'Instrument'), book.name),
      _metric(l('وقت دفتر الأوامر', 'Book time'), book.eventTime.toIso8601String()),
      Wrap(spacing: 20, children: [
        _metric(l('أفضل طلب شراء', 'Best bid'), book.bids.first.price),
        _metric(l('أفضل عرض بيع', 'Best ask'), book.asks.first.price),
        _metric(l('الفارق', 'Spread'), book.spread),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 12, children: [
        ChoiceChip(
          key: const Key('intelligence-bids'),
          label: Text('${l('طلبات الشراء', 'Bids')} (${book.bids.length})'),
          selected: _bids,
          onSelected: (_) => setState(() => _bids = true),
        ),
        ChoiceChip(
          key: const Key('intelligence-asks'),
          label: Text('${l('عروض البيع', 'Asks')} (${book.asks.length})'),
          selected: !_bids,
          onSelected: (_) => setState(() => _bids = false),
        ),
      ]),
      const SizedBox(height: 8),
      _columns(l('السعر', 'Price'), l('الكمية', 'Size'), heading: true),
    ],
  );

  Widget _columns(String price, String size, {bool heading = false}) {
    Widget cell(String value) => Expanded(
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(value, textDirection: heading ? null : TextDirection.ltr,
            style: heading ? const TextStyle(fontWeight: FontWeight.bold) : null),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [cell(price), const SizedBox(width: 12), cell(size)]),
    );
  }

  Widget _observation(Ep40MarketObservation row) {
    if (row is Ep40Perpetual) {
      return WorkbenchSurface(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(row.name, textDirection: TextDirection.ltr,
              style: Theme.of(context).textTheme.titleMedium),
          Wrap(spacing: 20, children: [
            _metric(l('السعر المرجعي', 'Mark price'), row.mark),
            _metric(l('معدل التمويل', 'Funding rate'), row.funding),
            _metric(l('العقود المفتوحة', 'Open interest'), row.openInterest),
            _metric(l('القيمة الاسمية اليومية', 'Daily notional'), row.dayNotional),
          ]),
        ],
      ));
    }
    final event = row as Ep40Event;
    return WorkbenchSurface(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(event.name, style: Theme.of(context).textTheme.titleMedium),
        Wrap(spacing: 20, children: [
          _metric(l('حجم التداول', 'Volume'), event.volume),
          _metric(l('السيولة', 'Liquidity'), event.liquidity),
        ]),
        const SizedBox(height: 8),
        Text(l('أسعار عقود النتائج', 'Outcome contract prices')),
        for (final item in event.outcomes)
          _columns(item.label, item.price),
        ExpansionTile(
          key: ValueKey(event.marketId),
          tilePadding: EdgeInsets.zero,
          title: Text(l('شروط الحسم والمعرّفات', 'Resolution terms and IDs')),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          expandedAlignment: AlignmentDirectional.centerStart,
          children: [
            _metric(l('معرّف السوق', 'Market ID'), event.marketId),
            _metric(l('وقت التحديث', 'Updated'), event.updated.toIso8601String()),
            if (event.rules case final rules?) Text(rules),
            if (event.resolutionSource case final source?) Text(source),
            for (final item in event.outcomes) _metric(item.label, item.token),
          ],
        ),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final data = _capture;
    final first = data?.rows.first;
    final book = first is Ep40Depth ? first : null;
    final levels = _bids ? book?.bids : book?.asks;
    final search = _filter.text.trim().toLowerCase();
    final matches = data?.rows.where((row) =>
        row.name.toLowerCase().contains(search) ||
        (row is Ep40Event && row.marketId.contains(search))).toList() ?? const <Ep40MarketObservation>[];
    final palette = PreviewPalette.of(context);
    return Scaffold(
      key: const Key('ep40-market-intelligence'),
      backgroundColor: palette.surface,
      body: SafeArea(child: Column(children: [
        PreviewChromeBar(
          title: l('معلومات السوق', 'Market intelligence'),
          allowTwoTitleLines: true,
          actions: [
            IconButton(
              tooltip: l('رجوع', 'Back'),
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
        Expanded(child: ListView.builder(
          key: const Key('intelligence-scroll'),
          padding: const EdgeInsets.all(14),
          itemCount: 1 + (levels?.length ?? matches.length),
          itemBuilder: (context, index) {
            if (index > 0) {
              if (levels != null) {
                final level = levels[index - 1];
                return _columns(level.price, level.size);
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _observation(matches[index - 1]),
              );
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              WorkbenchSurface(highlight: true, child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  PreviewHeading(
                    title: l('لقطة محلية للبحث فقط', 'Offline research snapshot'),
                    subtitle: l('انسخ ملف JSON العام من public_intelligence.py ثم الصقه هنا. لا تلصق مفاتيح أو بيانات حساب.',
                      'Copy a public JSON snapshot from public_intelligence.py. Do not paste credentials or account data.'),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const Key('intelligence-paste'),
                    onPressed: _loading ? null : _paste,
                    icon: const Icon(Icons.content_paste),
                    label: Text(l('لصق لقطة وفحصها', 'Paste and check snapshot')),
                  ),
                  if (_loading) const LinearProgressIndicator(),
                  if (_failure case final fault?) Semantics(liveRegion: true, child: Text(
                    _reason(fault),
                    key: const Key('intelligence-invalid'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  )),
                ],
              )),
              const SizedBox(height: 12),
              if (data == null)
                Text(l('عقود التوقعات وعمقها من Polymarket، والعقود الدائمة وعمق BTC من Hyperliquid.',
                  'Polymarket prediction contracts and depth, Hyperliquid perpetuals and BTC depth.'))
              else ...[
                PreviewHeading(
                  title: switch (data.query) {
                    'events' => l('أسواق التوقعات · Polymarket', 'Polymarket · Prediction markets'),
                    'perpetuals' => l('عقود دائمة · Hyperliquid', 'Hyperliquid · Perpetuals'),
                    'outcome_depth' => l('عمق عقد · Polymarket', 'Polymarket · Outcome depth'),
                    _ => l('عمق BTC · Hyperliquid', 'Hyperliquid · BTC depth'),
                  },
                  subtitle: l('لقطة سابقة. المصدر والبصمة المرفقة غير موثّقين.',
                    'Historical snapshot. Source and reported digest are unverified.'),
                ),
                WorkbenchUtcStamp(data.received.toIso8601String()),
                if (data.withinDepthWindowAtImport case final within?)
                  Text(
                    within
                        ? l('كان عمر الدفتر خمس ثوانٍ أو أقل عند الاستيراد. العرض تاريخي.',
                            'Book age at import was at most five seconds. Historical view only.')
                        : l('الدفتر قديم. تجاوز عمره خمس ثوانٍ عند الاستيراد.',
                            'Stale book. It was over five seconds old at import.'),
                    key: Key(within ? 'intelligence-in-window' : 'intelligence-stale'),
                    style: TextStyle(color: within ? palette.muted : Theme.of(context).colorScheme.error),
                  ),
                ExpansionTile(
                  title: Text(l('بصمة المصدر المرفقة', 'Reported source digest')),
                  tilePadding: EdgeInsets.zero,
                  children: [Text(data.sourceHash, textDirection: TextDirection.ltr)],
                ),
                Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(
                  key: const Key('intelligence-clear'),
                  onPressed: () => setState(_reset),
                  child: Text(l('إزالة اللقطة', 'Clear snapshot')),
                )),
                if (book != null) _depth(book)
                else ...[
                  TextField(
                    key: const Key('intelligence-filter'),
                    controller: _filter,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      labelText: l('بحث في اللقطة', 'Search snapshot'),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Text('${l('النتائج', 'Results')}  ${matches.length} / ${data.rows.length}'),
                  const SizedBox(height: 10),
                ],
              ],
            ]);
          },
        )),
      ])),
    );
  }
}
