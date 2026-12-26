import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../engineering_preview/preview34_glyph.dart';
import 'paper_ledger.dart';
import 'paper_trade_service.dart';

class PaperOrderSheet extends StatefulWidget {
  const PaperOrderSheet({
    required this.symbol,
    required this.service,
    this.arabic = true,
    super.key,
  });

  final TradeSymbol symbol;
  final PaperTradeService service;
  final bool arabic;

  @override
  State<PaperOrderSheet> createState() => _PaperOrderSheetState();
}

class _PaperOrderSheetState extends State<PaperOrderSheet> {
  late Future<PreparedPaperQuote> _quote = widget.service.prepare(
    widget.symbol,
  );
  final _units = TextEditingController(text: '1');
  String _label(String ar, String en) => widget.arabic ? ar : en;
  PaperSide _side = PaperSide.buy;
  bool _saving = false;
  bool _confirming = false;
  bool _quoteRetired = false;
  String? _error;

  bool _sameQuoteScope(PaperTradeService service, TradeSymbol symbol) =>
      identical(service, widget.service) &&
      symbol.code == widget.symbol.code &&
      symbol.source == widget.symbol.source;

  void _refreshQuote() {
    setState(() {
      _quote = widget.service.prepare(widget.symbol);
      _error = null;
      _quoteRetired = false;
    });
  }

