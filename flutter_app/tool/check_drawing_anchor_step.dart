import '../lib/chart/drawing_anchor_step.dart';

void main() {
  var checked = 0;
  for (var n = 1; n < 34; n++) {
    for (var a = -1; a <= n; a++) {
      for (var b = -1; b <= n; b++) {
        for (final d in [-1, 0, 1, 2]) {
          final moved = stepDrawingAnchors([a, b, a], n, d);
          final valid = (d == -1 || d == 1) &&
              [a, b].every((x) => x >= 0 && x < n && x + d >= 0 && x + d < n);
          if (valid ? moved?.join(',') != '${a + d},${b + d},${a + d}' : moved != null) {
            throw StateError('Unexpected anchor translation: $n $a $b $d');
          }
          checked++;
        }
      }
    }
  }
  if (stepDrawingAnchors([null, 2], 4, 1) != null ||
      stepDrawingAnchors([], 4, 1) != null) throw StateError('Unwitnessed anchor admitted');
  print('$checked atomic translation cases passed');
}
