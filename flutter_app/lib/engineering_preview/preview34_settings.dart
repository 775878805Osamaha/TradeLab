import 'dart:async';

import 'package:flutter/material.dart';
import '../data/tradelab_data.dart' show TradeSymbol;
import 'package:flutter/services.dart';

import '../pine_runtime/pine_preview_diagnostics.dart';
import 'preview34_glyph.dart';
import 'preview34_ctrader.dart';
import 'preview34_history_archive.dart';
import 'preview34_public_history.dart';
import 'preview34_quant_workspace.dart';
import 'preview34_ui.dart';

/// An opt-in account route. Existing entrypoints retain their original flow.
class PreviewAccountRoute extends InheritedWidget {
  const PreviewAccountRoute({super.key, required this.builder, required super.child});
  final WidgetBuilder builder;
  static PreviewAccountRoute? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PreviewAccountRoute>();
  @override
  bool updateShouldNotify(PreviewAccountRoute oldWidget) => oldWidget.builder != builder;
}

class Preview34Settings extends StatelessWidget {
  const Preview34Settings({
    super.key,
    required this.dark,
    required this.locale,
    required this.onDark,
    required this.onLocale,
    this.cTrader,
    this.onOpenBrokerChart,
    this.openPublicHistory,
    this.researchWorkspace,
  });

  final bool dark;
  final Locale locale;
  final ValueChanged<bool> onDark;
  final ValueChanged<Locale> onLocale;
  final Preview34CTrader? cTrader;
  final ValueChanged<TradeSymbol>? onOpenBrokerChart;
  final PreviewPublicArchiveWorkerFactory? openPublicHistory;
  final PreviewQuantWorkspace? researchWorkspace;

  Future<void> _theme(BuildContext context) async {
    final selected = await showPreviewPanel<bool>(
      context,
      previewLabel(context, 'المظهر', 'Appearance'),
      Builder(
        builder: (panel) {
          return Column(
            children: [
              for (final option in [false, true])
                _SettingChoice(
                  key: ValueKey('preview34-theme-$option'),
                  label: option
                      ? previewLabel(panel, 'داكن', 'Dark')
                      : previewLabel(panel, 'فاتح', 'Light'),
                  selected: option == dark,
                  onTap: () => Navigator.pop(panel, option),
                ),
            ],
          );
        },
      ),
      fitContent: true,
    );
    if (context.mounted && selected != null && selected != dark) {
      onDark(selected);
    }
  }

