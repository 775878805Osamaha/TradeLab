part of 'pine_viewport_gesture_pane.dart';

enum _DrawingObjectAction {
  select, locate, visibility, positionLock, duplicate, delete, front, back,
  forward, backward, rename
}

Future<String?> _editObjectName(BuildContext context, String initial,
    {bool group = false}) {
  String l(String ar, String en) => previewLabel(context, ar, en);
  final title = group ? l('مجموعة الرسومات', 'Drawing group')
      : l('تسمية الرسم', 'Rename drawing');
  var name = initial;
  return showPreviewPanel<String>(
    context,
    title,
    StatefulBuilder(builder: (panel, change) {
      final valid = PineWitnessTrend.validName(name);
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextFormField(
            key: const Key('drawing-name-field'),
            initialValue: initial,
            enableIMEPersonalizedLearning: false,
            autocorrect: false,
            maxLength: PineWitnessTrend.maxNameLength,
            onChanged: (value) => change(() => name = value.trim()),
            decoration: InputDecoration(
              labelText: group ? l('اسم المجموعة', 'Group name') : l('اسم الرسم', 'Drawing name'),
              errorText: valid ? null : l('أدخل اسمًا قصيرًا في سطر واحد', 'Use a short, single-line name'),
            ),
          ),
          Text(group ? l('اكتب اسم مجموعة موجودة للانضمام إليها، أو امسح الاسم لفك التجميع.',
              'Use an existing name to join that group. Clear the field to ungroup.')
              : l('امسح الاسم لاستعادة الاسم الافتراضي.', 'Clear the field to restore the default name.')),
          PreviewAction(
            key: const Key('drawing-name-apply'),
            label: l('تطبيق', 'Apply'),
            showLabel: true,
            onPressed: !valid ? null : () {
              if (ModalRoute.of(panel)?.isCurrent == true) Navigator.pop(panel, name);
            },
          ),
        ]),
      );
    }),
    fitContent: true,
    waitForDismissal: true,
  );
}

String _drawingSearchText(BuildContext context, PineWitnessTrend drawing) =>
    '${_drawingObjectLabel(context, drawing.kind)} ${drawing.objectName} '
    '${drawing.groupName} ${drawing.note}';

