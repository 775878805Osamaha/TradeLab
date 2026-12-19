import 'package:flutter/material.dart';

import '../data/watchlist_controller.dart';
import 'preview34_glyph.dart';
import 'preview34_ui.dart';

enum PreviewWatchlistMoveResult { moved, cancelled, stale }

/// A selected destination is wrapped so null Favorites is never confused
/// with a dismissed dialog.
Future<PreviewWatchlistMoveResult> showPreviewWatchlistMove(
  BuildContext context,
  WatchlistController watch,
  PublicWatchlistMove move, {
  required bool Function() current,
}) async {
  String l(BuildContext c, String ar, String en) => previewLabel(c, ar, en);
  if (!current()) return PreviewWatchlistMoveResult.stale;
  final destination = await showPreviewPanel<({int? id})>(
    context,
    l(context, 'نقل رمز إلى قائمة', 'Move symbol to watchlist'),
    Builder(builder: (panel) {
      final source = move.sourceName ?? l(panel, 'المفضلة', 'Favorites');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PreviewRow(
            key: const ValueKey('preview34-watchlist-move-source'),
            title: move.code,
            titleDirection: TextDirection.ltr,
            subtitle: l(panel, 'من: $source · Binance Spot',
                'From: $source · Binance Spot'),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 5, 14, 8),
            child: Text(l(panel, 'يُزال الرمز من القائمة الحالية ويُضاف إلى القائمة المختارة.',
              'Removes the symbol from the current list and adds it to the chosen list.')),
          ),
          for (final target in move.targets)
            PreviewRow(
              // Key equality includes its runtime generic type. In
              // particular, Favorites uses an int? slot, not a Null slot.
              key: ValueKey<(String, int?)>((
                'preview34-watchlist-move-destination',
                target.id,
              )),
              title: target.name ?? l(panel, 'المفضلة', 'Favorites'),
              onTap: () => Navigator.of(panel).pop((id: target.id,)),
            ),
        ],
      );
    }),
    fitContent: true,
    waitForDismissal: true,
  );
  if (destination == null) return PreviewWatchlistMoveResult.cancelled;
  if (!context.mounted || !current() ||
      ModalRoute.of(context)?.isCurrent != true) {
    return PreviewWatchlistMoveResult.stale;
  }
  return watch.commitPublicMove(move, destination.id)
      ? PreviewWatchlistMoveResult.moved : PreviewWatchlistMoveResult.stale;
}

/// Owns private local collections, not quote transport or broker watchlists.
Future<bool> showPreviewWatchlistCollections(
  BuildContext context,
  WatchlistController watch,
) async {
  return await showPreviewPanel<bool>(
        context,
        previewLabel(context, 'قوائم المراقبة', 'Watchlists'),
        AnimatedBuilder(
          animation: watch,
          builder: (panel, _) {
            String l(String ar, String en) => previewLabel(panel, ar, en);
            final current = watch.activeCollectionId;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PreviewRow(
                  key: const Key('preview34-watchlist-default'),
                  title: l('المفضلة', 'Favorites'),
                  subtitle: current == null
                      ? l('القائمة الحالية', 'Current list')
                      : l('القائمة الأصلية المحفوظة',
                          'Your original saved list'),
                  onTap: () {
                    if (watch.selectCollection(null))
                      Navigator.pop(panel, true);
                  },
                ),
                for (final group in watch.collections)
                  PreviewRow(
                    key: ValueKey(('preview34-watchlist-collection', group.id)),
                    title: group.name,
                    subtitle: group.id == current
                        ? l('الرموز: ${group.symbols.length} · القائمة الحالية',
                            '${group.symbols.length} symbols · current list')
                        : l('الرموز: ${group.symbols.length}',
                            '${group.symbols.length} symbols'),
                    onTap: () {
                      if (watch.selectCollection(group.id)) {
                        Navigator.pop(panel, true);
                      }
                    },
                    trailing: PreviewAction(
                      key: ValueKey(('preview34-watchlist-edit', group.id)),
                      label: l(
                          'إدارة قائمة ${group.name}', 'Manage ${group.name}'),
                      icon: Icons.more_horiz,
                      onPressed: () => _manage(panel, watch, group),
                    ),
                  ),
                if (watch.collections.length <
                    WatchlistController.maxCollections)
                  PreviewRow(
                    key: const Key('preview34-watchlist-new'),
                    title: l('إنشاء قائمة مراقبة', 'Create watchlist'),
                    trailing: SizedBox(
                      width: 44,
                      child: Center(
                          child: PreviewGlyph(Icons.add,
                              size: 18, color: PreviewPalette.of(panel).muted)),
                    ),
                    onTap: () async {
                      final name = await _name(panel, watch);
                      if (!panel.mounted || name == null) return;
                      if (watch.createCollection(name) != null) {
                        Navigator.pop(panel, true);
                      }
                    },
                  ),
              ],
            );
          },
        ),
        fitContent: true,
      ) ??
      false;
}

