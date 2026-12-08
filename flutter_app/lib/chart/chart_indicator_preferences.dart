import 'dart:convert';

import 'chart_study_engine.dart';
import 'chart_study_appearance.dart';
import 'chart_overlay_appearance.dart';

/// Local display preferences only. No broker credentials, market data or
/// Replay state is included. Unknown/corrupt fields keep safe defaults.
class ChartIndicatorPreferences {
  ChartIndicatorPreferences({
    this.sma = false, this.ema = false, this.supertrend = false, this.volume = false,
    this.bollinger = false, this.bollingerLength = 20, this.bollingerFactor = 2,
    this.smaLength = 12, this.emaLength = 14,
    this.trendLength = 10, this.trendFactor = 3,
    this.studyFraction,
    List<ChartStudy> active = const [],
    Map<ChartStudy, ChartStudyParameters> parameters = const {},
    Map<ChartStudy, double> paneHeights = const {},
    Set<ChartStudy> hiddenStudies = const {},
    Map<ChartStudy,StudyAppearance> appearance = const {},
    this.overlayAppearance=ChartOverlayAppearance.standard,
  }) : active = List.unmodifiable(active),
       appearance = Map.unmodifiable({for(final e in appearance.entries)
         if(active.contains(e.key) && !e.value.isDefault) e.key:e.value}),
       hiddenStudies = Set.unmodifiable(active.where(hiddenStudies.contains)),
       parameters = Map.unmodifiable(parameters),
       paneHeights = Map.unmodifiable({
         for (final entry in paneHeights.entries)
           if (active.contains(entry.key) && validPaneHeight(entry.value) && entry.value != 1)
             entry.key: entry.value,
       });

  final bool sma, ema, supertrend, bollinger, volume;
  final int bollingerLength;
  final double bollingerFactor;
  final int smaLength, emaLength, trendLength;
  final double trendFactor;
  final double? studyFraction;
  final List<ChartStudy> active;
  final Map<ChartStudy, ChartStudyParameters> parameters;
  final Map<ChartStudy, double> paneHeights;
  final Set<ChartStudy> hiddenStudies;
  final Map<ChartStudy,StudyAppearance> appearance;
  final ChartOverlayAppearance overlayAppearance;
  List<ChartStudy> get visibleStudies =>
    List.unmodifiable(active.where((study) => !hiddenStudies.contains(study)));

  static const minPaneHeight = .65;
  static const maxPaneHeight = 2.5;
  static bool validPaneHeight(double value) => value.isFinite &&
    value >= minPaneHeight && value <= maxPaneHeight;

  static bool validLength(int value) => value >= 1 && value <= 500;
  static bool validFactor(double value) =>
      value.isFinite && value > 0 && value <= 100;

  String encode() => jsonEncode({
    'version': 1,
    'sma': sma, 'ema': ema, 'supertrend': supertrend, 'volume': volume,
    'bollinger': bollinger, 'bollingerLength': bollingerLength,
    'bollingerFactor': bollingerFactor,
    'smaLength': smaLength, 'emaLength': emaLength,
    'trendLength': trendLength, 'trendFactor': trendFactor,
    'studyFraction': studyFraction,
    // Omit default heights so existing strict v1 layout presets retain
    // exactly their previous encoding.
    if (paneHeights.isNotEmpty)
      'paneHeights': {for (final e in paneHeights.entries) e.key.name: e.value},
    if (hiddenStudies.isNotEmpty)
      'hiddenStudies': hiddenStudies.map((s) => s.name).toList(),
    if(appearance.isNotEmpty) 'appearance': {for(final e in appearance.entries) e.key.name:e.value.toJson()},
    if(!overlayAppearance.isDefault)'overlayAppearance':overlayAppearance.toJson(),
    'active': active.map((s) => s.name).toList(),
    'parameters': {
      for (final entry in parameters.entries)
        entry.key.name: {
          'length': entry.value.length, 'slow': entry.value.slow,
          'signal': entry.value.signal,
        },
    },
  });