String _drawingObjectLabel(BuildContext context, PineWitnessDrawingKind kind) {
  String l(String ar, String en) => previewLabel(context, ar, en);
  return switch (kind) {
    PineWitnessDrawingKind.trend => l('خط الاتجاه', 'Trend line'),
    PineWitnessDrawingKind.horizontal => l('خط أفقي', 'Horizontal line'),
    PineWitnessDrawingKind.vertical => l('خط عمودي', 'Vertical line'),
    PineWitnessDrawingKind.horizontalRay => l('شعاع أفقي', 'Horizontal ray'),
    PineWitnessDrawingKind.ray => l('شعاع', 'Ray'),
    PineWitnessDrawingKind.arrow => l('سهم', 'Arrow'),
    PineWitnessDrawingKind.trendAngle => l('زاوية الاتجاه', 'Trend angle'),
    PineWitnessDrawingKind.extendedLine => l('خط ممتد', 'Extended line'),
    PineWitnessDrawingKind.crossLine => l('خط متقاطع', 'Cross line'),
    PineWitnessDrawingKind.rotatedRectangle => l('مستطيل مائل', 'Rotated rectangle'),
    PineWitnessDrawingKind.priceNote => l('ملاحظة سعرية', 'Price note'),
    PineWitnessDrawingKind.curve => l('منحنى', 'Curve'),
    PineWitnessDrawingKind.doubleCurve => l('منحنى مزدوج', 'Double curve'),
    PineWitnessDrawingKind.path => l('مسار بأسهم', 'Path'),
    PineWitnessDrawingKind.polyline => l('خط متعدد النقاط', 'Polyline'),
    PineWitnessDrawingKind.priceLabel => l('ملصق السعر', 'Price label'),
    PineWitnessDrawingKind.pin => l('دبوس ملاحظة', 'Pin'),
    PineWitnessDrawingKind.fibSpeedFan => l('مروحة مقاومة فيبوناتشي', 'Fib speed resistance fan'),
    PineWitnessDrawingKind.fibSpeedArcs => l('أقواس مقاومة فيبوناتشي', 'Fib speed resistance arcs'),
    PineWitnessDrawingKind.positionScenario => l('سيناريو سعري يدوي', 'Position scenario'),
    PineWitnessDrawingKind.elliottImpulse => l('موجة إليوت الدافعة', 'Elliott impulse wave'),
    PineWitnessDrawingKind.elliottCorrection => l('موجة إليوت التصحيحية', 'Elliott correction wave'),
    PineWitnessDrawingKind.elliottTriangle => l('مثلث موجات إليوت', 'Elliott triangle wave'),
    PineWitnessDrawingKind.elliottDoubleCombo => l('تركيب إليوت المزدوج', 'Elliott double combo'),
    PineWitnessDrawingKind.elliottTripleCombo => l('تركيب إليوت الثلاثي', 'Elliott triple combo'),
    PineWitnessDrawingKind.brush => l('فرشاة حرة', 'Brush'),
    PineWitnessDrawingKind.highlighter => l('قلم تظليل', 'Highlighter'),
    PineWitnessDrawingKind.anchoredText => l('نص ثابت على الشاشة', 'Anchored text'),
    PineWitnessDrawingKind.chartText => l('نص على الشارت', 'Chart text'),
    PineWitnessDrawingKind.signpost => l('لافتة عمودية', 'Signpost'),
    PineWitnessDrawingKind.callout => l('شرح بإشارة', 'Callout'),
    PineWitnessDrawingKind.circle => l('دائرة', 'Circle'),
    PineWitnessDrawingKind.rectangle => l('مستطيل', 'Rectangle'),
    PineWitnessDrawingKind.ellipse => l('شكل بيضاوي', 'Ellipse'),
    PineWitnessDrawingKind.triangle => l('مثلث', 'Triangle'),
    PineWitnessDrawingKind.abcd => l('نموذج ABCD', 'ABCD pattern'),
    PineWitnessDrawingKind.xabcd => l('نموذج XABCD', 'XABCD pattern'),
    PineWitnessDrawingKind.cypher => l('نموذج سايفر', 'Cypher pattern'),
    PineWitnessDrawingKind.gannBox => l('صندوق غان', 'Gann box'),
    PineWitnessDrawingKind.gannFan => l('مروحة غان', 'Gann fan'),
    PineWitnessDrawingKind.fibTimeZone => l('مناطق فيبوناتشي الزمنية', 'Fib time zone'),
    PineWitnessDrawingKind.trendFibTime => l('فيبوناتشي زمني للاتجاه', 'Trend-based Fib time'),
    PineWitnessDrawingKind.fibExtension =>
      l('امتداد فيبوناتشي', 'Trend-based Fib extension'),
    PineWitnessDrawingKind.fibonacci =>
      l('تصحيح فيبوناتشي', 'Fibonacci retracement'),
    PineWitnessDrawingKind.measure =>
      l('قياس السعر والوقت', 'Measure price and time'),
    PineWitnessDrawingKind.priceRange => l('نطاق السعر', 'Price range'),
    PineWitnessDrawingKind.timeRange => l('نطاق الوقت', 'Time range'),
    PineWitnessDrawingKind.disjointChannel => l('قناة متوازية مزاحة', 'Disjoint channel'),
    PineWitnessDrawingKind.flatChannel => l('قناة بحدّ أفقي', 'Flat top/bottom'),
    PineWitnessDrawingKind.priceChannel =>
      l('قناة سعرية متوازية', 'Price parallel channel'),
    PineWitnessDrawingKind.longPosition =>
      l('رسم مركز شراء', 'Long position drawing'),
    PineWitnessDrawingKind.shortPosition =>
      l('رسم مركز بيع', 'Short position drawing'),
    PineWitnessDrawingKind.anchoredVwap =>
      l('متوسط مرجّح بالحجم من نقطة', 'Anchored VWAP'),
    PineWitnessDrawingKind.regression =>
      l('اتجاه الانحدار', 'Regression trend'),
    PineWitnessDrawingKind.channel => l('قناة متوازية', 'Parallel channel'),
  };
}