Future<void> _manage(
  BuildContext context,
  WatchlistController watch,
  WatchlistCollection group,
) async {
  String l(String ar, String en) => previewLabel(context, ar, en);
  final selected = await showPreviewPanel<String>(
    context,
    group.name,
    Builder(builder: (panel) {
      return Column(children: [
        if (watch.draftNamedOrder(group.id) != null)
          PreviewRow(
            key: const Key('preview34-watchlist-order'),
            title: l('ترتيب الرموز', 'Reorder symbols'),
            subtitle: l('يظهر الترتيب عند اختيار ترتيب القائمة',
                'Applies when using listed order'),
            onTap: () => Navigator.pop(panel, 'order'),
          ),
        if (watch.draftCollectionCopy(group.id) != null)
          PreviewRow(
            key: const Key('preview34-watchlist-copy'),
            title: l('نسخ القائمة', 'Duplicate watchlist'),
            subtitle: l('احتفظ بالرموز وترتيبها في قائمة جديدة',
                'Keep symbols and their order in a new list'),
            onTap: () => Navigator.pop(panel, 'copy'),
          ),
        PreviewRow(
          key: const Key('preview34-watchlist-rename'),
          title: l('تغيير الاسم', 'Rename'),
          onTap: () => Navigator.pop(panel, 'rename'),
        ),
        PreviewRow(
          key: const Key('preview34-watchlist-remove'),
          title: l('حذف هذه القائمة', 'Delete this watchlist'),
          onTap: () => Navigator.pop(panel, 'remove'),
        ),
      ]);
    }),
    fitContent: true,
  );
  if (!context.mounted) return;
  if (selected == 'order') {
    final draft = watch.draftNamedOrder(group.id);
    if (draft == null) return;
    await showPreviewPanel<void>(
      context,
      l('ترتيب الرموز', 'Reorder symbols'),
      _WatchlistOrderEditor(watch: watch, draft: draft),
      fitContent: true,
    );
    return;
  }
  if (selected == 'copy') {
    final draft = watch.draftCollectionCopy(group.id);
    if (draft != null) await _name(context, watch, copy: draft);
    return;
  }
  if (selected == 'rename') {
    final name = await _name(context, watch, group: group);
    if (context.mounted && name != null) watch.renameCollection(group.id, name);
    return;
  }
  if (selected != 'remove') return;
  final confirmed = await showPreviewPanel<bool>(
    context,
    l('حذف قائمة المراقبة؟', 'Delete watchlist?'),
    Builder(builder: (panel) {
      final color = PreviewPalette.of(panel);
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(group.name, style: TextStyle(color: color.ink, fontSize: 15)),
            const SizedBox(height: 8),
            Text(
              l('تُحذف هذه القائمة فقط وتبقى بقية القوائم كما هي.',
                  'Only this list is removed. Your other lists stay unchanged.'),
              style: TextStyle(color: color.muted),
            ),
            const SizedBox(height: 12),
            PreviewAction(
              key: const Key('preview34-watchlist-confirm-remove'),
              label: l('حذف القائمة', 'Delete list'),
              showLabel: true,
              onPressed: () => Navigator.pop(panel, true),
            ),
            PreviewAction(
              label: l('إلغاء', 'Cancel'),
              showLabel: true,
              onPressed: () => Navigator.pop(panel, false),
            ),
          ],
        ),
      );
    }),
    fitContent: true,
  );
  if (context.mounted && confirmed == true) watch.removeCollection(group.id);
}

class _WatchlistOrderEditor extends StatefulWidget {
  const _WatchlistOrderEditor({required this.watch, required this.draft});
  final WatchlistController watch;
  final WatchlistOrderDraft draft;

  @override
  State<_WatchlistOrderEditor> createState() => _WatchlistOrderEditorState();
}

class _WatchlistOrderEditorState extends State<_WatchlistOrderEditor> {
  late final _symbols = widget.draft.symbols.toList();
  bool _stale = false;

  void _move(int index, int next) {
    if (_stale || next < 0 || next >= _symbols.length) return;
    setState(() {
      final moved = _symbols.removeAt(index);
      _symbols.insert(next, moved);
    });
  }

