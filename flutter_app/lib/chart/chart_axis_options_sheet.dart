import 'package:flutter/material.dart';

import '../theme/tradelab_theme.dart';
import '../widgets/trade_design_system.dart';

/// A presentation-only axis picker. The route returns a choice to the chart;
/// it never owns a viewport, a preference, or candle data.
class ChartAxisChoice<T> {
  const ChartAxisChoice(
    this.value,
    this.key,
    this.label, {
    this.detail,
    this.selected = false,
    this.toggle = false,
  });

  final T value;
  final Key key;
  final String label;
  final String? detail;
  final bool selected, toggle;
}

Future<T?> showChartAxisOptions<T>(
  BuildContext context, {
  required String title,
  required Key sheetKey,
  required List<ChartAxisChoice<T>> choices,
  String? status,
  Key? statusKey,
  ChartAxisChoice<T>? footer,
  bool footerEnabled = true,
}) {
  final scheme = Theme.of(context).colorScheme;
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: false,
    backgroundColor: scheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (context) => Align(
      heightFactor: 1,
      alignment: Alignment.bottomCenter,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: constraints.maxHeight * .86,
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                key: sheetKey,
                padding: const EdgeInsets.symmetric(
                  horizontal: WorkbenchSpace.inset,
                  vertical: WorkbenchSpace.gap,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.onSurfaceVariant.withValues(alpha: .54),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: const SizedBox(width: 32, height: 4),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (status != null) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Text(
                              status,
                              key: statusKey,
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Flexible(
                      child: SingleChildScrollView(
                        key: const Key('chart-axis-options-scroll'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final choice in choices)
                              _AxisRow<T>(choice: choice),
                          ],
                        ),
                      ),
                    ),
                    if (footer != null) ...[
                      Divider(height: 16, color: scheme.outlineVariant),
                      _AxisRow<T>(
                        choice: footer,
                        enabled: footerEnabled,
                        isFooter: true,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _AxisRow<T> extends StatelessWidget {
  const _AxisRow({
    required this.choice,
    this.enabled = true,
    this.isFooter = false,
  });

  final ChartAxisChoice<T> choice;
  final bool enabled, isFooter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = choice.selected;
    final accent = theme.brightness == Brightness.dark
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: .19), TradeColors.blueLight)
        : TradeColors.rectangleHandle;
    final ink = !enabled
        ? scheme.onSurface.withValues(alpha: .52)
        : selected || isFooter
            ? accent
            : scheme.onSurface;
    final radius = BorderRadius.circular(WorkbenchSpace.radius);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Semantics(
        key: choice.key,
        button: true,
        enabled: enabled,
        selected: !isFooter && !choice.toggle ? selected : null,
        toggled: choice.toggle ? selected : null,
        child: Material(
          color: selected
              ? Color.alphaBlend(
                  accent.withValues(alpha: .09),
                  scheme.surface,
                )
              : isFooter
                  ? scheme.surfaceContainerLow
                  : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: enabled ? () => Navigator.pop(context, choice.value) : null,
            child: Container(
              constraints: const BoxConstraints(
                minHeight: WorkbenchSpace.target,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      choice.label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: ink,
                        fontWeight:
                            selected || isFooter ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
                  if (choice.detail case final detail?) ...[
                    const SizedBox(width: 8),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        detail,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                  if (!isFooter) ...[
                    const SizedBox(width: 10),
                    ExcludeSemantics(
                      child: CustomPaint(
                        size: Size(choice.toggle ? 26 : 18, 18),
                        painter: _AxisIndicator(
                          selected: selected,
                          toggle: choice.toggle,
                          activeColor: accent,
                          inactiveColor:
                              scheme.onSurfaceVariant.withValues(alpha: .72),
                          rtl: Directionality.of(context) == TextDirection.rtl,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AxisIndicator extends CustomPainter {
  const _AxisIndicator({
    required this.selected,
    required this.toggle,
    required this.activeColor,
    required this.inactiveColor,
    required this.rtl,
  });

  final bool selected, toggle, rtl;
  final Color activeColor, inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = selected ? activeColor : inactiveColor
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (toggle) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(1, 3, size.width - 1, 15),
          const Radius.circular(6),
        ),
        pen,
      );
      pen.style = PaintingStyle.fill;
      canvas.drawCircle(
        Offset(selected != rtl ? size.width - 7 : 7, 9),
        3.5,
        pen,
      );
      return;
    }
    if (!selected) return;
    final tick = Path()
      ..moveTo(3.5, 9)
      ..lineTo(7.5, 13)
      ..lineTo(14.5, 5);
    canvas.drawPath(tick, pen);
  }

  @override
  bool shouldRepaint(_AxisIndicator oldDelegate) =>
      oldDelegate.selected != selected ||
      oldDelegate.toggle != toggle ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.inactiveColor != inactiveColor ||
      oldDelegate.rtl != rtl;
}