/// This surface uses only a live list of already-revealed objects. Closing or
/// invalidating the chart scope retires any sheet callbacks.
final class _PineDrawingObjects extends StatefulWidget {
  const _PineDrawingObjects({
    required this.revision,
    required this.items,
    required this.canSelect,
    required this.canLocate,
    required this.canDuplicate,
    required this.canMoveLayer,
    required this.apply,
    required this.groupHidden,
    required this.dataStatus,
    required this.openBatch,
  });

  final Listenable revision;
  final List<PineWitnessTrend> Function() items;
  final bool Function(PineWitnessTrend) canSelect, canLocate;
  final bool Function(PineWitnessTrend, bool toFront) canMoveLayer;
  final Future<bool> Function(PineWitnessTrend, _DrawingObjectAction) apply;
  final bool Function() groupHidden, canDuplicate;
  final VoidCallback openBatch;
  final String? Function(BuildContext, PineWitnessTrend) dataStatus;

  @override
  State<_PineDrawingObjects> createState() => _PineDrawingObjectsState();
}

enum _DrawingObjectFilter { all, shown, hidden, locked }

final class _PineDrawingObjectsState extends State<_PineDrawingObjects> {
  final _search = TextEditingController();
  bool _byName = false;
  var _filter = _DrawingObjectFilter.all;
  static final _space = RegExp(r'\s+');
  static final _marks = RegExp(r'[ؐ-ؚـً-ٰٟ]');
  static final _alef = RegExp(r'[أإآٱ]');

