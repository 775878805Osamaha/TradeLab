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
  (
    kind: PineWitnessDrawingKind.extendedLine,
    ar: 'خط ممتد',
    en: 'Extended line',
    icon: Icons.open_in_full,
  ),
  (
    kind: PineWitnessDrawingKind.crossLine,
    ar: 'خط متقاطع',
    en: 'Cross line',
    icon: Icons.add,
  ),
  (
    kind: PineWitnessDrawingKind.fibExtension,
    ar: 'امتداد فيبوناتشي',
    en: 'Fib extension',
    icon: Icons.stacked_line_chart,
  ),
  (
    kind: PineWitnessDrawingKind.fibTimeZone,
    ar: 'مناطق فيبوناتشي الزمنية',
    en: 'Fib time zone',
    icon: Icons.timeline,
  ),
  (
    kind: PineWitnessDrawingKind.fibSpeedFan,
    ar: 'مروحة مقاومة فيبوناتشي',
    en: 'Fib speed resistance fan',
    icon: Icons.stacked_line_chart,
  ),
  (
    kind: PineWitnessDrawingKind.fibSpeedArcs,
    ar: 'أقواس مقاومة فيبوناتشي',
    en: 'Fib speed resistance arcs',
    icon: Icons.stacked_line_chart,
  ),
  (
    kind: PineWitnessDrawingKind.gannBox,
    ar: 'صندوق غان',
    en: 'Gann box',
    icon: Icons.grid_on,
  ),
  (
    kind: PineWitnessDrawingKind.gannFan,
    ar: 'مروحة غان',
    en: 'Gann fan',
    icon: Icons.stacked_line_chart,
  ),
  (
    kind: PineWitnessDrawingKind.channel,
    ar: 'قناة متوازية',
    en: 'Parallel channel',
    icon: Icons.ssid_chart,
  ),
  (
    kind: PineWitnessDrawingKind.flatChannel,
    ar: 'قناة بحد أفقي',
    en: 'Flat top/bottom channel',
    icon: Icons.ssid_chart,
  ),
  (
    kind: PineWitnessDrawingKind.disjointChannel,
    ar: 'قناة مزاحة',
    en: 'Disjoint channel',
    icon: Icons.ssid_chart,
  ),
];

final _railToolByKind = Map<PineWitnessDrawingKind, _RailTool>.unmodifiable({
  for (final tool in _railTools) tool.kind: tool,
});
final _railToolByName = Map<String, PineWitnessDrawingKind>.unmodifiable({
  for (final tool in _railTools) tool.kind.name: tool.kind,
});

enum _RailGroup {
  all('الكل', 'All'),
  pinned('مثبتة', 'Pinned'),
  lines('الخطوط والقنوات', 'Lines and channels'),
  fibGann('فيبوناتشي وغان', 'Fibonacci and Gann'),
  shapes('الأشكال', 'Shapes'),
  measurements('القياس', 'Measurements');

  const _RailGroup(this.ar, this.en);
  final String ar, en;

  bool includes(_RailTool tool, {required bool pinned}) => switch (this) {
    all => true,
    _RailGroup.pinned => pinned,
    fibGann => switch (tool.kind) {
      PineWitnessDrawingKind.fibonacci ||
      PineWitnessDrawingKind.fibExtension ||
      PineWitnessDrawingKind.fibTimeZone ||
      PineWitnessDrawingKind.fibSpeedFan ||
      PineWitnessDrawingKind.fibSpeedArcs ||
      PineWitnessDrawingKind.gannBox ||
      PineWitnessDrawingKind.gannFan => true,
      _ => false,
    },
    shapes =>
      tool.kind == PineWitnessDrawingKind.rectangle ||
          tool.kind == PineWitnessDrawingKind.ellipse,
    measurements =>
      tool.kind == PineWitnessDrawingKind.priceRange ||
          tool.kind == PineWitnessDrawingKind.timeRange,
    lines =>
      !fibGann.includes(tool, pinned: pinned) &&
          !shapes.includes(tool, pinned: pinned) &&
          !measurements.includes(tool, pinned: pinned),
  };
}

String _railSearchKey(String value) => value
    .toLowerCase()
    .trim()
    .replaceAll(RegExp(r'[\u064b-\u065f\u0640]'), '')
    .replaceAll(RegExp('[أإآٱ]'), 'ا')
    .replaceAll('ى', 'ي')
    .replaceAll(RegExp(r'\s+'), ' ');

const _railPreviewKinds = <PineWitnessDrawingKind, DrawingCatalogKind>{
  PineWitnessDrawingKind.vertical: DrawingCatalogKind.verticalLine,
  PineWitnessDrawingKind.trend: DrawingCatalogKind.trendLine,
  PineWitnessDrawingKind.horizontalRay: DrawingCatalogKind.horizontalRay,
  PineWitnessDrawingKind.horizontal: DrawingCatalogKind.horizontal,
  PineWitnessDrawingKind.fibonacci: DrawingCatalogKind.fibonacciRetracement,
  PineWitnessDrawingKind.rectangle: DrawingCatalogKind.priceRectangle,
  PineWitnessDrawingKind.trendAngle: DrawingCatalogKind.trendAngle,
  PineWitnessDrawingKind.ellipse: DrawingCatalogKind.ellipse,
  PineWitnessDrawingKind.priceChannel: DrawingCatalogKind.parallelChannel,
  PineWitnessDrawingKind.ray: DrawingCatalogKind.ray,
  PineWitnessDrawingKind.extendedLine: DrawingCatalogKind.extendedLine,
  PineWitnessDrawingKind.crossLine: DrawingCatalogKind.crossLine,
  PineWitnessDrawingKind.fibExtension: DrawingCatalogKind.fibonacciExtension,
  PineWitnessDrawingKind.fibTimeZone: DrawingCatalogKind.fibonacciTimeZone,
  PineWitnessDrawingKind.fibSpeedFan: DrawingCatalogKind.resistanceFan,
  PineWitnessDrawingKind.fibSpeedArcs: DrawingCatalogKind.resistanceArcs,
  PineWitnessDrawingKind.gannBox: DrawingCatalogKind.gannBox,
  PineWitnessDrawingKind.gannFan: DrawingCatalogKind.gannFan,
  PineWitnessDrawingKind.channel: DrawingCatalogKind.parallelChannel,
  PineWitnessDrawingKind.flatChannel: DrawingCatalogKind.flatTopBottom,
  PineWitnessDrawingKind.disjointChannel: DrawingCatalogKind.disjointChannel,
};

