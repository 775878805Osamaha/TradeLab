import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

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

ThemeData preview34Theme(
  Brightness brightness, {
  String? fontFamily,
  List<String>? fontFamilyFallback,
}) {
  final p = PreviewPalette.forBrightness(brightness);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: p.accent,
        brightness: brightness,
      ).copyWith(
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
    splashFactory: NoSplash.splashFactory,
  );
}

/// Shared type/spacing for the isolated Preview's top-level, editor and
/// sheet routes. Components own their tokens instead of inheriting AppBar
/// styling from Material.
enum PreviewHeadingSize { page, panel, compact }

class PreviewHeading extends StatelessWidget {
  const PreviewHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.size = PreviewHeadingSize.panel,
  });

  final String title;
  final String? subtitle;
  final PreviewHeadingSize size;

  @override
  Widget build(BuildContext context) {
    final colors = PreviewPalette.of(context);
    final compact = size == PreviewHeadingSize.compact;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.ink,
              fontSize: size == PreviewHeadingSize.page ? 22 : 16,
              fontWeight: compact ? FontWeight.w600 : FontWeight.w700,
              height: 1.18,
            ),
          ),
        ),
        if (subtitle case final text?) ...[
          const SizedBox(height: 4),
          Text(
            text,
            style: TextStyle(color: colors.muted, fontSize: 12, height: 1.32),
          ),
        ],
      ],
    );
  }
}