  static String _normalize(String text) => text.toLowerCase()
      .replaceAll(_marks, '').replaceAll(_alef, 'ا').replaceAll('ى', 'ي').trim();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.revision,
        builder: (context, _) {
          String l(String ar, String en) => previewLabel(context, ar, en);
          final p = PreviewPalette.of(context);
          final drawings = widget.items();
          final query = _normalize(_search.text);
          final terms = query.isEmpty ? const <String>[] : query.split(_space);
          bool matchesSearch(PineWitnessTrend drawing) {
            if (terms.isEmpty) return true;
            final text = _normalize(_drawingSearchText(context, drawing));
            return terms.every((term) => text.contains(term));
          }
          bool matchesStatus(PineWitnessTrend drawing) => switch (_filter) {
                _DrawingObjectFilter.all => true,
                _DrawingObjectFilter.shown => !drawing.hidden,
                _DrawingObjectFilter.hidden => drawing.hidden,
                _DrawingObjectFilter.locked => drawing.positionLocked,
              };
          String filterLabel(_DrawingObjectFilter filter) => switch (filter) {
                _DrawingObjectFilter.all => l('الكل', 'All'),
                _DrawingObjectFilter.shown => l('الظاهرة', 'Visible'),
                _DrawingObjectFilter.hidden => l('المخفية', 'Hidden only'),
                _DrawingObjectFilter.locked => l('المقفلة', 'Locked'),
              };
          final filtering = terms.isNotEmpty || _filter != _DrawingObjectFilter.all;
          final matches = [
            for (final (index, drawing) in drawings.indexed)
              if (matchesSearch(drawing) && matchesStatus(drawing)) (index, drawing),
          ];
          // Sorting the panel must not change drawing or hit-test order.
          if (_byName) {
            String title(PineWitnessTrend d) => _normalize(d.objectName.isEmpty
                ? _drawingObjectLabel(context, d.kind) : d.objectName);
            matches.sort((a, b) {
              final compared = title(a.$2).compareTo(title(b.$2));
              return compared != 0 ? compared : a.$1.compareTo(b.$1);
            });
          }
          return Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 14, 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (drawings.isNotEmpty) TextField(
                    key: const Key('drawing-object-search'),
                    controller: _search,
                    maxLength: 100,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => FocusScope.of(context).unfocus(),
                    decoration: InputDecoration(
                      counterText: '',
                      labelText: l('اسم أو مجموعة أو ملاحظة', 'Name, group or note'),
                      prefixIcon: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: PreviewGlyph(Icons.search,
                            color: PreviewPalette.of(context).muted),
                      ),
                      suffixIcon: _search.text.isEmpty ? null : IconButton(
                        key: const Key('drawing-object-clear-search'),
                        tooltip: l('مسح البحث', 'Clear search'),
                        icon: PreviewGlyph(Icons.close,
                            color: PreviewPalette.of(context).muted),
                        onPressed: () {
                          _search.clear();
                          FocusScope.of(context).unfocus();
                          setState(() {});
                        },
                      ),
                    ),
                  ),
                  if (drawings.isNotEmpty) ...[
                    Wrap(
                      spacing: 4,
                      children: [
                        for (final filter in _DrawingObjectFilter.values)
                          PreviewAction(
                            key: ValueKey('drawing-object-filter-${filter.name}'),
                            label: filterLabel(filter),
                            showLabel: true,
                            selected: _filter == filter,
                            onPressed: () {
                              FocusScope.of(context).unfocus();
                              setState(() => _filter = filter);
                            },
                          ),
                        if (drawings.length > 1)
                          PreviewAction(
                            key: const Key('drawing-object-sort-name'),
                            label: l('ترتيب أبجدي', 'Sort by name'),
                            showLabel: true,
                            selected: _byName,
                            onPressed: () => setState(() => _byName = !_byName),
                          ),
                      ],
                    ),
                    if (filtering)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          l('${matches.length} من ${drawings.length} رسومات',
                              '${matches.length} of ${drawings.length} drawings'),
                          key: const Key('drawing-object-match-count'),
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                      ),
                  ],
                  if (widget.groupHidden())
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                          l('كل الرسومات مخفية من قائمة الأدوات.',
                              'All drawings are hidden from Drawing tools.'),
                          style: TextStyle(color: p.muted)),
                    ),
                  if (drawings.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(l('لا توجد رسومات للشموع المعروضة',
                          'No drawings on revealed candles')),
                    ),
                  if (drawings.length >= 2 || drawings.any((d) => d.groupName.isNotEmpty))
                    PreviewRow(
                      key: const Key('drawing-object-open-batch'),
                      title: drawings.length == 1
                          ? l('إدارة المجموعة', 'Manage group')
                          : l('تحديد عدة رسومات', 'Select multiple drawings'),
                      subtitle: !filtering
                          ? l('تجميع الرسومات أو تغيير طبقاتها وقفلها وإخفاؤها',
                              'Group, reorder, lock or hide drawings together')
                          : l('يفتح قائمة مستقلة لكل الرسومات المعروضة',
                              'Opens a separate list of all revealed drawings'),
                      onTap: widget.openBatch,
                    ),
                  if (drawings.isNotEmpty && matches.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Semantics(liveRegion: true, child: Text(
                          l('لا توجد رسومات مطابقة', 'No matching drawings'),
                          key: const Key('drawing-object-search-empty'))),
                    ),
                  for (final (index, drawing) in matches)
                    _row(context, drawing, index),
                ]),
          );
        },
      );

  Widget _row(BuildContext context, PineWitnessTrend drawing, int index) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final kind = '${_drawingObjectLabel(context, drawing.kind)} ${index + 1}';
    final label = drawing.objectName.isEmpty ? kind : '${drawing.objectName} · $kind';
    final sourceStatus = widget.dataStatus(context, drawing);
    final status = drawing.hidden ? l('مخفي', 'Hidden') : l('ظاهر', 'Shown');
    final selectable = widget.canSelect(drawing);
    final locate = !selectable && widget.canLocate(drawing);
    Widget action(String id, String caption, String role,
            _DrawingObjectAction command,
            {bool enabled = true}) =>
        IntrinsicWidth(
            child: PreviewAction(
          key: ValueKey('drawing-object-$id-$index'),
          label: '$role: $label',
          visibleLabel: caption,
          showLabel: true,
          onPressed: !enabled
              ? null
              : () async {
                  final done = await widget.apply(drawing, command);
                  if (done &&
                      (command == _DrawingObjectAction.select ||
                          command == _DrawingObjectAction.locate) &&
                      context.mounted && ModalRoute.of(context)?.isCurrent == true) {
                    Navigator.pop(context);
                  }
                },
        ));
    return DecoratedBox(
      decoration:
          BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: TextStyle(color: p.ink, fontWeight: FontWeight.w700)),
          if (drawing.groupName.isNotEmpty)
            Text(l('المجموعة ${drawing.groupName}', 'Group ${drawing.groupName}'),
                style: TextStyle(color: p.accent, fontSize: 12)),
          Text(
              drawing.positionLocked
                  ? '$status · ${l('الموضع مقفل', 'Position locked')}'
                  : status,
              style: TextStyle(color: p.muted, fontSize: 12)),
          if (sourceStatus != null)
            Text(sourceStatus, style: TextStyle(color: p.muted, fontSize: 12)),
          if (drawing.note.isNotEmpty)
            Text(drawing.note,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, fontSize: 12)),
          Wrap(spacing: 4, children: [
            if (locate)
              action('locate', l('انتقل', 'Locate'),
                  l('انتقل إلى وقت الرسم', 'Locate drawing on time axis'),
                  _DrawingObjectAction.locate)
            else
              action('select', l('تحديد', 'Select'),
                  l('تحديد الرسم', 'Select on chart'),
                  _DrawingObjectAction.select, enabled: selectable),
            action('rename', l('تسمية', 'Rename'),
                l('تسمية الرسم', 'Rename drawing'), _DrawingObjectAction.rename),
            action(
                'visibility',
                drawing.hidden ? l('إظهار', 'Show') : l('إخفاء', 'Hide'),
                drawing.hidden
                    ? l('إظهار الرسم', 'Show drawing')
                    : l('إخفاء الرسم', 'Hide drawing'),
                _DrawingObjectAction.visibility),
            action('lock',
                drawing.positionLocked ? l('فتح القفل', 'Unlock') : l('قفل', 'Lock'),
                drawing.positionLocked
                    ? l('افتح قفل موضع الرسم', 'Unlock drawing position')
                    : l('اقفل موضع الرسم', 'Lock drawing position'),
                _DrawingObjectAction.positionLock),
            action('front', l('إلى الأمام', 'To front'),
                l('انقل الرسم إلى أعلى الطبقات', 'Bring drawing to front'),
                _DrawingObjectAction.front, enabled: widget.canMoveLayer(drawing, true)),
            action('back', l('إلى الخلف', 'To back'),
                l('انقل الرسم إلى أسفل الطبقات', 'Send drawing to back'),
                _DrawingObjectAction.back, enabled: widget.canMoveLayer(drawing, false)),
            action('forward', l('طبقة للأمام', 'Forward one'),
                l('تقديم الرسم طبقة واحدة', 'Bring drawing forward one layer'),
                _DrawingObjectAction.forward, enabled: widget.canMoveLayer(drawing, true)),
            action('backward', l('طبقة للخلف', 'Back one'),
                l('تأخير الرسم طبقة واحدة', 'Send drawing back one layer'),
                _DrawingObjectAction.backward, enabled: widget.canMoveLayer(drawing, false)),
            action('duplicate', l('نسخ', 'Duplicate'),
                l('نسخ الرسم', 'Duplicate drawing'), _DrawingObjectAction.duplicate,
                enabled: widget.canDuplicate()),
            action('delete', l('حذف', 'Delete'),
                l('حذف الرسم', 'Delete drawing'), _DrawingObjectAction.delete),
          ]),
        ]),
      ),
    );
  }
}


