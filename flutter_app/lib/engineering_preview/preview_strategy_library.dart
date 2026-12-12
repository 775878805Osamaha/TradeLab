import 'package:flutter/material.dart';

import 'preview_strategy_intake.dart';

export 'preview_strategy_intake.dart';

/// A preview-only picker. Selecting a row merely requests a user-local file;
/// there is no fetch, auto-run, or publication.
Future<PreviewPrivateStrategy?> choosePreviewPrivateStrategy(
  BuildContext context,
) => showModalBottomSheet<PreviewPrivateStrategy>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheetContext) => PreviewStrategyLibrary(
    onChoose: (strategy) => Navigator.of(sheetContext).pop(strategy),
  ),
);

class PreviewStrategyLibrary extends StatelessWidget {
  const PreviewStrategyLibrary({super.key, required this.onChoose});

  final ValueChanged<PreviewPrivateStrategy> onChoose;

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
    children: [
      Text(
        'الاستراتيجيات والمؤشرات الخاصة',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const Text('اختر الملف من هاتفك. لا يُضمّن أو يُرسل أي مصدر خاص.'),
      for (final strategy in PreviewPrivateStrategy.values)
        ListTile(
          leading: Icon(
            strategy.kind == 'strategy'
                ? Icons.show_chart
                : Icons.insights_outlined,
          ),
          title: Text(strategy.label),
          subtitle: Text(strategy.limitation),
          trailing: const Icon(
            Icons.folder_open_outlined,
            semanticLabel: 'اختيار ملف محلي',
          ),
          onTap: () => onChoose(strategy),
        ),
    ],
  );
}
