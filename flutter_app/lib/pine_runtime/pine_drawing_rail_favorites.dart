part of 'pine_viewport_gesture_pane.dart';

typedef _RailTool = ({
  PineWitnessDrawingKind kind,
  String ar,
  String en,
  IconData icon,
});

const _railTools = <_RailTool>[
  (
    kind: PineWitnessDrawingKind.vertical,
    ar: 'خط عمودي',
    en: 'Vertical line',
    icon: Icons.vertical_align_center,
  ),
  (
    kind: PineWitnessDrawingKind.trend,
    ar: 'خط الاتجاه',
    en: 'Trend line',
    icon: Icons.show_chart,
  ),
  (
    kind: PineWitnessDrawingKind.horizontalRay,
    ar: 'شعاع أفقي',
    en: 'Horizontal ray',
    icon: Icons.arrow_right_alt,
  ),
  (
    kind: PineWitnessDrawingKind.horizontal,
    ar: 'خط أفقي',
    en: 'Horizontal line',
    icon: Icons.horizontal_rule,
  ),
  (
    kind: PineWitnessDrawingKind.fibonacci,
    ar: 'تصحيح فيبوناتشي',
    en: 'Fib retracement',
    icon: Icons.stacked_line_chart,
  ),
  (
    kind: PineWitnessDrawingKind.priceRange,
    ar: 'نطاق السعر',
    en: 'Price range',
    icon: Icons.height,
  ),
  (
    kind: PineWitnessDrawingKind.timeRange,
    ar: 'نطاق الوقت',
    en: 'Time range',
    icon: Icons.straighten,
  ),
  (
    kind: PineWitnessDrawingKind.rectangle,
    ar: 'مستطيل',
    en: 'Rectangle',
    icon: Icons.crop_landscape,
  ),
  (
    kind: PineWitnessDrawingKind.trendAngle,
    ar: 'زاوية الاتجاه',
    en: 'Trend angle',
    icon: Icons.change_history,
  ),
  (
    kind: PineWitnessDrawingKind.arrow,
    ar: 'سهم',
    en: 'Arrow',
    icon: Icons.north_east,
  ),
  (
    kind: PineWitnessDrawingKind.ellipse,
    ar: 'شكل بيضاوي',
    en: 'Ellipse',
    icon: Icons.circle_outlined,
  ),
  (
    kind: PineWitnessDrawingKind.priceChannel,
    ar: 'قناة سعرية',
    en: 'Price channel',
    icon: Icons.ssid_chart,
  ),
  (
    kind: PineWitnessDrawingKind.ray,
    ar: 'شعاع مائل',
    en: 'Ray',
    icon: Icons.open_in_full,
  ),
];

final _railToolByKind = Map<PineWitnessDrawingKind, _RailTool>.unmodifiable({
  for (final tool in _railTools) tool.kind: tool,
});
final _railToolByName = Map<String, PineWitnessDrawingKind>.unmodifiable({
  for (final tool in _railTools) tool.kind.name: tool.kind,
});

/// Presentation only: no market coordinates, account IDs, or order state.
abstract final class PineDrawingRailFavorites {
  static const maxTools = 12;
  static const _maxBytes = 512;
  static final defaults = List<PineWitnessDrawingKind>.unmodifiable(
    _railTools.take(8).map((tool) => tool.kind),
  );

  static String encode(List<PineWitnessDrawingKind> favorites) {
    if (favorites.length > maxTools ||
        favorites.toSet().length != favorites.length ||
        !favorites.every(_railToolByKind.containsKey)) {
      throw const FormatException('Invalid drawing rail favorites');
    }
    return jsonEncode({
      'version': 1,
      'favorites': favorites.map((tool) => tool.name).toList(),
    });
  }

  static List<PineWitnessDrawingKind> decode(String raw) {
    if (raw.length > _maxBytes || utf8.encode(raw).length > _maxBytes) {
      throw const FormatException('Drawing rail preferences exceed bound');
    }
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        value.length != 2 ||
        value['version'] is! int ||
        value['version'] != 1 ||
        value['favorites'] is! List) {
      throw const FormatException('Invalid drawing rail preferences');
    }
    final names = value['favorites'] as List;
    if (names.length > maxTools ||
        names.toSet().length != names.length ||
        !names.every(
          (name) => name is String && _railToolByName.containsKey(name),
        )) {
      throw const FormatException('Invalid drawing rail favorites');
    }
    return List.unmodifiable(names.map((name) => _railToolByName[name]!));
  }
}

class PineDrawingRailStore {
  const PineDrawingRailStore();
  static const key = 'tradelab-preview-drawing-rail-favorites-v1';
  static const _storage = FlutterSecureStorage();
  static Future<void>? _pendingWrite;

