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
    Widget arrow() => Padding(
      padding: const EdgeInsetsDirectional.only(end: 16),
      child: PreviewGlyph(Icons.chevron_right, color: p.muted, size: 16),
    );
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
        PreviewRow(
          key: const ValueKey('preview34-theme-choice'),
          title: l('المظهر', 'Appearance'),
          subtitle: dark ? l('داكن', 'Dark') : l('فاتح', 'Light'),
          trailing: arrow(),
          onTap: () => unawaited(_theme(context)),
        ),
        PreviewRow(
          key: const ValueKey('preview34-language-choice'),
          title: l('لغة العرض', 'Display language'),
          subtitle: locale.languageCode == 'ar' ? 'العربية' : 'English',
          trailing: arrow(),
          onTap: () => unawaited(_language(context)),
        ),
        _Group(l('البيانات والحساب', 'Data and account')),
        PreviewRow(
          key: const ValueKey('preview34-account'),
          title: l('الحساب ومصادر السوق', 'Account & market sources'),
          subtitle: l(
            'جلسة محلية · محاكاة فقط',
            'Local session · Simulation only',
          ),
          trailing: arrow(),
          onTap: () => unawaited(showPreview34Account(context)),
        ),
        _Group(l('متقدم', 'Advanced')),
        PreviewRow(
          key: const ValueKey('preview34-advanced-diagnostics'),
          title: l('أدوات التشخيص', 'Diagnostics'),
          subtitle: l(
            'يبدأ التسجيل بطلبك فقط',
            'Recording starts only on request',
          ),
          trailing: arrow(),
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
            PreviewRow(
              key: const ValueKey('preview34-binance-source'),
              title: 'Binance',
              subtitle: l(
                'عملات رقمية · سوق فوري عام، دون تسجيل دخول',
                'Digital assets · Public spot market; no sign-in',
              ),
            ),
            PreviewRow(
              key: const ValueKey('preview34-ctrader-source'),
              title: 'cTrader',
              subtitle: l(
                'الذهب والعملات · غير متصل؛ القراءة فقط بعد موافقة منفصلة',
                'Gold and forex · Disconnected; read-only after separate approval',
              ),
            ),
          ],
        );
      },
    ),
  );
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
