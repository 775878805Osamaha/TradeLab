import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_drawing_layer_order.dart';

final class _Drawing {
  _Drawing(this.kind);
  final String kind;

  @override
  bool operator ==(Object other) => other is _Drawing && kind == other.kind;
  @override
  int get hashCode => kind.hashCode;
}

Matcher _identities(List<_Drawing> values) =>
    orderedEquals(values.map((value) => same(value)));

void main() {
  test('single moves preserve duplicate identity and unrevealed Replay slots',
      () {
    final a = _Drawing('line');
    final b = _Drawing('line');
    final c = _Drawing('rectangle');
    final future = _Drawing('ellipse');
    final all = [a, future, b, c];
    final shown = [a, b, c];
    expect(
        PineDrawingLayerOrder.move(all, shown, {a}, toFront: true),
        _identities([b, future, c, a]));
    expect(
        PineDrawingLayerOrder.move(all, shown, {c}, toFront: false),
        _identities([c, future, a, b]));
    expect(all, _identities([a, future, b, c]));
    expect(PineDrawingLayerOrder.canMoveOne(shown, a, toFront: true), isTrue);
    expect(PineDrawingLayerOrder.canMoveOne(shown, a, toFront: false), isFalse);
    expect(PineDrawingLayerOrder.canMoveOne(shown, c, toFront: true), isFalse);
    expect(
        PineDrawingLayerOrder.canMoveOne(shown, _Drawing('line'), toFront: true),
        isFalse);
  });

  test('bulk moves preserve relative order and reject stale targets', () {
    final a = _Drawing('line');
    final b = _Drawing('rectangle');
    final c = _Drawing('circle');
    final future = _Drawing('wave');
    final all = [a, future, b, c];
    final shown = [a, b, c];
    expect(
        PineDrawingLayerOrder.move(all, shown, {a, c}, toFront: true),
        _identities([b, future, a, c]));
    expect(PineDrawingLayerOrder.move(all, shown, {future}, toFront: true),
        isNull);
    expect(PineDrawingLayerOrder.move(all, [b, a, c], {a}, toFront: true),
        isNull);
    expect(PineDrawingLayerOrder.move(all, shown, {c}, toFront: true), isNull);
  });
}
