import 'package:flutter/material.dart';

import '../pine_runtime/pine_workspace.dart';
import 'ep40_indicator_templates.dart';
import 'preview34_indicator_controls.dart';
import 'preview34_indicator_library.dart';
import 'preview34_ui.dart';

typedef Preview34IndicatorChanges = ({
  PineWorkspaceSnapshot workspace,
  Preview34StudyHeight height,
});

/// Edits are held in this sheet until Apply. Back/dismiss never mutates the
/// workspace, including deleting an indicator with locally edited source.
class Preview34ActiveIndicators extends StatefulWidget {
  const Preview34ActiveIndicators({
    super.key,
    required this.workspace,
    required this.height,
    this.pinnedActions = false,
  });

  final PineWorkspaceSnapshot workspace;
  final Preview34StudyHeight height;
  final bool pinnedActions;

  @override
  State<Preview34ActiveIndicators> createState() =>
      _Preview34ActiveIndicatorsState();
}

class _Preview34ActiveIndicatorsState extends State<Preview34ActiveIndicators> {
  late PineWorkspaceSnapshot _draft = widget.workspace;
  late Preview34StudyHeight _height = widget.height;
  bool get _changed =>
      !identical(_draft, widget.workspace) || _height != widget.height;

  String _l(String arabic, String english) =>
      previewLabel(context, arabic, english);

