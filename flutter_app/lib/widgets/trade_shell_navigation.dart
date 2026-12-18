import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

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
    ('قائمة المراقبة', 'Watchlist', Icons.bookmark_border, Icons.bookmark),
    ('رسوم بيانية', 'Chart', Icons.show_chart_outlined, Icons.show_chart),
    ('النتائج', 'Results', Icons.bar_chart_outlined, Icons.bar_chart),
    (
      'الحساب',
      'Account',
      Icons.account_balance_outlined,
      Icons.account_balance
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
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var index = 0; index < _tabs.length; index++)
                    Expanded(
                      child: FocusTraversalOrder(
                        order: NumericFocusOrder(index.toDouble()),
                        child: _ShellTab(
                          key: ValueKey('trade-shell-tab-$index'),
                          index: index,
                          label: arabic ? _tabs[index].$1 : _tabs[index].$2,
                          icon: _tabs[index].$3,
                          activeIcon: _tabs[index].$4,
                          active: index == selectedIndex,
                          onTap: () => onSelected(index),
                        ),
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

class _ShellTab extends StatelessWidget {
  const _ShellTab({
    super.key,
    required this.index,
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.active,
    required this.onTap,
  });

  final int index;
  final String label;
  final IconData icon, activeIcon;
  final bool active;
  final VoidCallback onTap;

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
              padding: const EdgeInsets.fromLTRB(3, 0, 3, 5),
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
                    child: Icon(active ? activeIcon : icon,
                        size: 19, color: foreground),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      height: 1.12,
                      fontSize: 10.5,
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