  Future<String?> read() async {
    // Observe new queued updates too, not just the tail at entry.
    Future<void>? pending;
    while ((pending = _pendingWrite) != null) {
      await pending;
    }
    return _storage.read(key: key);
  }

  Future<void> write(String payload) {
    final previous = _pendingWrite;
    Future<void> save() => _storage.write(key: key, value: payload);
    final result = previous == null ? save() : previous.then((_) => save());
    late final Future<void> barrier;
    void clearIfLatest() {
      if (identical(_pendingWrite, barrier)) _pendingWrite = null;
    }

    // Completed writes must not hold an obsolete callback/scheduler. Errors
    // reach the caller without poisoning later readers or independent saves.
    barrier = result.then<void>((_) => clearIfLatest(),
        onError: (Object _, StackTrace __) => clearIfLatest());
    _pendingWrite = barrier;
    return result;
  }
}

class _RailFavoritesEditor extends StatefulWidget {
  const _RailFavoritesEditor(this.initial);
  final List<PineWitnessDrawingKind> initial;

  @override
  State<_RailFavoritesEditor> createState() => _RailFavoritesEditorState();
}

class _RailFavoritesEditorState extends State<_RailFavoritesEditor> {
  late final _favorites = [...widget.initial];
  void _move(int from, int to) {
    if (from == to || to < 0 || to >= _favorites.length) return;
    setState(() => _favorites.insert(to, _favorites.removeAt(from)));
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final colors = PreviewPalette.of(context);
    final room = _favorites.length < PineDrawingRailFavorites.maxTools;
    final orderedTools = [
      ..._favorites.map((kind) => _railToolByKind[kind]!),
      ..._railTools.where((tool) => !_favorites.contains(tool.kind)),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 6),
          child: Text(
            l('اختر الأدوات ورتّب ظهورها. لا تتغيّر الرسومات الموجودة.',
                'Choose and order shortcuts. Existing drawings stay in place.'),
            style: TextStyle(color: colors.muted, fontSize: 13),
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            key: const Key('drawing-rail-favorites-scroll'),
            primary: false,
            child: Column(children: [
              PreviewRow(
                key: const Key('drawing-rail-favorites-reset'),
                title: l('استخدام الأدوات الافتراضية', 'Use default tools'),
                onTap: () => setState(() {
                  _favorites
                    ..clear()
                    ..addAll(PineDrawingRailFavorites.defaults);
                }),
              ),
              for (final tool in orderedTools)
                Builder(
                  key: ValueKey('drawing-rail-favorites-row-${tool.kind.name}'),
                  builder: (context) {
                    final name = l(tool.ar, tool.en);
                    final index = _favorites.indexOf(tool.kind);
                    final pinned = index >= 0;
                    return SizedBox(
                      height: 48,
                      child: Row(
                        children: [
                          PreviewAction(
                            key: ValueKey(
                                'drawing-rail-favorite-${tool.kind.name}'),
                            label: pinned
                                ? l('إزالة $name من المفضلة', 'Unpin $name')
                                : l('إضافة $name إلى المفضلة', 'Pin $name'),
                            icon: pinned ? Icons.star : Icons.star_border,
                            selected: pinned,
                            onPressed: pinned || room
                                ? () => setState(() {
                                      if (pinned) {
                                        _favorites.removeAt(index);
                                      } else {
                                        _favorites.add(tool.kind);
                                      }
                                    })
                                : null,
                          ),
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: colors.ink, fontSize: 14),
                            ),
                          ),
                          if (pinned) ...[
                            PreviewAction(
                              key:
                                  ValueKey('drawing-rail-up-${tool.kind.name}'),
                              label: l('تقديم $name', 'Move $name up'),
                              icon: Icons.arrow_upward,
                              onPressed: index > 0
                                  ? () => _move(index, index - 1)
                                  : null,
                            ),
                            PreviewAction(
                              key: ValueKey(
                                  'drawing-rail-down-${tool.kind.name}'),
                              label: l('تأخير $name', 'Move $name down'),
                              icon: Icons.arrow_downward,
                              onPressed: index + 1 < _favorites.length
                                  ? () => _move(index, index + 1)
                                  : null,
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
            ]),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.line))),
          child: Row(children: [
            Expanded(
              child: PreviewAction(
                key: const Key('drawing-rail-favorites-cancel'),
                label: l('إلغاء', 'Cancel'),
                onPressed: () => Navigator.of(context).pop(),
                showLabel: true,
              ),
            ),
            Expanded(
              child: PreviewAction(
                key: const Key('drawing-rail-favorites-apply'),
                label: l('تطبيق وحفظ', 'Apply and save'),
                icon: Icons.check,
                showLabel: true,
                onPressed: () => Navigator.of(context)
                    .pop(List<PineWitnessDrawingKind>.unmodifiable(_favorites)),
              ),
            ),
          ]),
        ),
      ],
    );
  }
}