  @override
  void didUpdateWidget(covariant PaperOrderSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameQuoteScope(oldWidget.service, oldWidget.symbol)) {
      _quote = widget.service.prepare(widget.symbol);
      _error = null;
      _quoteRetired = false;
    }
  }

  @override
  void dispose() {
    _units.dispose();
    super.dispose();
  }

  Future<void> _submit(PreparedPaperQuote prepared) async {
    if (_saving || _confirming || _quoteRetired) return;
    final raw = String.fromCharCodes(
      _units.text.trim().runes.map((c) {
        if (c >= 0x660 && c <= 0x669) return c - 0x660 + 0x30;
        if (c >= 0x6f0 && c <= 0x6f9) return c - 0x6f0 + 0x30;
        if (c == 0x66b || c == 0x2c) return 0x2e;
        return c;
      }),
    );
    final units = double.tryParse(raw);
    if (units == null || !units.isFinite || units <= 0) {
      setState(() => _error = _label('أدخل كمية موجبة بوحدات الأصل، وليست لوت.', 'Enter a positive quantity in asset units.'));
      return;
    }
    final side = _side;
    final symbol = widget.symbol;
    final service = widget.service;
    final quotedPrice = prepared.quote.executionPrice(
      buy: side == PaperSide.buy,
    );
    setState(() {
      _confirming = true;
      _error = null;
    });
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_label('تأكيد صفقة تجريبية', 'Confirm local simulated trade')),
        content: Text(
          _label(
            '${side == PaperSide.buy ? 'شراء' : 'بيع'} ${symbol.code} · $units وحدة عند سعر $quotedPrice\n'
            'محاكاة محلية بالسبريد، دون انزلاق أو عمولات أو رافعة.',
            '${side == PaperSide.buy ? 'Buy' : 'Sell'} ${symbol.code} · $units at $quotedPrice\n'
            'Local simulation includes spread, not slippage, commission, or leverage.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_label('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_label('فتح تجريبي', 'Record simulation')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    final changed = !_sameQuoteScope(service, symbol);
    if (accepted != true || changed) {
      setState(() => _confirming = false);
      return;
    }
    setState(() {
      _confirming = false;
      _saving = true;
      _error = null;
    });
    try {
      await service.open(
        symbol: symbol,
        side: side,
        units: units,
        prepared: prepared,
      );
      if (!mounted || !_sameQuoteScope(service, symbol)) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          // Keep the chart's bottom actions accessible after a saved order.
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 60),
          content: Text(_label(
            'حُفظ المركز التجريبي في دفتر الهاتف.',
            'The simulated position was saved to your local journal.',
          )),
        ),
      );
    } on PaperEmergencyStop {
      if (mounted && _sameQuoteScope(service, symbol)) {
        setState(() {
          _quoteRetired = true;
          _error = _label(
            'الإيقاف العام مفعّل. لا يمكن فتح مركز جديد؛ الإغلاق ما زال متاحًا.',
            'The global emergency stop blocks new positions. Closing remains available.',
          );
        });
      }
    } on Object {
      if (mounted && _sameQuoteScope(service, symbol)) {
        setState(() {
          _quoteRetired = true;
          _error = _label(
            'تعذّر تأكيد الحفظ. راجع الدفتر المحلي ثم حدّث السعر قبل المحاولة مجددًا.',
            'Could not confirm the save. Check the local journal, then refresh the quote before retrying.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        10,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 18,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              "${_label('تداول تجريبي محلي', 'Local paper trading')} · ${widget.symbol.code}",
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 7),
            Text(
              _label('السعر الحقيقي للمحاكاة فقط. لا تُرسل أوامر إلى الوسيط.',
                'Real quotes for simulation only. No broker orders are sent.'),
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 14),
            FutureBuilder<PreparedPaperQuote>(
              future: _quote,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator(),
                    ),
                  );
                }
                if (snapshot.hasError || !snapshot.hasData) {
                  return Column(
                    children: [
                      Text(
                        _label('تعذر جلب BID/ASK حديث.', 'Fresh BID/ASK is unavailable.'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _saving || _confirming ? null : _refreshQuote,
                        icon: PreviewGlyph(
                          Icons.refresh,
                          color: _saving || _confirming
                              ? Theme.of(context).disabledColor
                              : Theme.of(context).colorScheme.primary,
                        ),
                        label: Text(_label('إعادة المحاولة', 'Retry')),
                      ),
                    ],
                  );
                }
                final prepared = snapshot.data!;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'BID: ${prepared.quote.bid}',
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.center,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            'ASK: ${prepared.quote.ask}',
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton.icon(
                        key: const Key('paper-refresh-verified-quote'),
                        onPressed: _saving || _confirming
                            ? null
                            : _refreshQuote,
                        icon: PreviewGlyph(
                          Icons.refresh,
                          color: _saving || _confirming
                              ? Theme.of(context).disabledColor
                              : Theme.of(context).colorScheme.primary,
                        ),
                        label: Text(_label('تحديث عرض السعر', 'Refresh quote')),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: Text(_label('شراء', 'Buy')),
                          selected: _side == PaperSide.buy,
                          showCheckmark: false,
                          avatar: _side == PaperSide.buy
                              ? PreviewGlyph(Icons.check, size: 16,
                                  color: Theme.of(context).colorScheme.onSecondaryContainer)
                              : null,
                          onSelected: _saving || _confirming
                              ? null
                              : (_) => setState(() => _side = PaperSide.buy),
                        ),
                        ChoiceChip(
                          label: Text(_label('بيع', 'Sell')),
                          selected: _side == PaperSide.sell,
                          showCheckmark: false,
                          avatar: _side == PaperSide.sell
                              ? PreviewGlyph(Icons.check, size: 16,
                                  color: Theme.of(context).colorScheme.onSecondaryContainer)
                              : null,
                          onSelected: _saving || _confirming
                              ? null
                              : (_) => setState(() => _side = PaperSide.sell),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _units,
                      readOnly: _saving || _confirming,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        labelText: _label('الكمية بوحدات الأصل (ليست لوت)', 'Quantity in asset units (not lots)'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_error != null)
                      Text(
                        _error!,
                        key: const Key('paper-local-order-feedback'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    FilledButton.icon(
                      key: const Key('paper-open-local-position'),
                      onPressed: _saving || _confirming || _quoteRetired
                          ? null
                          : () => _submit(prepared),
                      icon: PreviewGlyph(
                        Icons.show_chart,
                        color: _saving || _confirming || _quoteRetired
                            ? Theme.of(context).disabledColor
                            : Theme.of(context).colorScheme.onPrimary,
                      ),
                      label: Text(_saving
                          ? _label('جارٍ الحفظ محليًا…', 'Saving locally…')
                          : _label('فتح صفقة تجريبية', 'Open simulated position')),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}