const _drawingObjectLimit = 64;

enum _DrawingBatchProperty {
  visibility,
  position,
  duplicate,
  delete,
  group,
  step,
  stack;

  bool valueOf(PineWitnessTrend drawing) => switch (this) {
    visibility => drawing.hidden,
    position => drawing.positionLocked,
    duplicate || delete || group || step || stack => false,
  };
}

typedef _DrawingBatchChange = ({
  List<PineWitnessTrend> targets,
  _DrawingBatchProperty property,
  bool value,
  String group,
});

final class _DrawingBatchPanel extends StatefulWidget {
  const _DrawingBatchPanel(this.drawings, {required this.copyCapacity});
  final List<PineWitnessTrend> drawings;
  final int copyCapacity;

  @override
  State<_DrawingBatchPanel> createState() => _DrawingBatchPanelState();
}

final class _DrawingBatchPanelState extends State<_DrawingBatchPanel> {
  final _selected = <int>{};

  var _property = _DrawingBatchProperty.visibility;
  var _query = '';

  List<int> _matches(BuildContext context) {
    final terms = _PineDrawingObjectsState._normalize(_query)
        .split(_PineDrawingObjectsState._space);
    return [
      for (final (i, drawing) in widget.drawings.indexed)
        if (terms.every(_PineDrawingObjectsState._normalize(
          _drawingSearchText(context, drawing),
        ).contains))
          i,
    ];
  }