  Future<void> _language(BuildContext context) async {
    final selected = await showPreviewPanel<String>(
      context,
      previewLabel(context, 'لغة العرض', 'Display language'),
      Builder(
        builder: (panel) {
          return Column(
            children: [
              for (final (code, label) in [
                ('ar', 'العربية'),
                ('en', 'English'),
              ])
                _SettingChoice(
                  key: ValueKey('preview34-lang-$code'),
                  label: label,
                  selected: code == locale.languageCode,
                  onTap: () => Navigator.pop(panel, code),
                ),
            ],
          );
        },
      ),
      fitContent: true,
    );
    if (context.mounted &&
        selected != null &&
        selected != locale.languageCode) {
      onLocale(Locale(selected));
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PreviewChromeBar(
          key: const ValueKey('preview34-settings-header'),
          title: l('الإعدادات', 'Settings'),
        ),
        Expanded(
          child: ListView(
            children: [
              if (researchWorkspace case final workspace?)
                _SettingsRoute(
                  key: const ValueKey('preview34-quant-research-settings'),
                  icon: Icons.insights_outlined,
                  title: l('مختبر الأبحاث الكمية', 'Quant research lab'),
                  subtitle: l('نوافذ مقارنة مغلقة من هذه الجلسة', 'Closed comparison windows from this session'),
                  onTap: () => unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (_) => Preview34QuantWorkspaceScreen(workspace: workspace),
                  ))),
                ),
              PreviewSectionLabel(l('العرض', 'Display')),
              _SettingsRoute(
                key: const ValueKey('preview34-theme-choice'),
                icon:
                    dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                title: l('المظهر', 'Appearance'),
                subtitle: dark ? l('داكن', 'Dark') : l('فاتح', 'Light'),
                onTap: () => unawaited(_theme(context)),
              ),
              _SettingsRoute(
                key: const ValueKey('preview34-language-choice'),
                icon: Icons.swap_vert,
                title: l('لغة العرض', 'Display language'),
                subtitle: locale.languageCode == 'ar' ? 'العربية' : 'English',
                onTap: () => unawaited(_language(context)),
              ),
              PreviewSectionLabel(l('البيانات والحساب', 'Data and account')),
              _SettingsRoute(
                key: const ValueKey('preview34-account'),
                icon: Icons.bookmark_border,
                title: l('الحساب ومصادر السوق', 'Account & market sources'),
                subtitle: l(
                  'جلسة محلية · محاكاة فقط',
                  'Local session · Simulation only',
                ),
                onTap: () =>
                    unawaited(showPreview34Account(context, cTrader: cTrader,
                        onOpenBrokerChart: onOpenBrokerChart)),
              ),
              _SettingsRoute(
                key: const ValueKey('preview34-ctrader-settings'),
                icon: Icons.link,
                title: 'cTrader',
                subtitle: l('حساب تجريبي · قراءة فقط', 'Demo account · Read-only'),
                onTap: () => unawaited(showPreview34CTrader(context, cTrader: cTrader,
                    onOpenBrokerChart: onOpenBrokerChart)),
              ),
              if (openPublicHistory case final open?)
                _SettingsRoute(
                  key: const ValueKey('preview34-public-history'),
                  icon: Icons.history,
                  title: l('تنزيل تاريخ Binance', 'Binance history downloads'),
                  subtitle: l(
                    'BTCUSDT وETHUSDT · دقيقة واحدة',
                    'BTCUSDT & ETHUSDT · 1 minute',
                  ),
                  onTap: () => unawaited(
                    showPreview34PublicHistory(context, openWorker: open),
                  ),
                ),
              const _OwnerHistorySettingsRoute(),
              PreviewSectionLabel(l('متقدم', 'Advanced')),
              _SettingsRoute(
                key: const ValueKey('preview34-advanced-diagnostics'),
                icon: Icons.insights_outlined,
                title: l('أدوات التشخيص', 'Diagnostics'),
                subtitle: l(
                  'يبدأ التسجيل بطلبك فقط',
                  'Recording starts only on request',
                ),
                onTap: () => unawaited(
                  showPreviewPanel<void>(
                    context,
                    l('أدوات التشخيص', 'Diagnostics'),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PreviewRow(
                          title: l('تشخيص الإعدادات', 'Settings diagnostics'),
                          subtitle: l(
                            'لقياس حركة الشارت، افتح التشخيص من قائمة الشارت.',
                            'For chart interactions, open diagnostics from the chart menu.',
                          ),
                        ),
                        const PinePreviewDiagnosticsPanel(),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<void> showPreview34Account(
  BuildContext context, {
  Preview34CTrader? cTrader,
  ValueChanged<TradeSymbol>? onOpenBrokerChart,
}) async {
  await showPreviewPanel<void>(
    context,
    previewLabel(context, 'الحساب ومصادر السوق', 'Account & market sources'),
    Builder(
      builder: (panel) {
        String l(String ar, String en) => previewLabel(panel, ar, en);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PreviewSectionLabel(l('الحساب', 'Account')),
            PreviewRow(
              title: l('جلسة محلية', 'Local session'),
              subtitle: l(
                'المحاكاة فقط. لا تُرسل أوامر تداول.',
                'Simulation only. No broker orders are submitted.',
              ),
            ),
            PreviewSectionLabel(l('مزودو البيانات', 'Data providers')),
            _ProviderStatus(
              key: const ValueKey('preview34-binance-source'),
              provider: 'Binance',
              status: l('مصدر عام', 'Public source'),
              description: l(
                'العملات الرقمية · بيانات سوق فوري دون تسجيل دخول',
                'Digital assets · Public spot market; no sign-in',
              ),
            ),
            if (PreviewAccountRoute.of(context) != null)
              ListTile(
                title: const Text('cTrader'),
                subtitle: Text(l('تجريبي · قراءة فقط', 'Demo · Read only')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(panel);
                  unawaited(showPreview34CTrader(context));
                },
              )
            else if (cTrader == null)
              const _PreviewCTraderAccountRows()
            else
              ListenableBuilder(
                listenable: cTrader,
                builder: (_, __) => _PreviewCTraderAccountRows(
                    connection: cTrader,
                    onOpenChart: onOpenBrokerChart == null ? null : (symbol) {
                      Navigator.pop(panel);
                      onOpenBrokerChart(symbol);
                    }),
              ),
          ],
        );
      },
    ),
    fitContent: true,
  );
}

Future<void> showPreview34CTrader(BuildContext context, {
  Preview34CTrader? cTrader,
  ValueChanged<TradeSymbol>? onOpenBrokerChart,
}) async {
  final route = PreviewAccountRoute.of(context);
  if (route != null) {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: route.builder));
    return;
  }
  await showPreviewPanel<void>(context, 'cTrader', Builder(builder:(panel) =>
    cTrader == null ? const _PreviewCTraderAccountRows()
      : ListenableBuilder(listenable: cTrader, builder: (_, __) =>
          _PreviewCTraderAccountRows(connection: cTrader,
            onOpenChart: onOpenBrokerChart == null ? null : (symbol) {
              Navigator.pop(panel);
              onOpenBrokerChart(symbol);
            }))), fitContent: true);
}

class _PreviewCTraderAccountRows extends StatelessWidget {
  const _PreviewCTraderAccountRows({this.connection, this.onOpenChart});
  final Preview34CTrader? connection;
  final ValueChanged<TradeSymbol>? onOpenChart;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final client = connection;
    final phase = client?.phase ?? Preview34CTraderPhase.unavailable;
    final pending = client?.pendingCancellation ?? PreviewCTraderPendingCancellation.idle;
    final title = pending == PreviewCTraderPendingCancellation.clearing
        ? l('جارٍ إلغاء محاولة الربط', 'Canceling the link attempt')
        : pending == PreviewCTraderPendingCancellation.failed
        ? l('تعذّر مسح محاولة الربط من هذا الجهاز',
            'Could not clear the pending link on this device')
        : client?.revoking == true ? l('جارٍ إلغاء الجلسة', 'Retiring session')
        : client?.revokeFailed == true ? l('القراءة موقوفة محليًا', 'Reads paused locally')
        : client?.sessionExpired == true ? l('انتهت الجلسة', 'Session expired')
        : switch (phase) {
      Preview34CTraderPhase.unavailable => l('غير متصل', 'Disconnected'),
      Preview34CTraderPhase.disconnected => l('غير متصل', 'Disconnected'),
      Preview34CTraderPhase.checking => l('جارٍ التحقق', 'Verifying'),
      Preview34CTraderPhase.authorizing => client?.ownerSelfService == true
          ? l('أكمل التحقق من هويتك في المتصفح', 'Verify your identity in the browser')
          : l('بانتظار موافقتك', 'Waiting for consent'),
      Preview34CTraderPhase.selecting => client?.hasPinnedDemoAccount == true
          ? l('حساب تجريبي واحد مؤهل', 'One eligible demo account')
          : l('اختر حسابًا', 'Select an account'),
      Preview34CTraderPhase.ready => l('قراءة فقط', 'Read-only'),
      Preview34CTraderPhase.rejected => l(
          'الربط غير متاح',
          'Connection unavailable',
        ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProviderStatus(
          key: const ValueKey('preview34-ctrader-source'),
          provider: 'cTrader',
          status: title,
          description: switch (phase) {
            Preview34CTraderPhase.unavailable => l(
                'الربط المعزول غير مهيأ. القراءة فقط بعد موافقة منفصلة.',
                'Isolated authorization is not configured. Read-only after separate approval.',
              ),
            Preview34CTraderPhase.rejected => switch (client?.connectionBlock) {
              PreviewCTraderConnectionBlock.appLinkUnverified => l(
                'لم يتحقق Android من رابط العودة إلى التطبيق. لم يُفتح المتصفح.',
                'Android has not verified the app return link. The browser was not opened.',
              ),
              PreviewCTraderConnectionBlock.ownerGateNotFound => l(
                'تعذر العثور على صفحة التحقق من المالك. لم يبدأ التفويض.',
                'The owner verification page was not found. Authorization did not start.',
              ),
              PreviewCTraderConnectionBlock.ownerGateUnavailable => l(
                'بوابة ربط المالك غير متاحة حاليًا. لم يبدأ التفويض.',
                'The owner connection gate is unavailable. Authorization did not start.',
              ),
              null => l('تعذر التحقق من الربط المعزول أو صلاحية القراءة.',
                'The isolated link or read-only permission could not be verified.'),
            },
            _ => l(
                'يعرض التطبيق بيانات الأسواق المؤهلة للحساب. لا أوامر تداول.',
                'Shows qualified market data for the account. No broker orders.',
              ),
          },
        ),
        if (client != null &&
            pending == PreviewCTraderPendingCancellation.idle &&
            (phase == Preview34CTraderPhase.disconnected ||
                phase == Preview34CTraderPhase.rejected))
          PreviewRow(
            key: const ValueKey('preview34-ctrader-connect'),
            title: client.sessionExpired || phase == Preview34CTraderPhase.rejected
                ? l('إعادة ربط حساب cTrader', 'Reconnect cTrader account')
                : l('ربط حساب cTrader', 'Connect cTrader account'),
            subtitle: l('قراءة فقط؛ التطبيق يفتح المسار الرسمي عند اجتياز التحقق.',
                'Read-only; opens the official flow after verification.'),
            onTap: () => unawaited(client.connect()),
          ),
        if (client?.canCancelPendingConnection == true)
          PreviewRow(
            key: const ValueKey('preview34-ctrader-cancel-pending'),
            title: pending == PreviewCTraderPendingCancellation.failed
                ? l('إعادة محاولة مسح الربط', 'Retry clearing the pending link')
                : l('إلغاء محاولة الربط', 'Cancel cTrader link'),
            subtitle: l(
              'يمسح الطلب المعلّق على هذا الجهاز فقط، ولا يلغي جلسة على الخادم.',
              'Clears the pending request on this device only; does not retire a server session.',
            ),
            onTap: () => unawaited(client!.cancelPendingConnection()),
          ),
        if (client != null &&
            phase == Preview34CTraderPhase.authorizing &&
            client.ownerChallenge != null)
          _OwnerInvitationRows(
            client: client,
            challenge: client.ownerChallenge!,
          ),
        if (client?.hasPinnedDemoAccount == true)
          PreviewRow(
            key: const ValueKey('preview34-ctrader-account-eligibility'),
            title: l('نطاق الجلسة', 'Session eligibility'),
            subtitle: l(
              'هذه الجلسة مخصّصة للحساب التجريبي المرتبط فقط. لا يمكن تبديل الحساب داخلها.',
              'Only the linked demo account is eligible. Switching accounts is unavailable in this session.',
            ),
          ),
        if (client != null &&
            (phase == Preview34CTraderPhase.ready ||
                phase == Preview34CTraderPhase.selecting))
          for (final (index, account) in client.accountOptions.indexed)
            PreviewRow(
              key: ValueKey('preview34-ctrader-account-$index'),
              title: client.hasPinnedDemoAccount
                  ? l('الحساب التجريبي المرتبط · •${account.accountSuffix}',
                      'Linked demo account · •${account.accountSuffix}')
                  : l('حساب ${index + 1} · •${account.accountSuffix}',
                      'Account ${index + 1} · •${account.accountSuffix}'),
              subtitle: [
                account.live ? l('حقيقي · قراءة فقط', 'Live · Read-only')
                  : l('تجريبي · قراءة فقط', 'Demo · Read-only'),
                if (account.broker.isNotEmpty) account.broker,
              ].join(' · '),
              trailing: client.selectedIndex == index
                  ? PreviewGlyph(
                      Icons.check,
                      color: PreviewPalette.of(context).accent,
                    )
                  : null,
              onTap: client.canSelectAccount ? () => client.selectAccount(index) : null,
            ),
        if (client != null && client.hasAuthoritativeBrokerCatalog &&
            phase == Preview34CTraderPhase.ready) ...[
          PreviewSectionLabel(l('مزامنة السوق', 'Market sync')),
          PreviewRow(
            key: const ValueKey('preview34-ctrader-sync-status'),
            title: switch (client.sync) {
              PreviewCTraderSync.idle => l('في الانتظار', 'Not synced'),
              PreviewCTraderSync.checking => l('جارٍ التحقق وجلب البيانات', 'Checking and fetching data'),
              PreviewCTraderSync.catalogReady => l('تزامنت الرموز فقط', 'Catalog synced; history unavailable'),
              PreviewCTraderSync.historyReady => l('تم التحقق من الرموز وعينة التاريخ', 'Catalog and history sample verified'),
              PreviewCTraderSync.sessionUnverified => l(
                'تعذّر تأكيد جلسة القراءة. لم تُجلب بيانات السوق.',
                'Read-only session could not be verified. Market data was not fetched.',
              ),
              PreviewCTraderSync.failed => l('تعذرت المزامنة', 'Sync could not be verified'),
            },
            subtitle: client.catalogCount == 0 ? null : l(
              '${client.catalogCount} رمزًا · ${client.sampleCandles} شمعة مغلقة',
              '${client.catalogCount} symbols · ${client.sampleCandles} closed candles'),
          ),
          if (client.snapshot case final quote?)
            _BrokerSnapshotCard(
              key: const ValueKey('preview34-ctrader-snapshot'),
              symbol: client.syncedSymbol!.code,
              bid: '${quote.bid}',
              ask: '${quote.ask}',
              spread: '${quote.spread}',
              timestamp: DateTime.fromMillisecondsSinceEpoch(
                quote.utcMs, isUtc: true,
              ).toIso8601String(),
            ),
          if (client.hasSnapshotRefresh)
            PreviewRow(
              key: const ValueKey('preview34-ctrader-refresh-snapshot'),
              title: l('تحديث لقطة BID/ASK', 'Refresh BID/ASK snapshot'),
              subtitle: switch (client.snapshotResult) {
                PreviewCTraderSnapshotResult.requesting =>
                  l('جارٍ طلب لقطة واحدة…', 'Requesting one snapshot…'),
                PreviewCTraderSnapshotResult.stale =>
                  l('لم تصل لقطة أحدث. لم يتغيّر السعر المعروض.',
                    'No newer snapshot. The displayed quote was not updated.'),
                PreviewCTraderSnapshotResult.expired =>
                  l('انتهت صلاحية اللقطة. حدّث لعرض سعر حديث.',
                    'Snapshot expired. Refresh to display a fresh quote.'),
                PreviewCTraderSnapshotResult.unavailable =>
                  l('تعذّر التحقق من لقطة جديدة.',
                    'A new snapshot could not be verified.'),
                _ => l('لقطة واحدة، وليست بثًا مباشرًا.',
                      'One snapshot, not a live stream.'),
              },
              onTap: client.canRefreshSnapshot
                  ? client.bindMarketSyncAction(() => unawaited(client.refreshSnapshot()))
                  : null,
            ),
          if (client.canRead && client.sync != PreviewCTraderSync.checking)
            PreviewRow(key: const ValueKey('preview34-ctrader-update'),
              title: l('تحديث بيانات cTrader', 'Refresh cTrader data'),
              onTap: client.bindMarketSyncAction(
                  () => unawaited(client.syncSelectedAccount()))),
          if (client.syncedSymbol case final symbol? when client.canRead &&
              client.sync == PreviewCTraderSync.historyReady && onOpenChart != null)
            PreviewRow(
              key: const ValueKey('preview34-ctrader-open-chart'),
              title: l('فتح شارت الوسيط', 'Open broker chart'),
              subtitle: symbol.code,
              onTap: client.bindMarketSyncAction(() => onOpenChart!(symbol)),
            ),
        ],
        if (client != null && client.canRevoke)
          PreviewRow(
            key: const ValueKey('preview34-ctrader-revoke'),
            title: client.revokeFailed
                ? l('إعادة محاولة إلغاء الجلسة', 'Retry session retirement')
                : l('إلغاء جلسة الربط على الخادم', 'Retire linked session on server'),
            subtitle: l('يفصل جلسة TradeLab ولا يغيّر إعدادات حساب cTrader.',
                'Ends this TradeLab session without changing cTrader account settings.'),
            onTap: () => unawaited(client.revokeSelectedSession()),
          ),
        if (client != null &&
            (phase == Preview34CTraderPhase.selecting ||
                phase == Preview34CTraderPhase.ready))
          PreviewRow(
            key: const ValueKey('preview34-ctrader-disconnect'),
            title: l('قطع الاتصال محليًا', 'Disconnect on this device'),
            onTap: client.revoking ? null : client.disconnect,
          ),
      ],
    );
  }
}

/// The operator receives only the challenge. The verifier stays in app RAM.
class _OwnerInvitationRows extends StatefulWidget {
  const _OwnerInvitationRows({required this.client, required this.challenge});

