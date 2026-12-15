import 'package:flutter/material.dart';

import '../data/watchlist_controller.dart';
import 'preview34_glyph.dart';
import 'preview34_ui.dart';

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

Future<String?> _name(
  BuildContext context,
  WatchlistController watch, {
  WatchlistCollection? group,
}) =>
    showPreviewPanel<String>(
      context,
      group == null
          ? previewLabel(context, 'قائمة مراقبة جديدة', 'New watchlist')
          : previewLabel(context, 'تغيير اسم القائمة', 'Rename watchlist'),
      _ListName(watch: watch, group: group),
      fitContent: true,
    );

class _ListName extends StatefulWidget {
  const _ListName({required this.watch, this.group});
  final WatchlistController watch;
  final WatchlistCollection? group;

  @override
  State<_ListName> createState() => _ListNameState();
}

class _ListNameState extends State<_ListName> {
  late final _editor = TextEditingController(text: widget.group?.name);
  bool _error = false;

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  void _save() {
    final name = _editor.text;
    if (!widget.watch.canNameCollection(name, exceptId: widget.group?.id)) {
      setState(() => _error = true);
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
          const SizedBox(height: 6),
          PreviewAction(
            key: const Key('preview34-watchlist-save-name'),
            label: l('حفظ', 'Save'),
            showLabel: true,
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}