  Future<void> _confirmDelete() async {
    if (_selected.isEmpty || ModalRoute.of(context)?.isCurrent != true) return;
    final count = _selected.length;
    final selection = Set<int>.of(_selected);
    final approved = await showPreviewPanel<bool>(
      context,
      previewLabel(context, 'حذف الرسومات المحددة', 'Delete selected drawings'),
      Builder(builder: (panel) => Column(children: [
        PreviewRow(
          title: previewLabel(panel, 'عدد الرسومات: $count',
              'Drawings selected: $count'),
          subtitle: previewLabel(panel, 'يمكنك استعادتها بخطوة تراجع واحدة.',
              'One Undo restores all selected drawings.'),
        ),
        PreviewRow(
          key: const Key('drawing-batch-confirm-delete'),
          title: previewLabel(panel, 'حذف المحدد', 'Delete selected'),
          onTap: () => Navigator.pop(panel, true),
        ),
        PreviewRow(
          key: const Key('drawing-batch-cancel-delete'),
          title: previewLabel(panel, 'إلغاء', 'Cancel'),
          onTap: () => Navigator.pop(panel, false),
        ),
      ])),
      fitContent: true,
    );
    if (!mounted || approved != true || _selected.length != count ||
        !_selected.containsAll(selection)) return;
    _submit(true, property: _DrawingBatchProperty.delete);
  }

  bool _canMoveStack(bool front) {
    var seen = false;
    for (var i = 0; i < widget.drawings.length; i++) {
      final selected = _selected.contains(i);
      if (selected == front) {
        seen = true;
      } else if (seen) {
        return true;
      }
    }
    return false;
  }

  Future<void> _editGroup() async {
    if (_selected.isEmpty || ModalRoute.of(context)?.isCurrent != true) return;
    final selection = Set<int>.of(_selected);
    final names = {for (final i in selection) widget.drawings[i].groupName};
    final group = await _editObjectName(context,
        names.length == 1 ? names.single : '', group: true);
    if (!mounted || group == null || _selected.length != selection.length ||
        !_selected.containsAll(selection)) return;
    _submit(true, property: _DrawingBatchProperty.group, group: group);
  }