  final Preview34CTrader client;
  final String challenge;

  @override
  State<_OwnerInvitationRows> createState() => _OwnerInvitationRowsState();
}

class _OwnerInvitationRowsState extends State<_OwnerInvitationRows> {
  String? _status;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PreviewRow(
          key: const ValueKey('preview34-owner-copy-challenge'),
          title: l('نسخ رمز اقتران التطبيق', 'Copy app pairing challenge'),
          subtitle: l(
            'أرسل رمز الاقتران فقط للحصول على دعوة المالك.',
            'Share only the pairing challenge to request an owner invitation.',
          ),
          onTap: () async {
            try {
              await Clipboard.setData(ClipboardData(text: widget.challenge));
              if (mounted) setState(() => _status = l('تم النسخ', 'Copied'));
            } on Object {
              if (mounted) {
                setState(() => _status = l('تعذّر النسخ', 'Could not copy'));
              }
            }
          },
        ),
        PreviewRow(
          key: const ValueKey('preview34-owner-open-invitation'),
          title: l('فتح دعوة المالك المنسوخة', 'Open copied owner invitation'),
          onTap: () async {
            var opened = false;
            try {
              final data = await Clipboard.getData(Clipboard.kTextPlain);
              if (!mounted ||
                  widget.client.ownerChallenge != widget.challenge) {
                return;
              }
              opened = await widget.client.openOwnerInvitation(
                data?.text ?? '',
              );
            } on Object {
              // Never display or log the clipboard contents.
            }
            if (!opened && mounted) {
              setState(
                () => _status = l(
                  'الدعوة غير صالحة لهذا الاقتران.',
                  'The invitation does not match this pairing.',
                ),
              );
            }
          },
        ),
        if (_status case final status?)
          Semantics(liveRegion: true, child: Text(status)),
      ],
    );
  }
}