  void _save() {
    if (_stale) return;
    if (widget.watch.saveNamedOrder(widget.draft, _symbols)) {
      Navigator.pop(context);
    } else {
      setState(() => _stale = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
          child: Text(widget.draft.name),
        ),
        for (final (index, code) in _symbols.indexed)
          PreviewRow(
            key: ValueKey('preview34-watchlist-order-row-$code'),
            title: code,
            titleDirection: TextDirection.ltr,
            subtitle: l('الموضع ${index + 1}', 'Position ${index + 1}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PreviewAction(
                  key: ValueKey('preview34-watchlist-order-up-$code'),
                  label: l('انقل $code إلى أعلى', 'Move $code up'),
                  icon: Icons.arrow_upward,
                  onPressed: _stale || index == 0 ? null : () => _move(index, index - 1),
                ),
                PreviewAction(
                  key: ValueKey('preview34-watchlist-order-down-$code'),
                  label: l('انقل $code إلى أسفل', 'Move $code down'),
                  icon: Icons.arrow_downward,
                  onPressed: _stale || index + 1 == _symbols.length
                      ? null : () => _move(index, index + 1),
                ),
              ],
            ),
          ),
        if (_stale)
          Padding(
            padding: const EdgeInsets.all(10),
            child: Semantics(
              liveRegion: true,
              child: Text(l('تغيّرت القائمة. أغلق وأعد فتح الترتيب.',
                'The watchlist changed. Close and reopen ordering.'),
                key: const Key('preview34-watchlist-order-stale')),
            ),
          ),
        Wrap(
          alignment: WrapAlignment.end,
          children: [
            PreviewAction(
              key: const Key('preview34-watchlist-order-cancel'),
              label: l('إلغاء', 'Cancel'),
              showLabel: true,
              onPressed: () => Navigator.pop(context),
            ),
            PreviewAction(
              key: const Key('preview34-watchlist-order-save'),
              label: l('حفظ الترتيب', 'Save order'),
              showLabel: true,
              onPressed: _stale ? null : _save,
            ),
          ],
        ),
      ],
    );
  }
}

Future<String?> _name(
  BuildContext context,
  WatchlistController watch, {
  WatchlistCollection? group,
  WatchlistCopyDraft? copy,
}) =>
    showPreviewPanel<String>(
      context,
      copy != null
          ? previewLabel(context, 'نسخة من قائمة المراقبة', 'Duplicate watchlist')
          : group == null
          ? previewLabel(context, 'قائمة مراقبة جديدة', 'New watchlist')
          : previewLabel(context, 'تغيير اسم القائمة', 'Rename watchlist'),
      _ListName(watch: watch, group: group, copy: copy),
      fitContent: true,
    );

class _ListName extends StatefulWidget {
  const _ListName({required this.watch, this.group, this.copy});
  final WatchlistController watch;
  final WatchlistCollection? group;
  final WatchlistCopyDraft? copy;

  @override
  State<_ListName> createState() => _ListNameState();
}

class _ListNameState extends State<_ListName> {
  late final _editor = TextEditingController(text: widget.group?.name);
  bool _error = false;
  bool _copyStale = false;

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  void _save() {
    if (_copyStale || ModalRoute.of(context)?.isCurrent != true) return;
    final name = _editor.text;
    if (!widget.watch.canNameCollection(name, exceptId: widget.group?.id)) {
      setState(() => _error = true);
      return;
    }
    final copy = widget.copy;
    if (copy != null && widget.watch.copyCollection(copy, name) == null) {
      setState(() => _copyStale = true);
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.copy case final copy?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l('المصدر: ${copy.name} · ${copy.count} رموز',
                    'From ${copy.name} · ${copy.count} symbols'),
                key: const Key('preview34-watchlist-copy-source'),
              ),
            ),
          TextField(
            key: const Key('preview34-watchlist-name'),
            controller: _editor,
            maxLength: 28,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_error) setState(() => _error = false);
            },
            onSubmitted: (_) => _save(),
            decoration: previewFieldDecoration(context,
                    label: l('اسم القائمة', 'List name'))
                .copyWith(
              errorText: _error
                  ? l('أدخل اسمًا صالحًا وغير مكرر.',
                      'Use a unique, valid name.')
                  : null,
            ),
          ),
          if (_copyStale)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l('تغيّرت القوائم. أغلق هذه النافذة وأعد المحاولة.',
                    'Watchlists changed. Close this panel and try again.'),
                key: const Key('preview34-watchlist-copy-stale'),
              ),
            ),
          const SizedBox(height: 6),
          PreviewAction(
            key: const Key('preview34-watchlist-save-name'),
            label: widget.copy == null
                ? l('حفظ', 'Save')
                : l('إنشاء النسخة', 'Create copy'),
            showLabel: true,
            onPressed: _copyStale ? null : _save,
          ),
        ],
      ),
    );
  }
}
