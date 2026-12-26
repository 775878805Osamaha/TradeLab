import 'package:flutter/material.dart';
import '../data/market_api.dart';
import 'chart_price_alerts.dart';

class ChartPriceAlertsPage extends StatefulWidget {
  const ChartPriceAlertsPage({required this.book, required this.scope,
    required this.symbol, required this.timeframe, required this.baseline,
    this.english = false, super.key});
  final ChartAlertBook book;
  final String scope, symbol, timeframe;
  final MarketBar? Function() baseline;
  final bool english;

  @override
  State<ChartPriceAlertsPage> createState() => _ChartPriceAlertsPageState();
}

class _ChartPriceAlertsPageState extends State<ChartPriceAlertsPage> {
  final _target = TextEditingController();
  ChartAlertDirection _direction = ChartAlertDirection.above;
  String? _error;
  String l(String ar, String en) => widget.english ? en : ar;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  void _arm() {
    final bar = widget.baseline();
    final value = _target.text.trim().replaceAll(',', '.')
        .replaceAllMapped(RegExp(r'[٠-٩۰-۹٫]'), (m) {
      final n = m[0]!.codeUnitAt(0);
      return n == 0x66b ? '.' : (n - (n >= 0x6f0 ? 0x6f0 : 0x660)).toString();
    });
    final target = double.tryParse(value);
    if (bar == null) {
      setState(() => _error = l('حدّث الشارت للحصول على إغلاق موثوق.',
          'Refresh the chart for a verified close.'));
      return;
    }
    if (target == null || !widget.book.arm(widget.scope, target, _direction, bar)) {
      setState(() => _error = l('أدخل سعرًا موجبًا صالحًا أو احذف تنبيهًا قديمًا.',
          'Enter a positive price or remove an old alert.'));
      return;
    }
    setState(() { _error = null; _target.clear(); });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(l('تنبيهات السعر', 'Price alerts'))),
    body: SafeArea(child: AnimatedBuilder(animation: widget.book, builder: (_, child) {
      final alerts = widget.book.forScope(widget.scope).reversed.toList();
      final active = alerts.where((a) => a.active).length;
      final paused = alerts.where((a) => a.paused).length;
      final fired = alerts.where((a) => a.triggered).length;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('${widget.symbol} · ${widget.timeframe}',
          textDirection: TextDirection.ltr, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(l('تنبيه محلي لمرة واحدة عند عبور السعر بإغلاق شمعة. يُفحص عند تحديث الشارت في المقدمة، ويتوقف في الخلفية وأثناء الإعادة.',
            'One-shot crossing on a candle close. Checked on foreground chart updates only. Inactive during Replay and in the background.')),
        if (!widget.book.ready) const LinearProgressIndicator(),
        if (!widget.book.storageAvailable)
          Text(l('تعذّر الوصول إلى التخزين. قد لا تُستعاد تغييرات هذه الجلسة.',
              'Storage unavailable. Changes may be lost on restart.')),
        Text(l('نشطة $active · متوقفة $paused · تحققت $fired',
            'Active $active · paused $paused · triggered $fired')),
        const SizedBox(height: 16),
        TextField(key: const Key('price-alert-target'), controller: _target,
          textDirection: TextDirection.ltr,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: l('سعر التنبيه', 'Alert price'), errorText: _error,
              errorMaxLines: 3)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: Text(l('عبور لأعلى', 'Cross up')), selected: _direction == ChartAlertDirection.above,
            onSelected: (_) => setState(() => _direction = ChartAlertDirection.above)),
          ChoiceChip(label: Text(l('عبور لأسفل', 'Cross down')), selected: _direction == ChartAlertDirection.below,
            onSelected: (_) => setState(() => _direction = ChartAlertDirection.below)),
        ]),
        const SizedBox(height: 12),
        FilledButton(key: const Key('price-alert-arm'), onPressed: widget.book.ready ? _arm : null,
          child: Text(l('إنشاء تنبيه', 'Create alert'))),
        const Divider(height: 32),
        if (alerts.isEmpty) Center(child: Text(l('لا توجد تنبيهات لهذا الرمز والإطار.',
            'No alerts for this symbol and interval.'))),
        for (final alert in alerts)
          ListTile(
            contentPadding: EdgeInsets.zero,
            key: Key('price-alert-${alert.id}'),
            title: Text('${alert.direction == ChartAlertDirection.above ? "↑" : "↓"} ${alert.target}',
                textDirection: TextDirection.ltr),
            subtitle: Text(alert.active ? l('مسلّح · ينتظر إغلاقًا جديدًا', 'Watching for the next close') :
              alert.paused ? l('متوقف مؤقتًا', 'Paused') :
              '${l("تحقق عند إغلاق", "Triggered at close")} ${alert.triggeredPrice} · ${DateTime.fromMillisecondsSinceEpoch(alert.triggeredAt!, isUtc: true).toIso8601String()}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(key: Key('price-alert-state-${alert.id}'),
                tooltip: alert.active ? l('إيقاف مؤقت', 'Pause') : l('إعادة تفعيل', 'Re-arm'),
                icon: Icon(alert.active ? Icons.pause_circle_outline : Icons.play_circle_outline),
                onPressed: () {
                  if (alert.active) {
                    widget.book.pause(alert.id, widget.scope);
                  } else {
                    final baseline = widget.baseline();
                    if (baseline == null || !widget.book.rearm(alert.id, widget.scope, baseline)) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(l('يلزم إغلاق موثوق حديث لإعادة تفعيل التنبيه.',
                            'A fresh verified close is required to re-arm.'))));
                    }
                  }
                }),
              IconButton(tooltip: l('حذف التنبيه', 'Delete alert'), icon: const Icon(Icons.delete_outline),
                onPressed: () => widget.book.remove(alert.id)),
            ]),
          ),
      ]);
    })),
  );
}