  void _submit(bool value, {_DrawingBatchProperty? property, String group = ''}) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final targets = List<PineWitnessTrend>.unmodifiable([
      for (final (i, drawing) in widget.drawings.indexed)
        if (_selected.contains(i)) drawing,
    ]);
    final operation = property ?? _property;
    final allowed = switch (operation) {
      _DrawingBatchProperty.duplicate =>
          value && targets.isNotEmpty && targets.length <= widget.copyCapacity,
      _DrawingBatchProperty.step || _DrawingBatchProperty.stack => _canMoveStack(value),
      _DrawingBatchProperty.group => PineWitnessTrend.validName(group) &&
          targets.any((d) => d.groupName != group),
      _ => targets.any((d) => operation.valueOf(d) != value),
    };
    if (allowed) {
      Navigator.pop(context, (targets: targets, property: operation, value: value, group: group));
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final visibility = _property == _DrawingBatchProperty.visibility;
    final matches = _matches(context);
    final groups = <String, List<int>>{};
    for (final (index, drawing) in widget.drawings.indexed) {
      if (drawing.groupName.isNotEmpty) {
        (groups[drawing.groupName] ??= <int>[]).add(index);
      }
    }
    final filtering = _query.trim().isNotEmpty;
    final outside = _selected.where((i) => !matches.contains(i)).length;
    bool canChangeTo(bool value) =>
        _selected.any((i) => _property.valueOf(widget.drawings[i]) != value);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(liveRegion: true, child: Text(
          l('المحدد: ${_selected.length}', 'Selected: ${_selected.length}'),
          key: const Key('drawing-batch-count'),
        )),
        TextField(
          key: const Key('drawing-batch-search'),
          maxLength: 100,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            counterText: '',
            labelText: l('اسم أو مجموعة أو ملاحظة', 'Name, group or note'),
          ),
        ),
        if (filtering)
          Semantics(
            liveRegion: true,
            child: Text(l(
              'المطابق: ${matches.length} · محدد خارج البحث: $outside',
              'Matches: ${matches.length} · selected outside filter: $outside',
            ), key: const Key('drawing-batch-search-count')),
          ),
        Wrap(spacing: 4, runSpacing: 4, children: [
          for (final (property, id, ar, en) in [
            (_DrawingBatchProperty.visibility, 'visibility', 'الظهور', 'Visibility'),
            (_DrawingBatchProperty.position, 'position', 'قفل الموضع', 'Position lock'),
          ])
            PreviewAction(
              key: ValueKey('drawing-batch-mode-$id'),
              label: l(ar, en), showLabel: true,
              selected: _property == property,
              onPressed: () => setState(() => _property = property),
            ),
        ]),
        Text(visibility
            ? l('يتغيّر ظهور كل عنصر فقط؛ إعداد إخفاء الكل يبقى كما هو.',
                'Changes individual visibility only; Hide all stays unchanged.')
            : l('يمنع القفل تحريك الرسم ونقاطه، ولا يغيّر ظهوره.',
                'Lock prevents moving the drawing or its anchors, not its visibility.'),
            style: TextStyle(color: p.muted)),
        Wrap(spacing: 4, runSpacing: 4, children: [
          PreviewAction(
            key: const Key('drawing-batch-select-all'),
            label: filtering
                ? l('تحديد المطابق', 'Select matches')
                : l('تحديد الكل', 'Select all'),
            showLabel: true,
            onPressed: matches.every(_selected.contains) ? null
                : () => setState(() => _selected.addAll(matches)),
          ),
          PreviewAction(
            key: const Key('drawing-batch-clear'),
            label: l('إلغاء التحديد', 'Clear selection'), showLabel: true,
            onPressed: _selected.isEmpty ? null : () => setState(_selected.clear),
          ),
        ]),
        if (!filtering && groups.isNotEmpty) ...[
          Text(l('اختر مجموعة لاستبدال التحديد الحالي',
              'Select a group to replace the current selection'),
              style: TextStyle(color: p.muted)),
          for (final (index, entry) in groups.entries.indexed)
            PreviewAction(
              key: ValueKey('drawing-batch-group-$index'),
              label: '${entry.key} · ${entry.value.length}',
              showLabel: true,
              selected: _selected.length == entry.value.length &&
                  _selected.containsAll(entry.value),
              onPressed: () => setState(() {
                _selected..clear()..addAll(entry.value);
              }),
            ),
        ],
        for (final i in matches)
          Builder(builder: (context) {
            final drawing = widget.drawings[i];
            final label = '${drawing.objectName.isEmpty
                ? _drawingObjectLabel(context, drawing.kind) : drawing.objectName} ${i + 1}';
            final shown = drawing.hidden ? l('مخفي', 'Hidden') : l('ظاهر', 'Shown');
            final locked = drawing.positionLocked ? l('مقفل', 'Locked') : l('غير مقفل', 'Unlocked');
            final checked = _selected.contains(i);
            return PreviewAction(
              key: ValueKey('drawing-batch-item-$i'),
              label: '$label · $shown · $locked',
              visibleLabel: visibility ? '$label · $shown' : '$label · $locked',
              icon: checked ? Icons.check : Icons.circle_outlined,
              showLabel: true,
              selected: checked,
              onPressed: () => setState(() {
                if (checked) {
                  _selected.remove(i);
                } else {
                  _selected.add(i);
                }
              }),
            );
          }),
        const SizedBox(height: 6),
        Wrap(spacing: 4, runSpacing: 4, children: [
          PreviewAction(
            key: const Key('drawing-batch-set-group'),
            label: l('تعديل المجموعة', 'Set group'),
            showLabel: true,
            onPressed: _selected.isEmpty ? null : _editGroup,
          ),
          PreviewAction(
            key: Key(visibility ? 'drawing-batch-hide' : 'drawing-batch-lock'),
            label: visibility ? l('إخفاء المحدد', 'Hide selected')
                : l('قفل موضع المحدد', 'Lock selected positions'),
            icon: visibility ? Icons.visibility_off_outlined : null,
            showLabel: true,
            onPressed: canChangeTo(true) ? () => _submit(true) : null,
          ),
          PreviewAction(
            key: Key(visibility ? 'drawing-batch-show' : 'drawing-batch-unlock'),
            label: visibility ? l('إظهار المحدد', 'Show selected')
                : l('فك قفل موضع المحدد', 'Unlock selected positions'),
            icon: visibility ? Icons.visibility_outlined : null,
            showLabel: true,
            onPressed: canChangeTo(false) ? () => _submit(false) : null,
          ),
          PreviewAction(
            key: const Key('drawing-batch-delete'),
            label: l('حذف المحدد', 'Delete selected'),
            icon: Icons.delete_outline,
            showLabel: true,
            onPressed: _selected.isEmpty ? null : _confirmDelete,
          ),
          PreviewAction(
            key: const Key('drawing-batch-duplicate'),
            label: l('نسخ المحدد', 'Duplicate selected'),
            icon: Icons.copy_outlined,
            showLabel: true,
            onPressed: _selected.isNotEmpty &&
                    _selected.length <= widget.copyCapacity
                ? () => _submit(true, property: _DrawingBatchProperty.duplicate)
                : null,
          ),
        ]),
        Wrap(spacing: 4, runSpacing: 4, children: [
          PreviewAction(
            key: const Key('drawing-batch-to-front'),
            label: l('نقل المحدد إلى الأمام', 'Bring selected to front'),
            showLabel: true,
            onPressed: _canMoveStack(true)
                ? () => _submit(true, property: _DrawingBatchProperty.stack)
                : null,
          ),
          PreviewAction(
            key: const Key('drawing-batch-to-back'),
            label: l('نقل المحدد إلى الخلف', 'Send selected to back'),
            showLabel: true,
            onPressed: _canMoveStack(false)
                ? () => _submit(false, property: _DrawingBatchProperty.stack)
                : null,
          ),
          for (final front in [true, false])
            PreviewAction(
              key: Key(front ? 'drawing-batch-forward' : 'drawing-batch-backward'),
              label: front ? l('طبقة للأمام', 'Forward one layer')
                  : l('طبقة للخلف', 'Back one layer'),
              showLabel: true,
              onPressed: _canMoveStack(front)
                  ? () => _submit(front, property: _DrawingBatchProperty.step)
                  : null,
            ),
        ]),
        if (_selected.length > widget.copyCapacity)
          Text(l('لا تكفي المساحة لنسخ كل الرسومات المحددة.',
                 'Not enough room to duplicate the whole selection.'),
            key: const Key('drawing-batch-copy-capacity'),
            style: TextStyle(color: p.muted)),
      ]),
    );
  }
}