/// Compact app-owned header used by market discovery and settings. The
/// controls keep separate 44dp targets; only the title can ellipsize.
class PreviewChromeBar extends StatelessWidget {
  const PreviewChromeBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.drawDivider = true,
    this.allowTwoTitleLines = false,
    this.titleControl,
  });

  final String title;
  final List<Widget> actions;
  final bool drawDivider;
  final bool allowTwoTitleLines;
  final Widget? titleControl;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: drawDivider ? Border(bottom: BorderSide(color: p.line)) : null,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
          child: Row(
            children: [
              Expanded(
                child: titleControl ?? PreviewHeading(
                  title: title,
                  size: allowTwoTitleLines
                      ? PreviewHeadingSize.panel
                      : PreviewHeadingSize.compact,
                ),
              ),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared focus, keyboard, pointer and accessibility behavior for full rows.
/// Keep independent row accessories outside this action to avoid accidental
/// navigation when the user toggles a favorite.
class PreviewTapRegion extends StatefulWidget {
  const PreviewTapRegion({
    super.key,
    required this.label,
    this.value,
    this.selected,
    this.onTap,
    this.onLongPress,
    this.longPressLabel,
    required this.child,
  });

  final String label;
  final String? value;
  final bool? selected;
  final VoidCallback? onTap, onLongPress;
  final String? longPressLabel;
  final Widget child;

  @override
  State<PreviewTapRegion> createState() => _PreviewTapRegionState();
}

class _PreviewRowSecondaryIntent extends Intent {
  const _PreviewRowSecondaryIntent();
}

class _PreviewTapRegionState extends State<PreviewTapRegion> {
  bool _focused = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final enabled = widget.onTap != null;
    final secondary = widget.onLongPress;
    final secondaryLabel = widget.longPressLabel;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      value: widget.value,
      selected: widget.selected,
      onTap: widget.onTap,
      onLongPress: secondary,
      customSemanticsActions: secondary == null || secondaryLabel == null
          ? null
          : {CustomSemanticsAction(label: secondaryLabel): secondary},
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          enabled: enabled,
          onShowFocusHighlight: (focus) => setState(() => _focused = focus),
          shortcuts: {
            const SingleActivator(LogicalKeyboardKey.enter): const ActivateIntent(),
            const SingleActivator(LogicalKeyboardKey.space): const ActivateIntent(),
            if (secondary != null)
              const SingleActivator(LogicalKeyboardKey.enter, shift: true):
                const _PreviewRowSecondaryIntent(),
          },
          actions: {
            if (secondary != null)
              _PreviewRowSecondaryIntent: CallbackAction<_PreviewRowSecondaryIntent>(
                onInvoke: (_) { secondary(); return null; },
              ),
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap?.call();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled ? (_) => setState(() => _down = true) : null,
            onTapUp: enabled ? (_) => setState(() => _down = false) : null,
            onTapCancel: enabled ? () => setState(() => _down = false) : null,
            onTap: widget.onTap,
            onLongPress: secondary == null ? null : () {
              if (_down) setState(() => _down = false);
              secondary();
            },
            child: Container(
              decoration: BoxDecoration(
                color: enabled && _down ? p.layer : null,
              ),
              foregroundDecoration: _focused
                  ? BoxDecoration(border: Border.all(color: p.accent))
                  : const BoxDecoration(),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class PreviewSectionLabel extends StatelessWidget {
  const PreviewSectionLabel(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 4),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: TextStyle(
          color: PreviewPalette.of(context).muted,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1.25,
        ),
      ),
    ),
  );
}

/// Retains EditableText's IME, autofill and selection. Only the field chrome
/// is replaced; focus and error states remain distinguishable without color.
InputDecoration previewFieldDecoration(
  BuildContext context, {
  required String label,
  String? error,
}) {
  final colors = PreviewPalette.of(context);
  OutlineInputBorder outline(Color color, {double width = 1}) =>
      OutlineInputBorder(
        borderSide: BorderSide(color: color, width: width),
        borderRadius: BorderRadius.circular(6),
      );
  final errorColor = Theme.of(context).colorScheme.error;
  return InputDecoration(
    labelText: label,
    errorText: error,
    counterText: '',
    filled: true,
    fillColor: colors.layer,
    isDense: true,
    labelStyle: TextStyle(color: colors.muted, fontSize: 13),
    floatingLabelStyle: TextStyle(color: colors.ink, fontSize: 13),
    contentPadding: const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 12),
    border: outline(colors.line),
    enabledBorder: outline(colors.line),
    focusedBorder: outline(colors.accent, width: 2),
    errorBorder: outline(errorColor),
    focusedErrorBorder: outline(errorColor, width: 2),
  );
}

/// Keeps focus, semantics and keyboard activation without a Material surface
/// or ink ripple. A press state is immediate; no unmeasured animation curve.
class PreviewAction extends StatefulWidget {
  const PreviewAction({
    super.key,
    required this.label,
    this.visibleLabel,
    this.horizontalPadding = 10,
    this.icon,
    this.showLabel = false,
    this.selected,
    this.onPressed,
    this.size = 44,
    this.stacked = false,
    this.flatSelection = false,
    this.iconSize = 20,
    this.contentAlignment = Alignment.center,
    this.labelLines,
    this.labelAlignment,
    this.tabIndicator = false,
    this.indicatorAtTop = false,
  });
  final String label;
  final String? visibleLabel;
  final double horizontalPadding;
  final IconData? icon;
  final bool showLabel;
  final bool stacked;
  final bool flatSelection;
  final double iconSize;
  final AlignmentGeometry contentAlignment;
  final int? labelLines;
  final TextAlign? labelAlignment;
  final bool tabIndicator;
  final bool indicatorAtTop;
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
    final symbol = widget.icon == null
        ? null
        : PreviewGlyph(widget.icon!, color: ink, size: widget.iconSize);
    final caption = widget.showLabel
        ? Text(
            widget.visibleLabel ?? widget.label,
            maxLines: widget.labelLines ?? (widget.stacked ? 2 : 1),
            overflow: TextOverflow.ellipsis,
            textAlign:
                widget.labelAlignment ??
                (widget.stacked ? TextAlign.center : TextAlign.start),
            style: TextStyle(
              color: ink,
              fontWeight: FontWeight.w600,
              fontSize: widget.stacked ? 11 : 13,
            ),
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
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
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
                  horizontal: widget.showLabel ? widget.horizontalPadding : 0,
                ),
                foregroundDecoration: widget.tabIndicator && active
                    ? BoxDecoration(
                        border: Border(
                          top: widget.indicatorAtTop
                              ? BorderSide(color: colors.accent, width: 2)
                              : BorderSide.none,
                          bottom: !widget.indicatorAtTop
                              ? BorderSide(color: colors.accent, width: 2)
                              : BorderSide.none,
                        ),
                      )
                    : null,
                decoration: BoxDecoration(
                  color: (_down || (active && !widget.flatSelection)) && enabled
                      ? colors.layer
                      : null,
                  borderRadius: BorderRadius.circular(6),
                  border: _focused
                      ? Border.all(color: colors.accent, width: 1)
                      : null,
                ),
                child: Align(
                  alignment: widget.contentAlignment,
                  heightFactor: 1,
                  child: widget.stacked
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (symbol != null) symbol,
                              if (symbol != null && caption != null)
                                const SizedBox(height: 2),
                              if (caption != null) caption,
                            ],
                          ),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (symbol != null) symbol,
                            if (symbol != null && caption != null)
                              const SizedBox(width: 5),
                            if (caption != null) Flexible(child: caption),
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

class PreviewRow extends StatelessWidget {
  const PreviewRow({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleLines = 2,
    this.titleDirection,
    this.trailing,
    this.onTap,
  });
  final String title;
  final String? subtitle;
  final int subtitleLines;
  final TextDirection? titleDirection;
  final Widget? trailing;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final text = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 11, 8, 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            textDirection: titleDirection,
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
              maxLines: subtitleLines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.muted, fontSize: 12),
            ),
          ],
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: onTap == null
                ? text
                : _PreviewRowAction(onTap: onTap!, child: text),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Only the primary action takes this focus stop. The trailing control is a
