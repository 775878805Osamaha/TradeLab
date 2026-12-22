import '../data/secure_record_queue.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/tradelab_data.dart';
import 'preview34_ui.dart';

/// Chart presentation settings only; not a market, account, or Replay record.
abstract final class Preview34FrameFavorites {
  static const limit = 6;

  static Future<void> saveIfCurrent(Preview34FrameFavoriteStore store,
      TradeSource source, String? original, String next,
      Iterable<String> supported, bool Function() current) =>
      SecureRecordQueue.run(Preview34FrameFavoriteStore.key(source), () async {
        decode(original, supported);
        decode(next, supported);
        if (!current()) return;
        final latest = await store.read(source).timeout(const Duration(milliseconds: 600));
        if (!current()) return;
        if (latest != original) throw StateError('Favorites changed');
        if (latest != next) await store.write(source, next);
      });

  static List<String> decode(String? raw, Iterable<String> supported) {
    if (raw == null) return const [];
    if (raw.length > 192) throw const FormatException('Favorites too large');
    final row = jsonDecode(raw);
    if (row is! Map<String, dynamic> || row.length != 2 ||
        row['version'] is! int || row['version'] != 1 ||
        row['frames'] is! List) {
      throw const FormatException('Invalid favorites envelope');
    }
    final frames = row['frames'] as List;
    return _validate(frames, supported);
  }

  static String encode(List<String> frames, Iterable<String> supported) =>
      jsonEncode({'version': 1, 'frames': _validate(frames, supported)});

  static List<String> _validate(List frames, Iterable<String> supported) {
    if (frames.length > limit || frames.toSet().length != frames.length ||
        frames.any((f) => f is! String || !supported.contains(f))) {
      throw const FormatException('Invalid favorite frames');
    }
    return List<String>.unmodifiable(frames.cast<String>());
  }
}

class Preview34FrameFavoriteStore {
  const Preview34FrameFavoriteStore();
  static const _storage = FlutterSecureStorage();

  // Keep the two provider catalogs separate. No account IDs or symbols here.
  static String key(TradeSource source) =>
      'tradelab-preview-timeframe-favorites-v1:${source.name}';

  Future<String?> read(TradeSource source) => _storage.read(key: key(source));
  Future<void> write(TradeSource source, String raw) =>
      _storage.write(key: key(source), value: raw);
}

class Preview34FrameFavoriteEditor extends StatefulWidget {
  const Preview34FrameFavoriteEditor({
    super.key,
    required this.frames,
    required this.initial,
  });
  final List<String> frames, initial;

  @override
  State<Preview34FrameFavoriteEditor> createState() => _EditorState();
}

class _EditorState extends State<Preview34FrameFavoriteEditor> {
  late final _draft = widget.initial.toList(growable: true);

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final full = _draft.length >= Preview34FrameFavorites.limit;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('نجّم الأطر المدعومة لتظهر أولًا في قائمة الإطار.',
            'Star supported intervals to show them first in the interval menu.')),
        Semantics(liveRegion: true, child: Text(full
            ? l('الحد ستة أطر. أزل إطارًا لإضافة آخر.',
                'Six favorites maximum. Remove one to add another.')
            : l('المفضلة: ${_draft.length} من 6', 'Favorites: ${_draft.length} of 6'))),
        const SizedBox(height: 6),
        Wrap(spacing: 4, runSpacing: 3, children: [
          for (final frame in widget.frames)
            Builder(builder: (context) {
              final selected = _draft.contains(frame);
              final label = selected
                  ? l('إزالة $frame من المفضلة', 'Unfavorite $frame')
                  : l('إضافة $frame إلى المفضلة', 'Favorite $frame');
              return PreviewAction(
                key: ValueKey('preview34-favorite-frame-$frame'),
                label: label,
                visibleLabel: frame,
                icon: selected ? Icons.star : Icons.star_border,
                showLabel: true,
                selected: selected,
                onPressed: full && !selected ? null : () => setState(() {
                  if (selected) {
                    _draft.remove(frame);
                  } else {
                    _draft.add(frame);
                  }
                }),
              );
            }),
        ]),
        const SizedBox(height: 8),
        PreviewAction(
          key: const Key('preview34-save-frame-favorites'),
          label: l('حفظ المفضلة', 'Save favorites'),
          icon: Icons.check,
          showLabel: true,
          onPressed: () => Navigator.pop(context, List<String>.unmodifiable(_draft)),
        ),
      ]),
    );
  }
}
