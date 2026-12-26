import 'dart:io';
import '../lib/engineering_preview/preview34_replay_playback_range.dart';

void main() {
  var checks = 0;
  for (final step in [1, 60, 300, 3600, 86400]) {
    for (var n = 0; n < 15; n++) {
      final cursor = 1700000000 + n * step;
      for (var i = -2; i < 16; i++) {
        final requested = cursor + step * i;
        final archive = cursor + 10 * step;
        final allowed = i > 0 && i <= 10;
        final stop = preview34PlaybackStop(requestedClose: requested,
            displayedClose: cursor, step: step, sealedThrough: archive);
        if (stop != (allowed ? requested : null)) throw StateError('bad stop');
        var actual = cursor;
        while (true) {
          final next = preview34NextPlaybackClose(displayedClose: actual,
              step: step, sealedThrough: archive, stop: stop);
          if (next == null) break;
          if (next != actual + step || next > (stop ?? archive)) {
            throw StateError('skipped or overshot');
          }
          actual = next;
        }
        if (actual != (stop ?? archive)) throw StateError('early stop');
        checks++;
      }
    }
  }
  if (preview34PlaybackStop(requestedClose: 11, displayedClose: 5,
      step: 5, sealedThrough: 20) != null) throw StateError('off-grid stop');
  if (preview34NextPlaybackClose(displayedClose: 20, step: 5,
      sealedThrough: 40, stop: 15) != null) throw StateError('passed stop');
  stdout.writeln('${checks + 2} playback range cases passed');
}
