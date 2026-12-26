import 'package:flutter/material.dart';
import 'chart_navigation.dart';

class ChartTimeframeSheet extends StatelessWidget {
  const ChartTimeframeSheet({required this.selected, required this.favorites,
    required this.onFavorite, required this.onSelect,
    this.availableFrames = ChartNavigation.frames, super.key});
  final String selected;
  final List<String> favorites;
  final List<String> availableFrames;
  final ValueChanged<String> onFavorite, onSelect;

  @override
  Widget build(BuildContext context) {
    final visibleFavorites = favorites.where(availableFrames.contains).toList();
    final colors = Theme.of(context).colorScheme;
    return SafeArea(child: SingleChildScrollView(child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('الإطار الزمني', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Text('المفضلة', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 6),
          if (visibleFavorites.isEmpty)
            const Text('اضغط النجمة بجوار أي إطار لإضافته.'),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final frame in visibleFavorites)
              ChoiceChip(key: Key('favorite-timeframe-$frame'),
                label: Text(frame, textDirection: TextDirection.ltr),
                selected: selected == frame,
                onSelected: (_) => onSelect(frame)),
          ]),
          const Divider(height: 24),
          for (final frame in availableFrames)
            ListTile(
              key: Key('timeframe-option-$frame'),
              dense: true, visualDensity: VisualDensity.compact,
              contentPadding: EdgeInsets.zero,
              leading: IconButton(
                key: Key('timeframe-star-$frame'),
                tooltip: favorites.contains(frame) ? 'إزالة من المفضلة' : 'إضافة إلى المفضلة',
                onPressed: () => onFavorite(frame),
                icon: Icon(favorites.contains(frame) ? Icons.star : Icons.star_border,
                  color: favorites.contains(frame) ? colors.primary : colors.onSurfaceVariant)),
              title: Text(frame, textDirection: TextDirection.ltr,
                textAlign: TextAlign.right),
              trailing: selected == frame ? Icon(Icons.check, color: colors.primary) : null,
              onTap: () => onSelect(frame),
            ),
        ]),
    )));
  }
}
