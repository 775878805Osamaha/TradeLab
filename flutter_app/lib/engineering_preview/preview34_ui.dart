import 'package:flutter/material.dart';
import 'preview34_glyph.dart';

/// Private-preview controls. Colors are TradeLab tokens, not copied brand art.
String previewLabel(BuildContext context, String ar, String en) =>
    Localizations.localeOf(context).languageCode == 'ar' ? ar : en;

class PreviewPalette {
  const PreviewPalette(
    this.surface,
    this.layer,
    this.line,
    this.ink,
    this.muted,
    this.accent,
  );
  final Color surface, layer, line, ink, muted, accent;
  static PreviewPalette of(BuildContext context) =>
      forBrightness(Theme.of(context).brightness);
  static PreviewPalette forBrightness(Brightness brightness) =>
      brightness == Brightness.dark
          ? const PreviewPalette(
              Color(0xff0e0f12),
              Color(0xff191b21),
              Color(0xff2a2e39),
              Color(0xfff0f3fa),
              Color(0xffa0a7b4),
              Color(0xff82a8ff),
            )
          : const PreviewPalette(
              Color(0xffffffff),
              Color(0xfff0f3fa),
              Color(0xffe0e3eb),
              Color(0xff131722),
              Color(0xff5d6676),
              Color(0xff2456d8),
            );
}

ThemeData preview34Theme(Brightness brightness,
    {String? fontFamily, List<String>? fontFamilyFallback}) {
  final p = PreviewPalette.forBrightness(brightness);
  final scheme =
      ColorScheme.fromSeed(seedColor: p.accent, brightness: brightness)
          .copyWith(
    primary: p.accent,
    surface: p.surface,
    onSurface: p.ink,
    onSurfaceVariant: p.muted,
    outline: p.line,
    outlineVariant: p.line,
    surfaceContainer: p.surface,
    surfaceContainerLow: p.surface,
    surfaceContainerHigh: p.layer,
    surfaceContainerHighest: p.layer,
  );
  return ThemeData(
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      scaffoldBackgroundColor: p.surface,
      dividerColor: p.line,
      splashFactory: NoSplash.splashFactory);
}

/// Keeps focus, semantics and keyboard activation without a Material surface
/// or ink ripple. A press state is immediate; no unmeasured animation curve.
class PreviewAction extends StatefulWidget {
  const PreviewAction({
    super.key,
    required this.label,
    this.icon,
    this.showLabel = false,
    this.selected,
    this.onPressed,
    this.size = 44,
    this.stacked = false,
  });
  final String label;
  final IconData? icon;
  final bool showLabel;
  final bool stacked;
  final bool? selected;
  final VoidCallback? onPressed;
  final double size;
  @override
  State<PreviewAction> createState() => _PreviewActionState();
}

class _PreviewActionState extends State<PreviewAction> {
  bool _down = false;
  bool _focused = false;
  @override
  Widget build(BuildContext context) {
    final colors = PreviewPalette.of(context);
    final enabled = widget.onPressed != null;
    final active = widget.selected == true;
    final ink = !enabled
        ? colors.muted
        : active
            ? colors.accent
            : colors.ink;
    final symbol =
        widget.icon == null ? null : PreviewGlyph(widget.icon!, color: ink);
    final caption = widget.showLabel
        ? Text(
            widget.label,
            maxLines: widget.stacked ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            textAlign: widget.stacked ? TextAlign.center : TextAlign.start,
            style: TextStyle(
                color: ink,
                fontWeight: FontWeight.w600,
                fontSize: widget.stacked ? 11 : 13),
          )
        : null;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      label: widget.label,
      onTap: widget.onPressed,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          enabled: enabled,
          onShowFocusHighlight: (focus) => setState(() => _focused = focus),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onPressed?.call();
                return null;
              },
            ),
          },
          child: Tooltip(
            message: widget.label,
            excludeFromSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: enabled ? (_) => setState(() => _down = true) : null,
              onTapUp: enabled ? (_) => setState(() => _down = false) : null,
              onTapCancel: enabled ? () => setState(() => _down = false) : null,
              onTap: widget.onPressed,
              child: Container(
                constraints: BoxConstraints(
                  minWidth: widget.size,
                  minHeight: widget.size,
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: widget.showLabel ? 10 : 0,
                ),
                decoration: BoxDecoration(
                  color: (_down || active) && enabled ? colors.layer : null,
                  borderRadius: BorderRadius.circular(6),
                  border: _focused
                      ? Border.all(color: colors.accent, width: 1)
                      : null,
                ),
                child: Center(
                  heightFactor: 1,
                  child: widget.stacked
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            if (symbol != null) symbol,
                            if (symbol != null && caption != null)
                              const SizedBox(height: 2),
                            if (caption != null) caption,
                          ]),
                        )
                      : Row(mainAxisSize: MainAxisSize.min, children: [
                          if (symbol != null) symbol,
                          if (symbol != null && caption != null)
                            const SizedBox(width: 5),
                          if (caption != null) caption,
                        ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PreviewRow extends StatelessWidget {
  const PreviewRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: onTap != null,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 11, 8, 11),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Uses a real route, system back and keyboard insets. No simulated motion.
Future<T?> showPreviewPanel<T>(
  BuildContext context,
  String title,
  Widget child,
) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: PreviewPalette.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .62,
        minChildSize: .36,
        maxChildSize: .94,
        builder: (context, scroll) {
          final p = PreviewPalette.of(context);
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SafeArea(
              top: false,
              child: CustomScrollView(
                controller: scroll,
                slivers: [
                  SliverToBoxAdapter(
                      child: Center(
                          child: Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            color: p.line,
                            borderRadius: BorderRadius.circular(4)),
                        child: const SizedBox(width: 32, height: 4)),
                  ))),
                  SliverToBoxAdapter(
                    child: Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding:
                                const EdgeInsetsDirectional.only(start: 16),
                            child: Text(
                              title,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: p.ink,
                              ),
                            ),
                          ),
                        ),
                        PreviewAction(
                          label: previewLabel(context, 'إغلاق', 'Close'),
                          icon: Icons.close,
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                  SliverToBoxAdapter(child: child),
                ],
              ),
            ),
          );
        },
      ),
    );

class PreviewSearch extends StatelessWidget {
  const PreviewSearch({
    super.key,
    required this.label,
    required this.onChanged,
  });
  final String label;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.layer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: TextField(
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: label,
          hintStyle: TextStyle(color: p.muted),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          filled: false,
          prefixIcon: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: PreviewGlyph(Icons.search, color: p.muted)),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 11,
            horizontal: 12,
          ),
        ),
      ),
    );
  }
}
