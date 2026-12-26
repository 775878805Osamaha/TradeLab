import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'trade_design_system.dart';

/// Four real shell routes. The shell continues to own selection/navigation.
class TradeShellNavigation extends StatelessWidget {
  const TradeShellNavigation({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const _tabs = [
    (
      ar: 'قائمة المراقبة',
      en: 'Watchlist',
      shortAr: 'المراقبة',
      shortEn: 'Watch',
      icon: TradeGlyph.watch,
    ),
    (
      ar: 'رسوم بيانية',
      en: 'Chart',
      shortAr: 'الشارت',
      shortEn: 'Chart',
      icon: TradeGlyph.chart,
    ),
    (
      ar: 'النتائج',
      en: 'Results',
      shortAr: 'نتائج',
      shortEn: 'Stats',
      icon: TradeGlyph.results,
    ),
    (
      ar: 'الحساب',
      en: 'Account',
      shortAr: 'حساب',
      shortEn: 'Profile',
      icon: TradeGlyph.wallet,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    return Material(
      key: const Key('trade-shell-navigation'),
      color: color.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: color.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          // Some localized labels wrap at larger text scales. Give each
          // destination the full height of the tallest tab so neither the
          // indicator nor the bottom of the touch target drifts.
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final labelWidth = constraints.maxWidth / _tabs.length -
                    _ShellTab._padding.horizontal;
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var index = 0; index < _tabs.length; index++)
                        Expanded(
                          child: _tab(context, index, arabic, labelWidth),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int index, bool arabic, double width) {
    final tab = _tabs[index];
    final full = arabic ? tab.ar : tab.en;
    final short = arabic ? tab.shortAr : tab.shortEn;
    final scaler = MediaQuery.textScalerOf(context);
    // Keep the standard shell wording. At enlarged system text sizes, use
    // the heavier selected style so changing tabs never changes the wording.
    var showFull = true;
    var wrap = true;
    if (scaler.scale(_ShellTab._labelStyle.fontSize!) >
        _ShellTab._labelStyle.fontSize!) {
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        locale: Localizations.maybeLocaleOf(context),
        textScaler: scaler,
      );
      final style = DefaultTextStyle.of(context).style.merge(
            _ShellTab._labelStyle.copyWith(fontWeight: FontWeight.w800),
          );
      bool fits(String value) {
        if (width <= 0) return false;
        painter.maxLines = 1;
        for (final word in value.split(' ')) {
          painter.text = TextSpan(text: word, style: style);
          painter.layout();
          if (painter.width > width) return false;
        }
        painter.maxLines = 2;
        painter.text = TextSpan(text: value, style: style);
        painter.layout(maxWidth: width);
        return !painter.didExceedMaxLines;
      }

      try {
        showFull = fits(full);
        wrap = showFull || fits(short);
      } finally {
        painter.dispose();
      }
    }
    return FocusTraversalOrder(
      order: NumericFocusOrder(index.toDouble()),
      child: _ShellTab(
        key: ValueKey('trade-shell-tab-$index'),
        index: index,
        label: full,
        visibleLabel: showFull ? full : short,
        wrapLabel: wrap,
        icon: tab.icon,
        active: index == selectedIndex,
        onTap: () => onSelected(index),
      ),
    );
  }
}

class _ShellTab extends StatelessWidget {
  const _ShellTab({
    super.key,
    required this.index,
    required this.label,
    required this.visibleLabel,
    required this.wrapLabel,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final int index;
  final String label, visibleLabel;
  final bool wrapLabel;
  final TradeGlyph icon;
  final bool active;
  final VoidCallback onTap;

  static const _padding = EdgeInsets.fromLTRB(3, 0, 3, 5);
  static const _labelStyle = TextStyle(height: 1.12, fontSize: 10.5);

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final foreground = active ? color.primary : color.onSurfaceVariant;
    final duration = media.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 140);
    return Semantics(
      button: true,
      selected: active,
      label: label,
      sortKey: OrdinalSortKey(index.toDouble()),
      onTap: onTap,
      child: InkWell(
        excludeFromSemantics: true,
        focusColor: color.primary.withValues(alpha: .12),
        onTap: onTap,
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58),
            child: Padding(
              padding: _padding,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: duration,
                    height: 2,
                    width: active ? 22 : 0,
                    decoration: BoxDecoration(
                      color: color.primary,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                  const SizedBox(height: 4),
                  AnimatedContainer(
                    duration: duration,
                    height: 27,
                    width: 40,
                    decoration: BoxDecoration(
                      color: active
                          ? color.primary.withValues(alpha: .09)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: TradeVectorIcon(icon, size: 19, color: foreground),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    visibleLabel,
                    textAlign: TextAlign.center,
                    softWrap: wrapLabel,
                    maxLines: wrapLabel ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: _labelStyle.copyWith(
                      color: foreground,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