  static ChartIndicatorPreferences decode(String encoded) {
    try {
      final raw = jsonDecode(encoded);
      if (raw is! Map<String, dynamic> || raw['version'] != 1) {
        return ChartIndicatorPreferences();
      }
      int length(String key, int fallback) {
        final value = raw[key];
        return value is int && validLength(value) ? value : fallback;
      }
      final factor = raw['trendFactor'];
      final bandFactor = raw['bollingerFactor'];
      final bandLength = length('bollingerLength', 20);
      final fraction = raw['studyFraction'];
      final active = <ChartStudy>[];
      final parameters = <ChartStudy, ChartStudyParameters>{};
      final savedActive = raw['active'];
      final savedParameters = raw['parameters'];
      if (savedActive is List) {
        for (final name in savedActive) {
          for (final study in ChartStudy.values) {
            if (study.name == name && !active.contains(study)) active.add(study);
          }
        }
      }
      if (savedParameters is Map) {
        // Preserve valid input map ordering across an exact legacy round trip.
        for (final saved in savedParameters.entries) {
          final study = ChartStudy.values.where((s) => s.name == saved.key).firstOrNull;
          final entry = saved.value;
          if (study == null || entry is! Map) continue;
          final length = entry['length'], slow = entry['slow'], signal = entry['signal'];
          if (length is! int || slow is! int || signal is! int) continue;
          final p = (length: length, slow: slow, signal: signal);
          if (study.accepts(p)) parameters[study] = p;
        }
      }
      final paneHeights = <ChartStudy,double>{};
      final savedHeights = raw['paneHeights'];
      if (savedHeights is Map) {
        for (final saved in savedHeights.entries) {
          final study = active.where((s) => s.name == saved.key).firstOrNull;
          final height = saved.value;
          if (study != null && height is num && validPaneHeight(height.toDouble()) && height != 1) {
            paneHeights[study] = height.toDouble();
          }
        }
      }
      final appearance = <ChartStudy,StudyAppearance>{};
      final styles=raw['appearance'];
      if(styles is Map){
        for(final e in styles.entries){
          final study=active.where((s)=>s.name==e.key).firstOrNull;
          final style=StudyAppearance.decode(e.value,study:study);
          if(study!=null && style!=null && !style.isDefault) appearance[study]=style;
        }
      }
      final hidden = raw['hiddenStudies'];
      final hiddenStudies = hidden is List
        ? active.where((s) => hidden.contains(s.name)).toSet() : <ChartStudy>{};
      return ChartIndicatorPreferences(
        sma: raw['sma'] == true, ema: raw['ema'] == true, volume: raw['volume'] == true,
        supertrend: raw['supertrend'] == true,
        bollinger: raw['bollinger'] == true,
        bollingerLength: bandLength >= 2 ? bandLength : 20,
        bollingerFactor: bandFactor is num && validFactor(bandFactor.toDouble())
            ? bandFactor.toDouble() : 2.0,
        smaLength: length('smaLength', 12), emaLength: length('emaLength', 14),
        trendLength: length('trendLength', 10),
        trendFactor: factor is num && validFactor(factor.toDouble())
            ? factor.toDouble() : 3.0,
        studyFraction: fraction is num && fraction.isFinite && fraction >= .15 && fraction <= .5
            ? fraction.toDouble() : null,
        active: active, parameters: parameters, paneHeights: paneHeights,
        hiddenStudies: hiddenStudies, appearance:appearance,
        overlayAppearance:ChartOverlayAppearance.decode(raw['overlayAppearance'])??ChartOverlayAppearance.standard,
      );
    } catch (_) {
      return ChartIndicatorPreferences();
    }
  }
}

/// Serialize async writes so an older slow completion cannot overwrite
/// the latest user selection. Storage failure never blocks later writes.
class ChartIndicatorPreferenceWriter {
  Future<void> _tail = Future.value();

  Future<void> save(ChartIndicatorPreferences settings,
      Future<void> Function(String) write) {
    final snapshot = settings.encode();
    _tail = _tail.then((_) async {
      try {
        await write(snapshot);
      } catch (_) {
        // In-memory preferences remain usable if device storage is locked.
      }
    });
    return _tail;
  }
}
