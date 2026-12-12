import 'package:flutter/material.dart';

import 'pine_replay_playback.dart';

/// Optional isolated workspace control. The embedding preview decides
/// whether/how to present an accepted frame. No production registration.
class PineReplayPlaybackPreview extends StatefulWidget {
  const PineReplayPlaybackPreview({
    super.key,
    required this.binding,
    this.onFrame,
  });

  final PineReplayPlaybackBinding binding;
  final ValueChanged<PineReplayPlaybackFrame?>? onFrame;

  @override
  State<PineReplayPlaybackPreview> createState() =>
      _PineReplayPlaybackPreviewState();
}

class _PineReplayPlaybackPreviewState extends State<PineReplayPlaybackPreview> {
  late final PineReplayPlayback _lane;
  int? _lastTarget;
  PineReplayPlaybackFrame? _presented;

  @override
  void initState() {
    super.initState();
    _lane = PineReplayPlayback(onChanged: _updated);
    _lane.setBinding(widget.binding);
  }

  @override
  void didUpdateWidget(covariant PineReplayPlaybackPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.binding, widget.binding)) {
      _lastTarget = null;
      _lane.setBinding(widget.binding);
    }
  }

  void _updated() {
    if (!mounted) return;
    setState(() {});
    if (!identical(_presented, _lane.frame)) {
      _presented = _lane.frame;
      final delivered = _presented;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(delivered, _lane.frame)) {
          widget.onFrame?.call(delivered);
        }
      });
    }
  }

  void _seek(int cursor) {
    _lastTarget = cursor;
    _lane.seek(cursor);
  }

  @override
  void dispose() {
    _lane.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cursor = _lane.frame?.cursor ?? 0;
    final length = widget.binding.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Replay السببي: $cursor / $length'),
        Slider(
          min: 0,
          max: length.toDouble(),
          value: (_lane.busy && _lastTarget != null ? _lastTarget! : cursor)
              .toDouble(),
          onChanged: (v) => _seek(v.round()),
        ),
        if (_lane.busy) const LinearProgressIndicator(),
        if (_lane.failed)
          const Text('تعذّر استرجاع الموضع. آخر نتيجة مؤكدة لم تتغيّر.'),
        Wrap(
          children: [
            TextButton(
              onPressed: cursor > 0 ? () => _seek(cursor - 1) : null,
              child: const Text('السابق'),
            ),
            TextButton(
              onPressed: cursor < length ? () => _seek(cursor + 1) : null,
              child: const Text('التالي'),
            ),
            TextButton(
              onPressed: _lane.busy ? _lane.cancel : null,
              child: const Text('إلغاء الانتقال'),
            ),
            if (_lane.failed && _lastTarget != null)
              TextButton(
                onPressed: () => _seek(_lastTarget!),
                child: const Text('إعادة المحاولة'),
              ),
          ],
        ),
      ],
    );
  }
}
