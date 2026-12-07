import 'package:flutter/material.dart';

import '../theme/tradelab_theme.dart';
import '../widgets/trade_components.dart';
import '../data/market_controller.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({
    required this.controller,
    required this.darkMode,
    required this.onDarkModeChanged,
    super.key,
  });

  final bool darkMode;
  final MarketController controller;
  final ValueChanged<bool> onDarkModeChanged;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => _content(context),
  );

  Widget _content(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(padding: const EdgeInsets.all(16), children: [
      const TradePageHeading(title: 'الحساب والإعدادات',
        subtitle: 'إدارة اتصال السوق وتفضيلات التطبيق'),
      const SizedBox(height: 20),
      TradeSurface(
        child: Row(children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: TradeColors.blue.withValues(alpha: .1),
            child: const Icon(Icons.person_outline, color: TradeColors.blue, size: 28),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('TradeLab',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    )),
                const SizedBox(height: 3),
                Text(controller.ctraderConnected ? 'حساب cTrader مرتبط للقراءة فقط'
                    : 'اربط حساب cTrader لإظهار الذهب والفوركس',
                    style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12)),
              ])),
          TradeStatusChip(label: controller.ctraderConnected ? 'متصل' : 'غير متصل',
            connected: controller.ctraderConnected),
        ]),
      ),
      const SizedBox(height: 20),
      const TradeSectionTitle('مصادر البيانات'),
      if (controller.busy) const LinearProgressIndicator(),
      if (controller.error != null)
        Padding(padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(controller.error!, style: TextStyle(color: colors.error))),
      _sourceCard(context,
        key: const Key('account-source-ctrader'),
        title: 'cTrader', subtitle: 'الذهب والفوركس · قراءة الأسعار فقط',
        status: controller.ctraderConnected ? 'مرتبط' : 'غير مرتبط',
        ready: controller.ctraderConnected, icon: Icons.show_chart,
        actions: [
          if (!controller.ctraderConnected)
            FilledButton.icon(key: const Key('ctrader-connect'),
              onPressed: controller.busy ? null : controller.connectCTrader,
              icon: const Icon(Icons.link), label: const Text('ربط حساب cTrader')),
          if (controller.ctraderConnected) ...[
            DropdownButtonFormField<String>(
              key: const Key('ctrader-account-selector'),
              initialValue: controller.accounts.any((a) => a.id == controller.accountId)
                  ? controller.accountId : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'حساب وسيط cTrader'),
              items: controller.accounts.map((account) => DropdownMenuItem(
                value: account.id,
                child: Text('${account.broker} · ${account.id} ${account.isLive ? '(Live)' : '(Demo)'}',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              )).toList(),
              onChanged: (value) { if (value != null) controller.chooseAccount(value); },
            ),
            TextButton.icon(onPressed: controller.disconnect,
              icon: const Icon(Icons.link_off), label: const Text('فصل حساب cTrader')),
          ],
        ]),
      const SizedBox(height: 10),
      _sourceCard(context,
        key: const Key('account-source-binance'),
        title: 'Binance', subtitle: 'العملات الرقمية · أسعار عامة دون تسجيل دخول',
        status: controller.loadingQuotes ? 'جارِ التحديث'
            : controller.binanceConnected ? 'أسعار متوفرة' : 'لا أسعار بعد',
        ready: controller.binanceConnected && !controller.loadingQuotes,
        icon: Icons.currency_bitcoin,
        actions: [
          OutlinedButton.icon(
            key: const Key('account-binance-refresh'),
            onPressed: controller.loadingQuotes ? null : controller.refreshQuotes,
            icon: const Icon(Icons.refresh), label: const Text('تحديث أسعار السوق')),
        ]),
      const SizedBox(height: 20),
      const TradeSectionTitle('مظهر التطبيق'),
      TradeSurface(
        padding: EdgeInsets.zero,
        child: SwitchListTile.adaptive(
          key: const Key('dark-mode-switch'),
          title: const Text('الوضع الداكن'),
          subtitle: const Text('الحفاظ على ألوان الشارت في كلا الوضعين'),
          secondary: const Icon(Icons.dark_mode_outlined),
          value: darkMode,
          onChanged: onDarkModeChanged,
        ),
      ),
      const SizedBox(height: 22),
      const TradeSectionTitle('حول TradeLab'),
      TradeSurface(child: Column(children: [
        _infoRow(context, 'التطبيق', 'TradeLab'),
        const SizedBox(height: 12),
        _infoRow(context, 'حالة الإصدار', 'ربط بيانات تجريبي للقراءة فقط'),
        const SizedBox(height: 12),
        _infoRow(context, 'الوضع الافتراضي للشارت', 'التحليل'),
        const SizedBox(height: 12),
        _infoRow(context, 'تنفيذ أوامر الوسيط', 'غير مفعّل'),
      ])),
      const SizedBox(height: 24),
      Text('اتصال للقراءة فقط. سجل التداول التجريبي محفوظ محليًا، ولا تُرسل أوامر حقيقية.',
        style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant, height: 1.6),
        textAlign: TextAlign.center),
    ]);
  }

  Widget _sourceCard(BuildContext context, {
    required Key key,
    required String title,
    required String subtitle,
    required String status,
    required bool ready,
    required IconData icon,
    required List<Widget> actions,
  }) {
    final colors = Theme.of(context).colorScheme;
    return TradeSurface(
      key: key,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(9)),
            child: Icon(icon, color: colors.primary, size: 21)),
          const SizedBox(width: 10),
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800))),
          const SizedBox(width: 6),
          Flexible(child: TradeStatusChip(label: status, connected: ready)),
        ]),
        const SizedBox(height: 7),
        Text(subtitle, style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12)),
        const SizedBox(height: 10),
        ...actions,
      ]),
    );
  }

  Widget _infoRow(BuildContext context, String title, String value) => Row(
        children: [
          Expanded(flex: 2, child: Text(title, style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant))),
          Expanded(flex: 3, child: Text(value, maxLines: 3,
              textAlign: TextAlign.left,
              style: const TextStyle(fontWeight: FontWeight.w600))),
        ],
      );
}
