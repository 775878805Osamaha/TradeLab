part of 'pine_viewport_gesture_pane.dart';

/// The Preview format deliberately does not share a key with legacy charts.
typedef PineDrawingShelfScope = ({String symbol, String timeframe});

class PineDrawingShelfStore {
  const PineDrawingShelfStore();
  static const _storage = FlutterSecureStorage();

  static String key(PineDrawingShelfScope scope) {
    if (!RegExp(r'^[A-Z0-9]{2,24}$').hasMatch(scope.symbol) ||
        !RegExp(r'^[1-9][0-9]{0,3}[mhdwDWM]$').hasMatch(scope.timeframe)) {
      throw const FormatException('Invalid drawing scope');
    }
    return 'tradelab-preview-spot-drawings-v1:${scope.symbol}:${scope.timeframe}';
  }

  Future<String?> read(PineDrawingShelfScope scope) =>
      _storage.read(key: key(scope));

  Future<void> write(PineDrawingShelfScope scope, String value) =>
      _storage.write(key: key(scope), value: value);
}

abstract final class PineDrawingShelfCodec {
  static const maxBytes = 128 * 1024;

  static String encode(PineDrawingShelfScope scope,
      List<PineWitnessTrend> drawings, List<int> revealed) {
    if (drawings.length > 64) throw const FormatException('Drawing limit');
    Object? point(PineWitnessAnchor? anchor) =>
        anchor == null ? null : [anchor.openUtcMs, anchor.price];
    final raw = jsonEncode({
      'version': 1,
      'scope': PineDrawingShelfStore.key(scope),
      'drawings': [
        for (final drawing in drawings)
          {
            'kind': drawing.kind.name,
            'first': point(drawing.first),
            'last': point(drawing.last),
            'third': point(drawing.channelAnchor),
            'stroke': drawing.strokeWidth,
            'palette': drawing.palette,
            'levels': drawing.levels.ratios,
            'labels': drawing.levels.names,
            'mask': drawing.levelMask,
            'pattern': drawing.pattern.name,
            'locked': drawing.positionLocked,
            if (drawing.fill != PineWitnessFill.original)
              'fill': drawing.fill.name,
            if (drawing.note.isNotEmpty) 'note': drawing.note,
            if (drawing.hidden) 'hidden': true,
            if (!drawing.channelMidline) 'channelMidline': false,
            if (drawing.channelExtendLeft) 'channelExtendLeft': true,
            if (drawing.channelExtendRight) 'channelExtendRight': true,
          },
      ],
    });
    // Run the same bounded checks for both directions.
    decode(scope, raw, revealed);
    return raw;
  }

  static List<PineWitnessTrend> decode(
      PineDrawingShelfScope scope, String raw, List<int> revealed) {
    if (raw.length > maxBytes || utf8.encode(raw).length > maxBytes) {
      throw const FormatException('Drawing shelf size');
    }
    final value = jsonDecode(raw);
    if (value is! Map ||
        value['version'] != 1 ||
        value['scope'] != PineDrawingShelfStore.key(scope) ||
        value['drawings'] is! List ||
        (value['drawings'] as List).length > 64) {
      throw const FormatException('Invalid drawing shelf');
    }

    PineWitnessAnchor point(Object? data) {
      if (data is! List ||
          data.length != 2 ||
          data[0] is! int ||
          data[1] is! num) {
        throw const FormatException('Invalid drawing anchor');
      }
      final time = data[0] as int;
      final price = (data[1] as num).toDouble();
      if (!price.isFinite) throw const FormatException('Invalid drawing price');
      if (PineWitnessTrend._indexOfTime(revealed, time) == null) {
        throw const PineDrawingShelfUnrevealed();
      }
      return (openUtcMs: time, price: price);
    }

    final drawings = <PineWitnessTrend>[];
    for (final e in value['drawings'] as List) {
      if (e is! Map ||
          e['stroke'] is! num ||
          e['palette'] is! int ||
          e['mask'] is! int ||
          e['locked'] is! bool ||
          e['levels'] is! List ||
          e['labels'] is! List) {
        throw const FormatException('Invalid drawing properties');
      }
      final kind = PineWitnessDrawingKind.values
          .where((kind) => kind.name == e['kind'])
          .firstOrNull;
      final pattern = PineWitnessLinePattern.values
          .where((pattern) => pattern.name == e['pattern'])
          .firstOrNull;
      final fill = e.containsKey('fill')
          ? PineWitnessFill.values
              .where((fill) => fill.name == e['fill'])
              .firstOrNull
          : PineWitnessFill.original;
      final note = e.containsKey('note') ? e['note'] : '';
      final hidden = e.containsKey('hidden') ? e['hidden'] : false;
      final midline =
          e.containsKey('channelMidline') ? e['channelMidline'] : true;
      final extendLeft =
          e.containsKey('channelExtendLeft') ? e['channelExtendLeft'] : false;
      final extendRight =
          e.containsKey('channelExtendRight') ? e['channelExtendRight'] : false;
      final stroke = (e['stroke'] as num).toDouble();
      final palette = e['palette'] as int;
      final mask = e['mask'] as int;
      final ratios = e['levels'] as List;
      final labels = e['labels'] as List;
      if (kind == null ||
          pattern == null ||
          fill == null ||
          note is! String ||
          hidden is! bool ||
          midline is! bool ||
          extendLeft is! bool ||
          extendRight is! bool ||
          (kind != PineWitnessDrawingKind.priceChannel &&
              (!midline || extendLeft || extendRight)) ||
          !PineWitnessTrend.validNote(note) ||
          (fill != PineWitnessFill.original && !kind.canFill) ||
          !stroke.isFinite ||
          stroke < 1 ||
          stroke > 3 ||
          palette < 0 ||
          palette >= PineWitnessTrend.colors.length ||
          mask < 1 ||
          mask > 127 ||
          ratios.length != 7 ||
          labels.length != 7 ||
          ratios.any((ratio) => ratio is! num) ||
          labels.any((label) => label is! String)) {
        throw const FormatException('Invalid drawing style');
      }
      final first = point(e['first']);
      final last = point(e['last']);
      final third = e['third'] == null ? null : point(e['third']);
      if (kind.threeAnchors != (third != null) ||
          !PineWitnessTrend.hasArea(kind, first, last)) {
        throw const FormatException('Invalid drawing shape');
      }
      drawings.add(PineWitnessTrend(
        first,
        last,
        kind: kind,
        channelAnchor: third,
        strokeWidth: stroke,
        palette: palette,
        levelMask: mask,
        pattern: pattern,
        positionLocked: e['locked'] as bool,
        fill: fill,
        note: note,
        hidden: hidden,
        channelMidline: midline,
        channelExtendLeft: extendLeft,
        channelExtendRight: extendRight,
        levels: PineWitnessFibLevels(
          ratios.map((ratio) => (ratio as num).toDouble()).toList(),
          labels.cast<String>(),
        ),
      ));
    }
    return List.unmodifiable(drawings);
  }
}

final class PineDrawingShelfUnrevealed implements Exception {
  const PineDrawingShelfUnrevealed();
}