  Widget _title(String label) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 4),
        child: Text(
          label,
          style: TextStyle(
            color: PreviewPalette.of(context).ink,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final indicators = preview34IndicatorsIn(_draft);
    final colors = PreviewPalette.of(context);
    final settings = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(_l('ارتفاع لوحة المؤشرات', 'Study panel height')),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            children: [
              for (final height in Preview34StudyHeight.values)
                IntrinsicWidth(
                  child: PreviewAction(
                    key: ValueKey('preview34-study-height-${height.name}'),
                    label: switch (height) {
                      Preview34StudyHeight.compact => _l('مدمج', 'Compact'),
                      Preview34StudyHeight.balanced => _l('متوسط', 'Medium'),
                      Preview34StudyHeight.expanded => _l('موسع', 'Expanded'),
                    },
                    showLabel: true,
                    selected: height == _height,
                    onPressed: () => setState(() => _height = height),
                  ),
                ),
            ],
          ),
        ),
        Row(children: [
          Expanded(child: _title(_l('المؤشرات على الشارت', 'Indicators on chart'))),
          IconButton(
            key: const Key('ep40-indicator-templates'),
            tooltip: _l('قوالب المؤشرات', 'Indicator templates'),
            onPressed: _templates,
            icon: const Icon(Icons.bookmarks_outlined),
          ),
        ]),
        if (indicators.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              _l('لم تُضف مؤشرات بعد.', 'No indicators added yet.'),
              style: TextStyle(color: colors.muted),
            ),
          ),
        for (var i = 0; i < indicators.length; i++)
          _indicator(indicators[i], i, indicators.length),
      ],
    );
    final actions = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 16),
      child: Wrap(
        alignment: WrapAlignment.end,
        children: [
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('preview34-cancel-indicator-changes'),
            label: _l('إلغاء', 'Cancel'),
            showLabel: true,
            onPressed: () => Navigator.pop(context),
          )),
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('preview34-apply-indicator-changes'),
            label: _l('تطبيق', 'Apply'),
            showLabel: true,
            selected: _changed,
            onPressed: _changed
                ? () => Navigator.pop<Preview34IndicatorChanges>(context, (
                      workspace: _draft,
                      height: _height,
                    ))
                : null,
          )),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.pinnedActions)
          Flexible(
              child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: settings,
          ))
        else
          settings,
        if (widget.pinnedActions) Divider(height: 1, color: colors.line),
        actions,
      ],
    );
  }

  bool _editing = false;

  Future<void> _templates() async {
    if (_editing) return;
    final before = _draft;
    final height = _height;
    _editing = true;
    try {
      final result = await Navigator.of(context).push<Ep40IndicatorTemplate>(
        MaterialPageRoute(builder: (_) => Ep40IndicatorTemplates(
          draft: before, height: height,
        )),
      );
      if (!mounted || result == null || !identical(_draft, before) ||
          _height != height || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final next = result.apply(before);
      if (next != null) {
        setState(() {
          _draft = next;
          _height = result.height;
        });
      }
    } finally {
      _editing = false;
    }
  }

  Future<void> _edit(
    Preview34Indicator definition,
    PineWorkspaceScript script,
  ) async {
    if (_editing) return;
    final before = _draft;
    _editing = true;
    try {
      final edited = await showPreview34IndicatorSettings(
        context,
        definition,
        existing: script,
        draft: true,
      );
      if (!mounted ||
          edited == null ||
          !identical(_draft, before) ||
          ModalRoute.of(context)?.isCurrent != true) return;
      final unchanged = edited.source == script.source &&
          edited.inputs.length == script.inputs.length &&
          edited.inputs.entries
              .every((entry) => script.inputs[entry.key] == entry.value);
      if (!unchanged) setState(() => _draft = before.upsert(edited));
    } finally {
      _editing = false;
    }
  }

  Widget _indicator(PineWorkspaceScript script, int index, int count) {
    final canEnable = _draft.enabled.length < PineWorkspaceSnapshot.maxEnabled;
    final toggle = script.enabled
        ? Preview34IndicatorAction.hide
        : Preview34IndicatorAction.show;
    Widget action(
      Preview34IndicatorAction operation,
      String label,
      IconData icon,
      bool available,
    ) =>
        SizedBox(
            width: 44,
            child: PreviewAction(
              key: ValueKey(
                  'preview34-indicator-${operation.name}-${script.id}'),
              label: '$label: ${script.title}',
              icon: icon,
              onPressed: available
                  ? () {
                      final next = changePreview34Indicator(
                        _draft,
                        script.id,
                        operation,
                      );
                      setState(() => _draft = next);
                    }
                  : null,
            ));
    final definitions = preview34Indicators.where((item) => item.owns(script));
    final definition = definitions.isEmpty ? null : definitions.first;
    final status = script.enabled
        ? _l('ظاهر', 'Shown')
        : canEnable
            ? _l('مخفي', 'Hidden')
            : _l('مخفي · بلغ الحد الحالي', 'Hidden · at active limit');
    final inputs = [
      if (definition != null)
        for (final spec in definition.inputs)
          '${_l(spec.arabic, spec.name)}: ${script.inputs[spec.name] ?? spec.initial}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PreviewRow(
            title: script.title, subtitle: [status, ...inputs].join(' · ')),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
          child: Wrap(children: [
            if (definition != null && definition.inputs.isNotEmpty)
              SizedBox(
                  width: 44,
                  child: PreviewAction(
                    key: ValueKey('preview34-indicator-settings-${script.id}'),
                    label: '${_l('الإعدادات', 'Settings')}: ${script.title}',
                    icon: Icons.tune,
                    onPressed: () => _edit(definition, script),
                  )),
            action(
              toggle,
              script.enabled ? _l('إخفاء', 'Hide') : _l('إظهار', 'Show'),
              script.enabled
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              script.enabled || canEnable,
            ),
            action(
              Preview34IndicatorAction.earlier,
              _l('تقديم', 'Move earlier'),
              Icons.arrow_upward,
              index > 0,
            ),
            action(
              Preview34IndicatorAction.later,
              _l('تأخير', 'Move later'),
              Icons.arrow_downward,
              index + 1 < count,
            ),
            action(
              Preview34IndicatorAction.delete,
              _l('حذف عند التطبيق', 'Remove on apply'),
              Icons.delete_outline,
              true,
            ),
          ]),
        ),
      ],
    );
  }
}