Widget _railPreview(BuildContext context, _RailTool tool) {
  final colors = PreviewPalette.of(context);
  final kind = _railPreviewKinds[tool.kind];
  return ExcludeSemantics(
    child: kind == null
        ? PreviewGlyph(tool.icon, color: colors.ink, size: 22)
        : CustomPaint(
            size: const Size.square(28),
            painter: DrawingToolGlyphPainter(
              kind,
              ink: colors.ink,
              anchorFill: colors.surface,
            ),
          ),
  );
}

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
    Future<void> save() async {
      PineDrawingRailFavorites.decode(payload);
      final previousValue = await _storage.read(key: key);
      if (previousValue != null) PineDrawingRailFavorites.decode(previousValue);
      if (previousValue != payload) await _storage.write(key: key, value: payload);
    }
    final result = previous == null ? save() : previous.then((_) => save());
    late final Future<void> barrier;
    void clearIfLatest() {
      if (identical(_pendingWrite, barrier)) _pendingWrite = null;
    }

    // Completed writes must not hold an obsolete callback/scheduler. Errors
    // reach the caller without poisoning later readers or independent saves.
    barrier = result.then<void>(
      (_) => clearIfLatest(),
      onError: (Object _, StackTrace __) => clearIfLatest(),
    );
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
  _RailGroup _group = _RailGroup.all;
  String _query = '';
  void _move(int from, int to) {
    if (from == to || to < 0 || to >= _favorites.length) return;
    setState(() => _favorites.insert(to, _favorites.removeAt(from)));
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final colors = PreviewPalette.of(context);
    final room = _favorites.length < PineDrawingRailFavorites.maxTools;
    final orderedTools =
        [
          ..._favorites.map((kind) => _railToolByKind[kind]!),
          ..._railTools.where((tool) => !_favorites.contains(tool.kind)),
        ].where(
          (tool) =>
              _group.includes(tool, pinned: _favorites.contains(tool.kind)) &&
              (_query.isEmpty ||
                  _railSearchKey(tool.ar).contains(_query) ||
                  _railSearchKey(tool.en).contains(_query)),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 14, 2),
          child: TextField(
            key: const Key('drawing-rail-favorites-search'),
            onChanged: (value) =>
                setState(() => _query = _railSearchKey(value)),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 18),
              labelText: l('ابحث عن أداة رسم', 'Find a drawing tool'),
            ),
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            key: const Key('drawing-rail-favorites-categories'),
            primary: false,
            scrollDirection: Axis.horizontal,
            children: [
              for (final group in _RailGroup.values)
                SizedBox(
                  width: group == _RailGroup.all || group == _RailGroup.pinned
                      ? 72
                      : 140,
                  child: PreviewAction(
                    key: ValueKey('drawing-rail-group-${group.name}'),
                    label: l(group.ar, group.en),
                    showLabel: true,
                    selected: group == _group,
                    onPressed: () => setState(() => _group = group),
                  ),
                ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            key: const Key('drawing-rail-favorites-scroll'),
            primary: false,
            child: Column(
              children: [
                PreviewRow(
                  key: const Key('drawing-rail-favorites-reset'),
                  title: l('استخدام الأدوات الافتراضية', 'Use default tools'),
                  onTap: () => setState(() {
                    _favorites
                      ..clear()
                      ..addAll(PineDrawingRailFavorites.defaults);
                  }),
                ),
                if (orderedTools.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      l('لا توجد أدوات مطابقة', 'No matching tools'),
                      style: TextStyle(color: colors.muted),
                    ),
                  ),
                for (final tool in orderedTools)
                  Builder(
                    key: ValueKey(
                      'drawing-rail-favorites-row-${tool.kind.name}',
                    ),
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
                                'drawing-rail-favorite-${tool.kind.name}',
                              ),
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
                            _railPreview(context, tool),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.ink,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            if (pinned) ...[
                              PreviewAction(
                                key: ValueKey(
                                  'drawing-rail-up-${tool.kind.name}',
                                ),
                                label: l('تقديم $name', 'Move $name up'),
                                icon: Icons.arrow_upward,
                                onPressed: index > 0
                                    ? () => _move(index, index - 1)
                                    : null,
                              ),
                              PreviewAction(
                                key: ValueKey(
                                  'drawing-rail-down-${tool.kind.name}',
                                ),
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
              ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(top: BorderSide(color: colors.line)),
          ),
          child: Row(
            children: [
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
                  onPressed: () => Navigator.of(
                    context,
                  ).pop(List<PineWitnessDrawingKind>.unmodifiable(_favorites)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