/// Entire row (including its accessory) is one 52dp-or-larger action.
class _SettingsRoute extends StatelessWidget {
  const _SettingsRoute({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: PreviewTapRegion(
        label: title,
        value: subtitle,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 8),
            child: Row(
              children: [
                PreviewGlyph(icon, color: p.ink, size: 18),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                PreviewGlyph(Icons.chevron_right, color: p.muted, size: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Observed configuration, not a connection health or liveness test.
class _ProviderStatus extends StatelessWidget {
  const _ProviderStatus({
    super.key,
    required this.provider,
    required this.status,
    required this.description,
  });
  final String provider;
  final String status;
  final String description;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, bounds) {
                final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
                final title = Text(
                  provider,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                );
                final state = Text(
                  status,
                  style: TextStyle(
                    color: p.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                );
                if (bounds.maxWidth < 190 * scale) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [title, state],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    title,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: state,
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 4),
            Text(description, style: TextStyle(color: p.muted, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _SettingChoice extends StatelessWidget {
  const _SettingChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        child: PreviewRow(
          title: label,
          trailing: selected
              ? Padding(
                  padding: const EdgeInsetsDirectional.only(end: 16),
                  child: PreviewGlyph(
                    Icons.check,
                    color: PreviewPalette.of(context).accent,
                    size: 17,
                  ),
                )
              : null,
          onTap: onTap,
        ),
      );
}

/// Lives with Settings, so closing/reopening a sheet cannot forget an active
/// native import or submit a second one.
class _OwnerHistorySettingsRoute extends StatefulWidget {
  const _OwnerHistorySettingsRoute();
  @override
  State<_OwnerHistorySettingsRoute> createState() =>
      _OwnerHistorySettingsRouteState();
}

class _OwnerHistorySettingsRouteState extends State<_OwnerHistorySettingsRoute>
    with AutomaticKeepAliveClientMixin<_OwnerHistorySettingsRoute> {
  final _controller = PreviewArchiveController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _SettingsRoute(
      key: const ValueKey('preview34-owner-history'),
      icon: Icons.archive_outlined,
      title: previewLabel(context, 'أرشيف السجل', 'History archive'),
      subtitle: previewLabel(
        context,
        'استيراد خاص من ملف محلي',
        'Private import from a local file',
      ),
      onTap: () => unawaited(showPreviewArchive(context, _controller)),
    );
  }
}

class _BrokerSnapshotCard extends StatelessWidget {
  const _BrokerSnapshotCard({
    super.key, required this.symbol, required this.bid, required this.ask,
    required this.spread, required this.timestamp,
  });

  final String symbol, bid, ask, spread, timestamp;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.layer,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l('لقطة سعر حديثة · $symbol', 'Fresh price snapshot · $symbol'),
              style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(l('للقراءة فقط · ليست بثًا مباشرًا',
                 'Read-only · not a live stream'),
              style: TextStyle(color: p.muted, fontSize: 12)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              for (final (label, value) in [('BID', bid), ('ASK', ask), ('SPREAD', spread)])
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 70),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, textDirection: TextDirection.ltr,
                          style: TextStyle(color: p.muted, fontSize: 11)),
                      Text(value, key: ValueKey('preview34-ctrader-price-$label'),
                          textDirection: TextDirection.ltr,
                          style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(timestamp, textDirection: TextDirection.ltr,
              style: TextStyle(color: p.muted, fontSize: 12)),
        ],
      ),
    );
  }
}
