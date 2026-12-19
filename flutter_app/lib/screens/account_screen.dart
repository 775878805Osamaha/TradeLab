import 'package:flutter/material.dart';

import '../widgets/trade_design_system.dart';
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
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    String l(String arText, String enText) => ar ? arText : enText;
    final pending = controller.busy;
    return ListView(
        padding: const EdgeInsets.all(WorkbenchSpace.inset),
        children: [
          TradePageHeading(
            title: l('الحساب والإعدادات', 'Account & settings'),
            subtitle: l('مصادر السوق وتفضيلات التطبيق',
                'Market data and app preferences'),
          ),
          const SizedBox(height: 16),
          WorkbenchSurface(
            highlight: true,
            child: Row(children: [
              TradeVectorIcon(TradeGlyph.shield,
                  color: colors.primary, size: 25),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(l('وضع القراءة فقط', 'Read-only mode'),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Text(
                        l('لا يرسل TradeLab أوامر للوسيط.',
                            'TradeLab does not send broker orders.'),
                        style: TextStyle(
                            color: colors.onSurfaceVariant, fontSize: 12)),
                  ])),
            ]),
          ),
          const SizedBox(height: 20),
          TradeSectionTitle(l('مصادر البيانات', 'Data sources')),
          if (pending) const LinearProgressIndicator(minHeight: 2),
          if (controller.error != null)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(controller.error!,
                    style: TextStyle(color: colors.error))),
          _sourceCard(context,
              key: const Key('account-source-ctrader'),
              title: 'cTrader',
              subtitle: l('الذهب والفوركس · قراءة الأسعار فقط',
                  'Gold and forex · Read-only prices'),
              status: controller.ctraderConnected
                  ? l('مرتبط', 'Connected')
                  : l('غير مرتبط', 'Not connected'),
              ready: controller.ctraderConnected,
              glyph: TradeGlyph.candles,
              actions: [
                if (!controller.ctraderConnected)
                  FilledButton(
                      key: const Key('ctrader-connect'),
                      onPressed: pending ? null : controller.connectCTrader,
                      child: Text(
                          l('ربط حساب cTrader', 'Connect cTrader account'))),
                if (controller.ctraderConnected) ...[
                  DropdownButtonFormField<String>(
                    key: const Key('ctrader-account-selector'),
                    initialValue: controller.accounts
                            .any((a) => a.id == controller.accountId)
                        ? controller.accountId
                        : null,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText:
                            l('حساب وسيط cTrader', 'cTrader broker account')),
                    items: controller.accounts
                        .map((account) => DropdownMenuItem(
                              value: account.id,
                              child: Text(
                                  '${account.broker} · ${account.id} ${account.isLive ? '(Live)' : '(Demo)'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: pending
                        ? null
                        : (value) {
                            if (value != null) controller.chooseAccount(value);
                          },
                  ),
                  TextButton(
                      onPressed: pending ? null : controller.disconnect,
                      child: Text(l('فصل حساب cTrader', 'Disconnect cTrader'))),
                ],
              ]),
          const SizedBox(height: 10),
          _sourceCard(context,
              key: const Key('account-source-binance'),
              title: 'Binance',
              subtitle: l('العملات الرقمية · أسعار عامة دون تسجيل دخول',
                  'Crypto · Public quotes, no sign-in'),
              status: controller.loadingQuotes
                  ? l('جارِ التحديث', 'Refreshing')
                  : controller.binanceConnected
                      ? l('أسعار متوفرة', 'Quotes available')
                      : l('لا أسعار بعد', 'No quotes yet'),
              ready: controller.binanceConnected && !controller.loadingQuotes,
              glyph: TradeGlyph.chart,
              actions: [
                OutlinedButton(
                    key: const Key('account-binance-refresh'),
                    onPressed: controller.loadingQuotes
                        ? null
                        : controller.refreshQuotes,
                    child:
                        Text(l('تحديث أسعار السوق', 'Refresh market quotes'))),
              ]),
          const SizedBox(height: 20),
          TradeSectionTitle(l('مظهر التطبيق', 'Appearance')),
          TradeSurface(
            padding: EdgeInsets.zero,
            child: SwitchListTile.adaptive(
              key: const Key('dark-mode-switch'),
              title: Text(l('الوضع الداكن', 'Dark mode')),
              subtitle: Text(l('الحفاظ على ألوان الشارت في كلا الوضعين',
                  'Chart colours are preserved in both modes')),
              value: darkMode,
              onChanged: onDarkModeChanged,
            ),
          ),
          const SizedBox(height: 22),
          TradeSectionTitle(l('حول TradeLab', 'About TradeLab')),
          TradeSurface(
              child: Column(children: [
            _infoRow(context, l('التطبيق', 'Application'), 'TradeLab'),
            const SizedBox(height: 12),
            _infoRow(
                context,
                l('حالة الإصدار', 'Release status'),
                l('ربط بيانات تجريبي للقراءة فقط',
                    'Read-only market data preview')),
            const SizedBox(height: 12),
            _infoRow(context, l('الوضع الافتراضي للشارت', 'Default chart mode'),
                l('التحليل', 'Analysis')),
            const SizedBox(height: 12),
            _infoRow(context, l('تنفيذ أوامر الوسيط', 'Broker order execution'),
                l('غير مفعّل', 'Disabled')),
          ])),
          const SizedBox(height: 24),
          Text(
              l('سجل التداول التجريبي محفوظ محليًا، ولا تُرسل أوامر حقيقية.',
                  'Paper trades stay on this device. No live orders are sent.'),
              style: TextStyle(
                  fontSize: 11, color: colors.onSurfaceVariant, height: 1.6),
              textAlign: TextAlign.center),
        ]);
  }

  Widget _sourceCard(
    BuildContext context, {
    required Key key,
    required String title,
    required String subtitle,
    required String status,
    required bool ready,
    required TradeGlyph glyph,
    required List<Widget> actions,
  }) {
    final colors = Theme.of(context).colorScheme;
    return WorkbenchSurface(
      key: key,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(9)),
              child: Center(
                  child:
                      TradeVectorIcon(glyph, color: colors.primary, size: 21))),
          const SizedBox(width: 10),
          Expanded(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800))),
          const SizedBox(width: 6),
          Flexible(
              child: Semantics(
                  liveRegion: true,
                  child: TradeStatusChip(label: status, connected: ready))),
        ]),
        const SizedBox(height: 7),
        Text(subtitle,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12)),
        const SizedBox(height: 10),
        ...actions,
      ]),
    );
  }

  Widget _infoRow(BuildContext context, String title, String value) => Row(
        children: [
          Expanded(
              flex: 2,
              child: Text(title,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant))),
          Expanded(
              flex: 3,
              child: Text(value,
                  maxLines: 3,
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.w600))),
        ],
      );
}
