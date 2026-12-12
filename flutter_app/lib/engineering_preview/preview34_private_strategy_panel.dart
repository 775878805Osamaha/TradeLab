import 'package:flutter/material.dart';

import 'preview34_ui.dart';
import 'preview_strategy_intake.dart';

/// The chosen document is opened locally. Row names do not attest provenance
/// or compatibility and must not be presented as installed strategies.
Future<PreviewPrivateStrategy?> choosePreview34PrivateStrategy(
  BuildContext context,
) =>
    showPreviewPanel<PreviewPrivateStrategy>(
      context,
      previewLabel(context, 'مكتبة الملفات الخاصة', 'Private script library'),
      const Preview34PrivateStrategyPanel(),
    );

class Preview34PrivateStrategyPanel extends StatelessWidget {
  const Preview34PrivateStrategyPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    String note(PreviewPrivateStrategy item) => switch (item) {
          PreviewPrivateStrategy.ahv10 => l(
              'بعض جلسات الذهب المختصرة تحتاج مسارًا تاريخيًا مؤهلًا.',
              'Shortened gold sessions need a qualified historical path.',
            ),
          PreviewPrivateStrategy.fractal => l(
              'مرجع العرض التاريخي ليس Replay سببيًا. الشموع المستقبلية محظورة.',
              'Historical display is not causal Replay. Future candles stay blocked.',
            ),
          PreviewPrivateStrategy.forever => l(
              'المرجع الكامل يتجاوز حدود المصدر والحالة الحالية.',
              'The full reference exceeds current source and state limits.',
            ),
        };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 8),
          child: Text(
            l(
              'اختر ملفًا من هاتفك لتشغيل معاينة محلية. لا يثبت الاسم أو قبول الملف المطابقة مع المرجع.',
              'Choose a file for a local preview. The name and file acceptance do not prove reference parity.',
            ),
            style: TextStyle(color: p.muted, fontSize: 13, height: 1.3),
          ),
        ),
        for (final item in PreviewPrivateStrategy.values)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.line)),
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.label,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(color: p.ink, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(note(item),
                      style: TextStyle(color: p.muted, fontSize: 12)),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: PreviewAction(
                      key: ValueKey('preview34-open-local-${item.fixtureId}'),
                      label: l(
                        'اختر ملف ${item.label}',
                        'Choose ${item.label} file',
                      ),
                      visibleLabel: l('اختيار ملف محلي', 'Choose local file'),
                      icon: Icons.folder_open_outlined,
                      showLabel: true,
                      onPressed: () => Navigator.pop(context, item),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
