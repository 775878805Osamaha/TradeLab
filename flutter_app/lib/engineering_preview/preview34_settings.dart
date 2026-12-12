import 'dart:async';

import 'package:flutter/material.dart';

import '../pine_runtime/pine_preview_diagnostics.dart';
import 'preview34_glyph.dart';
import 'preview34_ui.dart';

class Preview34Settings extends StatelessWidget {
  const Preview34Settings({
    super.key,
    required this.dark,
    required this.locale,
    required this.onDark,
    required this.onLocale,
  });

  final bool dark;
  final Locale locale;
  final ValueChanged<bool> onDark;
  final ValueChanged<Locale> onLocale;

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
    );
    if (context.mounted && selected != null && selected != dark)
      onDark(selected);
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
    final p = PreviewPalette.of(context);
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 9),
          child: Semantics(
            header: true,
            child: Text(
              l('الإعدادات', 'Settings'),
              style: TextStyle(
                color: p.ink,
                fontWeight: FontWeight.w700,
                fontSize: 22,
              ),
            ),
          ),
        ),
        _Group(l('العرض', 'Display')),
        _SettingsRoute(
          key: const ValueKey('preview34-theme-choice'),
          icon: dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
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
        _Group(l('البيانات والحساب', 'Data and account')),
        _SettingsRoute(
          key: const ValueKey('preview34-account'),
          icon: Icons.bookmark_border,
          title: l('الحساب ومصادر السوق', 'Account & market sources'),
          subtitle: l(
            'جلسة محلية · محاكاة فقط',
            'Local session · Simulation only',
          ),
          onTap: () => unawaited(showPreview34Account(context)),
        ),
        _Group(l('متقدم', 'Advanced')),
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
    );
  }
}

Future<void> showPreview34Account(BuildContext context) async {
  await showPreviewPanel<void>(
    context,
    previewLabel(context, 'الحساب ومصادر السوق', 'Account & market sources'),
    Builder(
      builder: (panel) {
        String l(String ar, String en) => previewLabel(panel, ar, en);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Group(l('الحساب', 'Account')),
            PreviewRow(
              title: l('جلسة محلية', 'Local session'),
              subtitle: l(
                'المحاكاة فقط. لا تُرسل أوامر تداول.',
                'Simulation only. No broker orders are submitted.',
              ),
            ),
            _Group(l('مزودو البيانات', 'Data providers')),
            _ProviderStatus(
              key: const ValueKey('preview34-binance-source'),
              provider: 'Binance',
              status: l('مصدر عام', 'Public source'),
              description: l(
                'العملات الرقمية · بيانات سوق فوري دون تسجيل دخول',
                'Digital assets · Public spot market; no sign-in',
              ),
            ),
            _ProviderStatus(
              key: const ValueKey('preview34-ctrader-source'),
              provider: 'cTrader',
              status: l('غير متصل', 'Disconnected'),
              description: l(
                'الذهب والعملات · القراءة فقط بعد موافقة منفصلة',
                'Gold and forex · Read-only after separate approval',
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// Entire row (including its accessory) is one 52dp-or-larger action.
class _SettingsRoute extends StatefulWidget {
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
  State<_SettingsRoute> createState() => _SettingsRouteState();
}

class _SettingsRouteState extends State<_SettingsRoute> {
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return Semantics(
      button: true,
      label: widget.title,
      value: widget.subtitle,
      onTap: widget.onTap,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: widget.onTap,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: _pressed ? p.layer : null,
                border: Border(
                  bottom: BorderSide(color: _focused ? p.accent : p.line),
                ),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      PreviewGlyph(widget.icon, color: p.ink, size: 18),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.title,
                              style: TextStyle(
                                color: p.ink,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              widget.subtitle,
                              style: TextStyle(color: p.muted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      PreviewGlyph(
                        Icons.chevron_right,
                        color: p.muted,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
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
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  provider,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: p.line),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    status,
                    style: TextStyle(
                      color: p.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(description, style: TextStyle(color: p.muted, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 3),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: TextStyle(
          color: PreviewPalette.of(context).muted,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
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
