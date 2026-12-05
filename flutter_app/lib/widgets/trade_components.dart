import 'package:flutter/material.dart';

import '../theme/tradelab_theme.dart';

class TradeSectionTitle extends StatelessWidget {
  const TradeSectionTitle(this.title, {this.trailing, super.key});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

class TradeSurface extends StatelessWidget {
  const TradeSurface({required this.child, this.padding, super.key});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: padding ?? const EdgeInsets.all(TradeSpacing.md),
          child: child,
        ),
      );
}

class TradeStatusChip extends StatelessWidget {
  const TradeStatusChip({required this.label, this.connected = false, super.key});

  final String label;
  final bool connected;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          color: (connected ? TradeColors.positive : Theme.of(context).colorScheme.outline)
              .withValues(alpha: .11),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.circle,
                size: 7,
                color: connected
                    ? TradeColors.positive
                    : Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(width: 5),
            Flexible(child: Text(label, maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall)),
          ],
        ),
      );
}

class TradeEmptyState extends StatelessWidget {
  const TradeEmptyState({
    required this.icon,
    required this.title,
    required this.description,
    super.key,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(TradeSpacing.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 34, color: TradeColors.blueLight),
              const SizedBox(height: 8),
              Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  )),
              const SizedBox(height: 6),
              Text(description,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      )),
            ],
          ),
        ),
      );
}

class TradePageHeading extends StatelessWidget {
  const TradePageHeading({required this.title, required this.subtitle,
    this.trailing, super.key});
  final String title, subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800,
            color: scheme.onSurface, height: 1.2)),
          const SizedBox(height: 4),
          Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        ])),
      if (trailing != null) trailing!,
    ]);
  }
}

/// Compact underline tabs rather than generic Material choice pills.
class TradeTextTabs extends StatelessWidget {
  const TradeTextTabs({required this.labels, required this.selected,
    required this.onSelect, super.key});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (var i = 0; i < labels.length; i++)
          Semantics(selected: i == selected, button: true,
            child: InkWell(onTap: () => onSelect(i),
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(
                  width: 2, color: i == selected ? TradeColors.blue : Colors.transparent))),
                alignment: Alignment.center,
                child: Text(labels[i], style: TextStyle(fontSize: 13,
                  color: i == selected ? TradeColors.blue : scheme.onSurfaceVariant,
                  fontWeight: i == selected ? FontWeight.w700 : FontWeight.w500)),
              ))),
      ]));
  }
}
