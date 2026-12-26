import 'package:flutter/material.dart';

import 'preview34_ui.dart';

/// Only the owning chart can issue commands. No broker or model lives here.
typedef ChartCommand = ({String id, IconData icon, String ar, String en});

class ChartWorkspaceDeck extends StatelessWidget {
  const ChartWorkspaceDeck({super.key, required this.sections});
  final List<(String, String, List<ChartCommand>)> sections;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 20),
      child: LayoutBuilder(builder: (context, bounds) {
        final wide = bounds.maxWidth >= 550;
        final large = MediaQuery.textScalerOf(context).scale(13) > 17;
        final columns = large || bounds.maxWidth < 270 ? 1 : wide ? 3 : 2;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (ar, en, actions) in sections)
            if (actions.isNotEmpty) ...[
              Padding(padding: const EdgeInsets.only(top: 15, bottom: 9),
                child: Text(previewLabel(context, ar, en),
                  style: TextStyle(fontWeight: FontWeight.w700, color: p.muted, fontSize: 12))),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final action in actions)
                  SizedBox(width: (bounds.maxWidth - (columns-1)*8)/columns,
                    child: Material(
                      color: p.layer, shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12), side: BorderSide(color: p.line)),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(key: ValueKey('workspace-${action.id}'),
                        onTap: () => Navigator.pop(context, action.id),
                        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 56),
                          child: Padding(padding: const EdgeInsets.all(11), child: Row(children: [
                            Icon(action.icon, color: Theme.of(context).colorScheme.primary, size: 20),
                            const SizedBox(width: 10),
                            Expanded(child: Text(previewLabel(context,action.ar,action.en),
                              style: TextStyle(color: p.ink,fontSize: 13,fontWeight: FontWeight.w600))),
                          ])))))),
              ]),
            ],
        ]);
      }),
    );
  }
}