/// sibling, so pinning or toggling a row does not trigger its primary action.
class _PreviewRowAction extends StatefulWidget {
  const _PreviewRowAction({required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_PreviewRowAction> createState() => _PreviewRowActionState();
}

class _PreviewRowActionState extends State<_PreviewRowAction> {
  bool _focusHighlight = false;

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    onShowFocusHighlight: (value) => setState(() => _focusHighlight = value),
    actions: {
      ActivateIntent: CallbackAction<ActivateIntent>(
        onInvoke: (_) {
          widget.onTap();
          return null;
        },
      ),
    },
    child: Semantics(
      button: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: widget.onTap,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: _focusHighlight
                ? Border.all(color: PreviewPalette.of(context).accent)
                : null,
          ),
          child: widget.child,
        ),
      ),
    ),
  );
}

/// Owned sheet chrome. Flutter supplies focus, back and accessibility only.
Future<T?> showPreviewPanel<T>(
  BuildContext context,
  String title,
  Widget child, {
  bool compact = false,
  bool fitContent = false,
  WidgetBuilder? headerAction,
  // Some transactional editors own their scroller so actions stay visible.
  bool bodyOwnsScroll = false,
  // Consumers that check route ownership can opt in to waiting until the
  // reverse transition is complete, not just until pop returns a value.
  bool waitForDismissal = false,
}) {
  assert(!bodyOwnsScroll || fitContent);
  final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  final barrier = MaterialLocalizations.of(context).modalBarrierDismissLabel;
  final route = _PreviewPanelRoute<T>(
    title: title,
    child: child,
    barrier: barrier,
    reducedMotion: reduced,
    compact: compact,
    fitContent: fitContent,
    headerAction: headerAction,
    bodyOwnsScroll: bodyOwnsScroll,
  );
  final result = Navigator.of(context).push<T>(route);
  if (!waitForDismissal) return result;
  return result.then((value) async {
    await route.completed;
    return value;
  });
}

