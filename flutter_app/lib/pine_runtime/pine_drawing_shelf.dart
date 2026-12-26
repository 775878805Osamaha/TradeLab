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
            if (drawing.plotTextAnchor case final anchor?) ...{
              'plotPoint': [anchor.fraction.dx, anchor.fraction.dy],
              'availableFrom': anchor.availableFromUtcMs,
            } else ...{
              'first': point(drawing._first),
              'last': point(drawing._last),
            },
            if (drawing.kind.isFreehand)
              'strokePoints': [
                for (final sample in drawing.freehandSamples)
                  [sample.anchor.openUtcMs, sample.anchor.price, sample.fraction],
              ],
            if (drawing.kind.isFibResistance) 'resistance': drawing.resistance.encode(),
            if (drawing.scenarioTarget case final target?)
              'scenarioTarget': [target.slots, target.price],
            'third': point(drawing.channelAnchor),
            if (drawing.fourthAnchor != null) 'fourth': point(drawing.fourthAnchor),
            if (drawing.fifthAnchor != null) 'fifth': point(drawing.fifthAnchor),
            if (drawing.extraPathAnchors.isNotEmpty) 'vertices': drawing.extraPathAnchors.map(point).toList(),
            if (drawing.polyClosed) 'polyClosed': true,
            if (drawing.kind.hasEndpointArrows) 'pathArrows': drawing.pathArrows,
            if (!drawing.patternLabelsVisible) 'patternLabels': false,
            if (drawing.waveConnectorAccent) 'waveConnectorAccent': true,
            if (!drawing.patternRatiosVisible) 'patternRatios': false,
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
            if (drawing.objectName.isNotEmpty) 'objectName': drawing.objectName,
            if (drawing.groupName.isNotEmpty) 'groupName': drawing.groupName,
            if (drawing.hidden) 'hidden': true,
            if (!drawing.channelMidline) 'channelMidline': false,
            if (drawing.channelExtendLeft) 'channelExtendLeft': true,
            if (drawing.channelExtendRight) 'channelExtendRight': true,
            if (drawing.regressionSource != PineRegressionSource.close)
              'regressionSource': drawing.regressionSource.name,
            if (drawing.fibReverse) 'fibReverse': true,
            if (drawing.anchoredVwapSource != PineAnchoredVwapSource.hlc3)
              'vwapSource': drawing.anchoredVwapSource.name,
            if (!drawing.fibGuide) 'fibGuide': false,
            if (!drawing.fibPrices) 'fibPrices': false,
            if (drawing.kind.isGann) 'gannMask': drawing.gannMask,
            if (drawing.regressionUpper != 2)
              'regressionUpper': drawing.regressionUpper,
            if (drawing.regressionLower != 2)
              'regressionLower': drawing.regressionLower,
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
      final objectName = e.containsKey('objectName') ? e['objectName'] : '';
      final groupName = e.containsKey('groupName') ? e['groupName'] : '';
      final hidden = e.containsKey('hidden') ? e['hidden'] : false;
      final midline =
          e.containsKey('channelMidline') ? e['channelMidline'] : true;
      final extendLeft =
          e.containsKey('channelExtendLeft') ? e['channelExtendLeft'] : false;
      final extendRight =
          e.containsKey('channelExtendRight') ? e['channelExtendRight'] : false;
      final source = e.containsKey('regressionSource')
          ? PineRegressionSource.values
              .where((v) => v.name == e['regressionSource'])
              .firstOrNull
          : PineRegressionSource.close;
      final upper = e.containsKey('regressionUpper') ? e['regressionUpper'] : 2;
      final lower = e.containsKey('regressionLower') ? e['regressionLower'] : 2;
      final fibReverse = e.containsKey('fibReverse') ? e['fibReverse'] : false;
      final vwapSource = e.containsKey('vwapSource')
          ? PineAnchoredVwapSource.values
              .where((v) => v.name == e['vwapSource'])
              .firstOrNull
          : PineAnchoredVwapSource.hlc3;
      final fibGuide = e.containsKey('fibGuide') ? e['fibGuide'] : true;
      final fibPrices = e.containsKey('fibPrices') ? e['fibPrices'] : true;
      final stroke = (e['stroke'] as num).toDouble();
      final palette = e['palette'] as int;
      final mask = e['mask'] as int;
      final ratios = e['levels'] as List;
      final labels = e['labels'] as List;
      final gannMask = e.containsKey('gannMask') ? e['gannMask']
          : kind == null ? 0 : PineGannGeometry.defaultMask(kind);
      if (kind == null ||
          pattern == null ||
          fill == null ||
          fibReverse is! bool ||
          fibGuide is! bool ||
          gannMask is! int || !PineGannGeometry.validMask(kind, gannMask) ||
          fibPrices is! bool ||
          (!kind.isFibTime && kind != PineWitnessDrawingKind.fibExtension &&
              ((fibReverse && kind != PineWitnessDrawingKind.fibonacci) ||
                  !fibGuide || !fibPrices)) ||
          vwapSource == null ||
          (kind != PineWitnessDrawingKind.anchoredVwap &&
              vwapSource != PineAnchoredVwapSource.hlc3) ||
          source == null ||
          upper is! int ||
          lower is! int ||
          upper < 0 ||
          upper > 3 ||
          lower < 0 ||
          lower > 3 ||
          (kind != PineWitnessDrawingKind.regression &&
              (source != PineRegressionSource.close ||
                  upper != 2 ||
                  lower != 2)) ||
          note is! String ||
          objectName is! String || !PineWitnessTrend.validName(objectName) ||
          groupName is! String || !PineWitnessTrend.validName(groupName) ||
          hidden is! bool ||
          midline is! bool ||
          extendLeft is! bool ||
          extendRight is! bool ||
          (!kind.isRawChannel &&
              (!midline || extendLeft || extendRight)) ||
          !PineWitnessTrend.validNote(note) ||
          (kind.requiresAnnotationText && note.trim().isEmpty) ||
          (kind == PineWitnessDrawingKind.priceLabel && note.isNotEmpty) ||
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
      final isPlotText = kind == PineWitnessDrawingKind.anchoredText;
      PinePlotTextAnchor? plotTextAnchor;
      if (isPlotText) {
        final fractions = e['plotPoint'];
        final watermark = e['availableFrom'];
        if (e.containsKey('first') || e.containsKey('last') ||
            fractions is! List || fractions.length != 2 ||
            fractions[0] is! num || fractions[1] is! num || watermark is! int) {
          throw const FormatException('Invalid anchored text coordinates');
        }
        plotTextAnchor = PinePlotTextAnchor.fromFractions(
            (fractions[0] as num).toDouble(), (fractions[1] as num).toDouble(), watermark);
        if (plotTextAnchor == null) throw const FormatException('Invalid anchored text coordinates');
        if (!plotTextAnchor.revealed(revealed)) throw const PineDrawingShelfUnrevealed();
      } else if (e.containsKey('plotPoint') || e.containsKey('availableFrom')) {
        throw const FormatException('Unexpected anchored text coordinates');
      }
      final resistance = e.containsKey('resistance')
          ? ChartResistanceSettings.decode(e['resistance']) : ChartResistanceSettings.standard;
      if ((kind.isFibResistance && !PineFibResistanceGeometry.valid(kind, resistance)) ||
          (!kind.isFibResistance && e.containsKey('resistance'))) {
        throw const FormatException('Invalid Fibonacci resistance settings');
      }
      PineScenarioTarget? scenarioTarget;
      if (kind == PineWitnessDrawingKind.positionScenario) {
        final rawTarget = e['scenarioTarget'];
        if (rawTarget is! List || rawTarget.length != 2 ||
            rawTarget[0] is! int || rawTarget[1] is! num) {
          throw const FormatException('Invalid position scenario target');
        }
        scenarioTarget = (slots: rawTarget[0] as int,
            price: (rawTarget[1] as num).toDouble());
        if (!PinePositionScenario.valid(scenarioTarget)) {
          throw const FormatException('Invalid position scenario target');
        }
      } else if (e.containsKey('scenarioTarget')) {
        throw const FormatException('Unexpected position scenario target');
      }
      final first = isPlotText ? null : point(e['first']);
      final last = isPlotText ? null : point(e['last']);
      final samples = <PineFreehandSample>[];
      if (kind.isFreehand) {
        final entries = e['strokePoints'];
        if (pattern != PineWitnessLinePattern.solid || entries is! List ||
            entries.length < 2 || entries.length > PineFreehandGeometry.maxSamples) {
          throw const FormatException('Invalid freehand stroke');
        }
        for (final entry in entries) {
          if (entry is! List || entry.length != 3 || entry[2] is! num) {
            throw const FormatException('Invalid freehand sample');
          }
          samples.add((anchor: point([entry[0], entry[1]]),
              fraction: (entry[2] as num).toDouble()));
        }
        if (!PineFreehandGeometry.valid(samples) ||
            samples.first.anchor != first || samples.last.anchor != last) {
          throw const FormatException('Invalid freehand endpoints');
        }
      } else if (e.containsKey('strokePoints')) {
        throw const FormatException('Unexpected freehand samples');
      }
      final third = e['third'] == null ? null : point(e['third']);
      final fourth = e['fourth'] == null ? null : point(e['fourth']);
      final fifth = e['fifth'] == null ? null : point(e['fifth']);
      final showLabels = e['patternLabels'] ?? true;
      final showRatios = e['patternRatios'] ?? true;
      final bool? waveConnectorAccent = e.containsKey('waveConnectorAccent')
          ? (e['waveConnectorAccent'] is bool ? e['waveConnectorAccent'] as bool : null)
          : false;
      final vertices = e['vertices'] ?? const [];
      final polyClosed = e['polyClosed'] ?? false;
      final pathArrows = e['pathArrows'] ??
          (kind == PineWitnessDrawingKind.path ? PinePolylineGeometry.endArrow : 0);
      if (vertices is! List || vertices.length > PinePolylineGeometry.maxVertices - 2 ||
          polyClosed is! bool || pathArrows is! int ||
          (!kind.isChain && polyClosed) ||
          (!kind.isChain && !kind.isWave && vertices.isNotEmpty) ||
          (kind.isWave && vertices.length != kind.waveLabels.length - 2) ||
          (kind.hasEndpointArrows ? pathArrows < 0 || pathArrows > 3 : pathArrows != 0)) {
        throw const FormatException('Invalid drawing chain properties');
      }
      final extra = vertices.map(point).toList(growable: false);
      if (kind.isChain && !PinePolylineGeometry.valid(kind, [first!, last!, ...extra],
          closed: polyClosed, arrows: pathArrows)) {
        throw const FormatException('Invalid drawing chain vertices');
      }
      if (kind.isWave && !PineWaveGeometry.valid(kind, [first!, last!, ...extra])) {
        throw const FormatException('Invalid Elliott wave vertices');
      }
      if ((kind.threeAnchors || kind.isHarmonic || kind == PineWitnessDrawingKind.doubleCurve) != (third != null) ||
          (kind.isHarmonic || kind == PineWitnessDrawingKind.doubleCurve) != (fourth != null) ||
          (kind.isHarmonic && kind.patternLabels.length == 5) != (fifth != null) ||
          showLabels is! bool || showRatios is! bool || waveConnectorAccent == null ||
          (!kind.isWaveCombo && e.containsKey('waveConnectorAccent')) ||
          (!kind.isHarmonic && !showRatios) ||
          (!kind.isHarmonic && !kind.isWave && !showLabels) ||
          (kind.isHarmonic && !PineHarmonicGeometry.valid(kind, [first!, last!, third!, fourth!, if (fifth != null) fifth])) ||

          (!isPlotText && !PineWitnessTrend.hasArea(kind, first!, last!))) {
        throw const FormatException('Invalid drawing shape');
      }
      if (kind == PineWitnessDrawingKind.rotatedRectangle && (third == first || third == last)) {
        throw const FormatException('Invalid rotated rectangle width');
      }
      if (kind.isPosition &&
          (third == null ||
              (first!.openUtcMs == last!.openUtcMs &&
                  first.openUtcMs == third.openUtcMs) ||
              PinePositionDistances.validate(
                      kind, first.price, last.price, third.price) ==
                  null)) {
        throw const FormatException('Invalid position drawing');
      }
      drawings.add(PineWitnessTrend(
        first,
        last,
        kind: kind,
        plotTextAnchor: plotTextAnchor,
        scenarioTarget: scenarioTarget,
        resistance: resistance,
        freehandSamples: List.unmodifiable(samples),
        channelAnchor: third,
        fourthAnchor: fourth, fifthAnchor: fifth,
        extraPathAnchors: List.unmodifiable(extra), polyClosed: polyClosed, pathArrows: pathArrows,
        patternLabelsVisible: showLabels, patternRatiosVisible: showRatios,
        waveConnectorAccent: waveConnectorAccent,
        strokeWidth: stroke,
        palette: palette,
        levelMask: mask,
        pattern: pattern,
        positionLocked: e['locked'] as bool,
        fill: fill,
        note: note,
        objectName: objectName,
        groupName: groupName,
        hidden: hidden,
        channelMidline: midline,
        channelExtendLeft: extendLeft,
        channelExtendRight: extendRight,
        regressionSource: source,
        regressionUpper: upper,
        regressionLower: lower,
        fibReverse: fibReverse,
        anchoredVwapSource: vwapSource,
        fibGuide: fibGuide,
        fibPrices: fibPrices,
        gannMask: gannMask,
        levels: PineWitnessFibLevels(
          ratios.map((ratio) => (ratio as num).toDouble()).toList(),
          labels.cast<String>(),
          timeAxis: kind.isFibTime,
        ),
      ));
    }
    return List.unmodifiable(drawings);
  }
}

final class PineDrawingShelfUnrevealed implements Exception {
  const PineDrawingShelfUnrevealed();
}
