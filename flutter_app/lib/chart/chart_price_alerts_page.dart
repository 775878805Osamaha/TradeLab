import 'package:flutter/material.dart';
import '../data/market_api.dart';
import 'chart_price_alerts.dart';

class ChartPriceAlertsPage extends StatefulWidget {
  const ChartPriceAlertsPage({required this.book, required this.scope,
    required this.symbol, required this.timeframe, required this.baseline,
    super.key});
  final ChartAlertBook book;
  final String scope, symbol, timeframe;
  final MarketBar? Function() baseline;

  @override
  State<ChartPriceAlertsPage> createState() => _ChartPriceAlertsPageState();
}

class _ChartPriceAlertsPageState extends State<ChartPriceAlertsPage> {
  final _target = TextEditingController();
  ChartAlertDirection _direction = ChartAlertDirection.above;
  String? _error;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  void _arm() {
    final bar = widget.baseline();
    final target = double.tryParse(_target.text.trim().replaceAll(',', '.'));
    if (bar == null) {
      setState(() => _error = 'لا توجد شمعة مغلقة موثوقة لهذا الرمز.');
      return;
    }
    if (target == null || !widget.book.arm(widget.scope, target, _direction, bar)) {
      setState(() => _error = 'أدخل سعرًا موجبًا صالحًا أو احذف تنبيهًا قديمًا.');
      return;
    }
    setState(() { _error = null; _target.clear(); });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('تنبيهات السعر')),
    body: SafeArea(child: AnimatedBuilder(animation: widget.book, builder: (_, __) {
      final alerts = widget.book.forScope(widget.scope).reversed.toList();
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('${widget.symbol} · ${widget.timeframe}',
          textDirection: TextDirection.ltr, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('تنبيه محلي عند عبور إغلاق شمعة للسعر. تُحفظ التنبيهات على الجهاز. لا يعمل في الخلفية أو أثناء Replay؛ عند فتح الشارت مجددًا يُراجع فقط ما توفر من شموع لاحقة موثقة.'),
        if (!widget.book.ready) const LinearProgressIndicator(),
        if (!widget.book.storageAvailable)
          const Text('تعذر حفظ أو قراءة التنبيهات؛ قد لا تُستعاد تغييرات هذه الجلسة.'),
        Text('نشطة: ${alerts.where((a) => a.active).length} · متوقفة: ${alerts.where((a) => a.paused).length} · تحققت: ${alerts.where((a) => a.triggered).length}'),
        const SizedBox(height: 16),
        TextField(key: const Key('price-alert-target'), controller: _target,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'سعر التنبيه', errorText: _error)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('عبور لأعلى'), selected: _direction == ChartAlertDirection.above,
            onSelected: (_) => setState(() => _direction = ChartAlertDirection.above)),
          ChoiceChip(label: const Text('عبور لأسفل'), selected: _direction == ChartAlertDirection.below,
            onSelected: (_) => setState(() => _direction = ChartAlertDirection.below)),
        ]),
        const SizedBox(height: 12),
        FilledButton(key: const Key('price-alert-arm'), onPressed: widget.book.ready ? _arm : null,
          child: const Text('إنشاء تنبيه')),
        const Divider(height: 32),
        if (alerts.isEmpty) const Center(child: Text('لا توجد تنبيهات لهذا الرمز والإطار.')),
        for (final alert in alerts)
          ListTile(
            key: Key('price-alert-${alert.id}'),
            leading: Icon(alert.active ? Icons.notifications_active_outlined : Icons.check_circle_outline),
            title: Text('${alert.direction == ChartAlertDirection.above ? "↑" : "↓"} ${alert.target}'),
            subtitle: Text(alert.active ? 'مسلّح · ينتظر إغلاقًا جديدًا' :
              alert.paused ? 'متوقف مؤقتًا' :
              'تحقق عند إغلاق ${alert.triggeredPrice} · ${DateTime.fromMillisecondsSinceEpoch(alert.triggeredAt!, isUtc: true).toIso8601String()}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(key: Key('price-alert-state-${alert.id}'),
                tooltip: alert.active ? 'إيقاف مؤقت' : 'إعادة تفعيل',
                icon: Icon(alert.active ? Icons.pause_circle_outline : Icons.play_circle_outline),
                onPressed: () {
                  if (alert.active) {
                    widget.book.pause(alert.id, widget.scope);
                  } else {
                    final baseline = widget.baseline();
                    if (baseline == null || !widget.book.rearm(alert.id, widget.scope, baseline)) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('يلزم إغلاق موثوق حديث لإعادة تفعيل التنبيه.')));
                    }
                  }
                }),
              IconButton(tooltip: 'حذف التنبيه', icon: const Icon(Icons.delete_outline),
                onPressed: () => widget.book.remove(alert.id)),
            ]),
          ),
      ]);
    })),
  );
}