class _PreviewPanelRoute<T> extends PopupRoute<T> {
  _PreviewPanelRoute({
    required this.title,
    required this.child,
    required this.barrier,
    required this.reducedMotion,
    required this.compact,
    required this.fitContent,
    required this.headerAction,
    required this.bodyOwnsScroll,
  });
  final String title, barrier;
  final WidgetBuilder? headerAction;
  final Widget child;
  final bool reducedMotion, compact, fitContent, bodyOwnsScroll;

  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => barrier;
  @override
  Color get barrierColor => const Color(0x7309152a);
  @override
  Duration get transitionDuration =>
      reducedMotion ? Duration.zero : const Duration(milliseconds: 180);
  @override
  Duration get reverseTransitionDuration =>
      reducedMotion ? Duration.zero : const Duration(milliseconds: 140);
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => reducedMotion
      ? child
      : SlideTransition(
          position: animation
              .drive(CurveTween(curve: Curves.easeOutCubic))
              .drive(
                Tween<Offset>(begin: const Offset(0, .8), end: Offset.zero),
              ),
          child: child,
        );

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: fitContent
                ? LayoutBuilder(
                    builder: (context, bounds) => ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: bounds.maxHeight * .94,
                      ),
                      child: _frame(
                        context,
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _header(context),
                            Flexible(
                              child: bodyOwnsScroll
                                  ? child
                                  : SingleChildScrollView(
                                      key: const ValueKey('preview-panel-content'),
                                      keyboardDismissBehavior:
                                          ScrollViewKeyboardDismissBehavior.onDrag,
                                      child: child,
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : DraggableScrollableSheet(
                    expand: false,
                    initialChildSize: compact ? .36 : .62,
                    minChildSize: .36,
                    maxChildSize: .94,
                    snap: !reducedMotion,
                    snapSizes: const [.62],
                    shouldCloseOnMinExtent: false,
                    builder: (panel, scroll) => _frame(
                      panel,
                      CustomScrollView(
                        controller: scroll,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        slivers: [
                          SliverToBoxAdapter(child: _gripper(panel)),
                          SliverToBoxAdapter(child: _header(panel)),
                          SliverToBoxAdapter(child: child),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _gripper(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.only(top: 9, bottom: 3),
      child: SizedBox(
        width: 38,
        height: 4,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: PreviewPalette.of(context).muted.withAlpha(117),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    ),
  );

  Widget _header(BuildContext context) => PreviewChromeBar(
    title: title,
    actions: [
      if (headerAction != null) headerAction!(context),
      PreviewAction(
        label: previewLabel(context, 'إغلاق', 'Close'),
        icon: Icons.close,
        onPressed: () => Navigator.pop(context),
      ),
    ],
  );

  Widget _frame(BuildContext context, Widget scroll) {
    final p = PreviewPalette.of(context);
    const radius = BorderRadius.vertical(top: Radius.circular(14));
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      namesRoute: true,
      label: title,
      child: DecoratedBox(
        key: const ValueKey('preview34-panel-frame'),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: radius,
          border: Border(top: BorderSide(color: p.line)),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            type: MaterialType.transparency,
            child: SafeArea(top: false, child: scroll),
          ),
        ),
      ),
    );
  }
}

class PreviewSearch extends StatefulWidget {
  const PreviewSearch({
    super.key,
    required this.label,
    required this.onChanged,
    this.onSubmitted,
    this.showLeadingIcon = true,
  });
  final String label;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool showLeadingIcon;
  @override
  State<PreviewSearch> createState() => _PreviewSearchState();
}

class _PreviewSearchState extends State<PreviewSearch> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  void _clear() {
    if (_text.text.isEmpty) return;
    _text.clear();
    _focus.requestFocus();
    widget.onChanged('');
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.layer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent ||
              event.logicalKey != LogicalKeyboardKey.escape ||
              !_focus.hasFocus ||
              _text.text.isEmpty) {
            return KeyEventResult.ignored;
          }
          _clear();
          return KeyEventResult.handled;
        },
        child: TextField(
          controller: _text,
          focusNode: _focus,
          textInputAction: TextInputAction.search,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          decoration: InputDecoration(
            hintText: widget.label,
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _text,
              builder: (context, value, child) => value.text.isEmpty
                  ? const SizedBox.shrink()
                  : SizedBox.square(
                      // A PreviewAction normally expands to its available
                      // width. As a suffix it must leave room for typed text.
                      dimension: 48,
                      child: TextFieldTapRegion(
                        child: PreviewAction(
                          label: previewLabel(
                            context,
                            'مسح البحث',
                            'Clear search',
                          ),
                          icon: Icons.close,
                          onPressed: _clear,
                        ),
                      ),
                    ),
            ),
            hintStyle: TextStyle(color: p.muted),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            errorBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            filled: false,
            prefixIcon: widget.showLeadingIcon
                ? Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: PreviewGlyph(Icons.search, color: p.muted),
                  )
                : null,
            contentPadding: const EdgeInsets.symmetric(
              vertical: 11,
              horizontal: 12,
            ),
          ),
        ),
      ),
    );
  }
}
