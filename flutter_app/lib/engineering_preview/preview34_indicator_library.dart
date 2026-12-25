import '../data/secure_record_queue.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../pine_runtime/pine_workspace.dart';
import 'preview34_ui.dart';

enum Preview34IndicatorCategory { trend, momentum, volatility, volume }

final class Preview34IndicatorInput {
  const Preview34IndicatorInput(this.name, this.arabic, this.initial, this.max,
      {this.min = 1, this.integer = true});
  final String name, arabic;
  final num initial, min, max;
  final bool integer;

  num? parse(String raw) {
    final normalized = raw.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹٫]'), (m) {
      final code = m[0]!.codeUnitAt(0);
      return code == 0x66b
          ? '.'
          : (code >= 0x6f0 ? code - 0x6f0 : code - 0x660).toString();
    });
    if (!RegExp(r'^[0-9]+(?:\.[0-9]+)?$').hasMatch(normalized)) return null;
    final value =
        integer ? int.tryParse(normalized) : double.tryParse(normalized);
    return value != null && value.isFinite && value >= min && value <= max
        ? value
        : null;
  }
}

enum StudyPrice {
  close('الإغلاق'), open('الافتتاح'), high('الأعلى'), low('الأدنى'),
  hl2('منتصف المدى'), hlc3('السعر النموذجي');
  const StudyPrice(this.arabic);
  final String arabic;
}

final class Preview34Indicator {
  const Preview34Indicator(
    this.id,
    this.name,
    this.arabic,
    this.category, {
    this.body,
    this.legacyBody,
    this.panelPlots = const [],
    this.inputs = const [],
  });
  final String id, name, arabic;
  final Preview34IndicatorCategory category;
  final String? body, legacyBody;

  /// Ordered native plot receipt titles for renderable study series.
  final List<String> panelPlots;
  bool get panelOnly => panelPlots.isNotEmpty;
  final List<Preview34IndicatorInput> inputs;

  String get workspaceId => 'preview_builtin_$id';
  bool get attachable => body != null;

  /// Immutable public Pine; user settings are scalar bindings, never code.
  String? _source(String? content) => content == null
      ? null
      : '//@version=6\n'
          'indicator("$name", overlay=${!panelOnly})\n$content';

  String? get source => _source(body);
  String? get legacySource => _source(legacyBody);

  bool get priceSelectable => _pricedStudies.contains(id);

  // Only a fixed, audited set of OHLC projections may replace close.
  String? pricedSource(StudyPrice price) {
    if (price == StudyPrice.close) return source;
    if (!priceSelectable) return null;
    return _source(body!.replaceAll(RegExp(r'\bclose\b'),price.name));
  }

  StudyPrice? priceOf(String? code) {
    if (code == null) return null;
    if (code == source) return StudyPrice.close;
    if (priceSelectable) {
      for (final price in StudyPrice.values.skip(1)) {
        if (code == pricedSource(price)) return price;
      }
    }
    return null;
  }

  bool owns(PineWorkspaceScript script) =>
      attachable &&
      script.id == workspaceId &&
      script.kind == PineLaneKind.indicator &&
      (priceOf(script.source) != null || script.source == legacySource);

  /// Editing a catalog instance only changes its settings; visibility is
  /// managed separately. New instances start visible, as before.
  PineWorkspaceScript bind(
    Map<String, num> values, {
    PineWorkspaceScript? existing,
    StudyPrice? price,
  }) {
    final selected = price ?? priceOf(existing?.source) ?? StudyPrice.close;
    final compiled = pricedSource(selected);
    if (!attachable || compiled == null ||
        (existing != null && !owns(existing)) ||
        values.length != inputs.length ||
        inputs.any((spec) {
          final value = values[spec.name];
          return value == null ||
              !value.isFinite ||
              value < spec.min ||
              value > spec.max ||
              (spec.integer && value is! int);
        })) {
      throw ArgumentError('Invalid Preview indicator settings');
    }
    return PineWorkspaceScript(
      id: workspaceId,
      title: existing?.title ?? name,
      kind: PineLaneKind.indicator,
      source: compiled,
      inputs: values,
      enabled: existing?.enabled ?? true,
    );
  }
}

const _length20 = Preview34IndicatorInput('Length', 'الطول', 20, 250);
const _length14 = Preview34IndicatorInput('Length', 'الطول', 14, 250);
const _smoothing = Preview34IndicatorInput('Smoothing', 'التنعيم', 14, 250);

/// Chart-ready rows are local Pine-engine candidates, not assertions of
/// TradingView equivalence. Unavailable rows never enter the price overlay.
const preview34Indicators = [
  Preview34Indicator(
      'ema', 'EMA', 'المتوسط الأسي', Preview34IndicatorCategory.trend,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.ema(close, n), "EMA", color=color.blue)\n'),
  Preview34Indicator(
      'sma', 'SMA', 'المتوسط البسيط', Preview34IndicatorCategory.trend,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.sma(close, n), "SMA", color=color.orange)\n'),
  Preview34Indicator(
      'wma', 'WMA', 'المتوسط المرجح', Preview34IndicatorCategory.trend,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.wma(close, n), "WMA", color=color.purple)\n'),
  Preview34Indicator(
      'supertrend', 'Supertrend', 'سوبر ترند', Preview34IndicatorCategory.trend,
      inputs: [
        Preview34IndicatorInput('Length', 'الطول', 10, 250),
        Preview34IndicatorInput('Factor', 'المعامل', 3.0, 20,
            min: .1, integer: false)
      ],
      body: 'n = input.int(10, "Length", minval=1, maxval=250)\n'
          'f = input.float(3.0, "Factor", minval=0.1, maxval=20.0)\n'
          '[trend, direction] = ta.supertrend(f, n)\n'
          'plot(trend, "Supertrend", color=direction < 0 ? color.green : color.red)\n'),
  Preview34Indicator('bb', 'Bollinger Bands', 'نطاقات بولينجر',
      Preview34IndicatorCategory.volatility,
      inputs: [
        _length20,
        Preview34IndicatorInput('Multiplier', 'المضاعف', 2.0, 10,
            min: .1, integer: false)
      ],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'k = input.float(2.0, "Multiplier", minval=0.1, maxval=10.0)\n'
          '[basis, upper, lower] = ta.bb(close, n, k)\n'
          'plot(basis, "Basis", color=color.blue)\n'
          'plot(upper, "Upper", color=color.red)\n'
          'plot(lower, "Lower", color=color.green)\n'),
  Preview34Indicator(
      'quartile-channel', 'Nearest-rank Quartile Channel', 'قناة الأرباع للرتبة الأقرب',
      Preview34IndicatorCategory.volatility,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.percentile_nearest_rank(close, n, 25.0), "Q1", color=color.green)\n'
          'plot(ta.percentile_nearest_rank(close, n, 50.0), "Q2", color=color.blue)\n'
          'plot(ta.percentile_nearest_rank(close, n, 75.0), "Q3", color=color.orange)\n'),
  Preview34Indicator(
      'linear-quartile-channel', 'Linear Quartile Channel', 'قناة الأرباع بالاستيفاء الخطي',
      Preview34IndicatorCategory.volatility,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.percentile_linear_interpolation(close, n, 25.0), "Linear Q1", color=color.green)\n'
          'plot(ta.percentile_linear_interpolation(close, n, 50.0), "Linear Q2", color=color.blue)\n'
          'plot(ta.percentile_linear_interpolation(close, n, 75.0), "Linear Q3", color=color.orange)\n'),
  Preview34Indicator(
      'rolling-close-mode', 'Rolling Close Mode', 'الإغلاق الأكثر تكرارًا',
      Preview34IndicatorCategory.trend,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.mode(close, n), "Close Mode", color=color.purple)\n'),
  Preview34Indicator('kc', 'Keltner Channels', 'قنوات كيلتنر',
      Preview34IndicatorCategory.volatility,
      inputs: [
        _length20,
        Preview34IndicatorInput('Multiplier', 'المضاعف', 2.0, 10,
            min: .1, integer: false)
      ],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'k = input.float(2.0, "Multiplier", minval=0.1, maxval=10.0)\n'
          '[basis, upper, lower] = ta.kc(close, n, k)\n'
          'plot(basis, "Basis", color=color.blue)\n'
          'plot(upper, "Upper", color=color.orange)\n'
          'plot(lower, "Lower", color=color.orange)\n'),
  Preview34Indicator('kcw', 'Keltner Channel Width', 'عرض قناة كيلتنر',
      Preview34IndicatorCategory.volatility,
      panelPlots: ['KC Width'],
      inputs: [
        _length20,
        Preview34IndicatorInput('Multiplier', 'المضاعف', 2.0, 10,
            min: .1, integer: false)
      ],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'k = input.float(2.0, "Multiplier", minval=0.1, maxval=10.0)\n'
          'plot(ta.kcw(close, n, k), "KC Width", color=color.blue)\n'),
  Preview34Indicator(
      'rsi', 'RSI', 'القوة النسبية', Preview34IndicatorCategory.momentum,
      panelPlots: ['RSI'],
      inputs: [_length14],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'plot(ta.rsi(close, n), "RSI")\n'),
  Preview34Indicator(
      'cci', 'Commodity Channel Index', 'مؤشر قناة السلع',
      Preview34IndicatorCategory.momentum,
      panelPlots: ['CCI'],
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.cci(hlc3, n), "CCI", color=color.orange)\n'),
  Preview34Indicator(
      'wpr', 'Williams %R', 'ويليامز ٪R',
      Preview34IndicatorCategory.momentum,
      panelPlots: ['Williams %R'],
      inputs: [_length14],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'plot(ta.wpr(n), "Williams %R", color=color.purple)\n'),
  Preview34Indicator(
      'tsi', 'True Strength Index', 'مؤشر القوة الحقيقية',
      Preview34IndicatorCategory.momentum,
      panelPlots: ['TSI'],
      inputs: [
        Preview34IndicatorInput('Short', 'الفترة القصيرة', 13, 250),
        Preview34IndicatorInput('Long', 'الفترة الطويلة', 25, 250)
      ],
      body: 's = input.int(13, "Short", minval=1, maxval=250)\n'
          'l = input.int(25, "Long", minval=1, maxval=250)\n'
          'plot(ta.tsi(close, s, l), "TSI", color=color.blue)\n'),
  Preview34Indicator(
    'macd',
    'MACD',
    'ماكد',
    Preview34IndicatorCategory.momentum,
    panelPlots: ['MACD', 'Signal', 'Histogram'],
    inputs: [
      Preview34IndicatorInput('Fast', 'السريع', 12, 250),
      Preview34IndicatorInput('Slow', 'البطيء', 26, 250),
      Preview34IndicatorInput('Signal', 'الإشارة', 9, 250),
    ],
    legacyBody: '[macd, signal, hist] = ta.macd(close, 12, 26, 9)\n'
        'plot(macd, "MACD")\nplot(signal, "Signal")\nplot(hist, "Histogram")\n',
    body: 'fast = input.int(12, "Fast", minval=1, maxval=250)\n'
        'slow = input.int(26, "Slow", minval=1, maxval=250)\n'
        'smooth = input.int(9, "Signal", minval=1, maxval=250)\n'
        '[macd, signal, hist] = ta.macd(close, fast, slow, smooth)\n'
        'plot(macd, "MACD")\nplot(signal, "Signal")\nplot(hist, "Histogram")\n',
  ),
  Preview34Indicator(
      'adx', 'ADX', 'قوة الاتجاه', Preview34IndicatorCategory.trend,
      panelPlots: ['ADX'],
      inputs: [_length14, _smoothing],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'a = input.int(14, "Smoothing", minval=1, maxval=250)\n'
          '[plus, minus, adx] = ta.dmi(n, a)\nplot(adx, "ADX")\n'),
  Preview34Indicator(
      'dmi', 'DMI', 'الحركة الاتجاهية', Preview34IndicatorCategory.trend,
      panelPlots: ['DI+', 'DI-', 'ADX'],
      inputs: [_length14, _smoothing],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'a = input.int(14, "Smoothing", minval=1, maxval=250)\n'
          '[plus, minus, adx] = ta.dmi(n, a)\n'
          'plot(plus, "DI+")\nplot(minus, "DI-")\nplot(adx, "ADX")\n'),
  Preview34Indicator('atr', 'ATR', 'متوسط المدى الحقيقي',
      Preview34IndicatorCategory.volatility,
      panelPlots: ['ATR'],
      inputs: [_length14],
      body:
          'n = input.int(14, "Length", minval=1, maxval=250)\nplot(ta.atr(n), "ATR")\n'),
  Preview34Indicator(
    'stochastic',
    'Stochastic',
    'ستوكاستك',
    Preview34IndicatorCategory.momentum,
    panelPlots: ['%K', '%D'],
    inputs: [
      _length14,
      Preview34IndicatorInput('%K smoothing', 'تنعيم %K', 3, 250),
      Preview34IndicatorInput('%D smoothing', 'تنعيم %D', 3, 250),
    ],
    legacyBody: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
        'lo = ta.lowest(low, n)\nhi = ta.highest(high, n)\n'
        'raw = hi == lo ? na : 100.0 * (close - lo) / (hi - lo)\n'
        'plot(ta.sma(raw, 3), "%K")\nplot(ta.sma(ta.sma(raw, 3), 3), "%D")\n',
    body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
        'smoothK = input.int(3, "%K smoothing", minval=1, maxval=250)\n'
        'smoothD = input.int(3, "%D smoothing", minval=1, maxval=250)\n'
        'lo = ta.lowest(low, n)\nhi = ta.highest(high, n)\n'
        'raw = hi == lo ? na : 100.0 * (close - lo) / (hi - lo)\n'
        'k = ta.sma(raw, smoothK)\n'
        'plot(k, "%K")\nplot(ta.sma(k, smoothD), "%D")\n',
  ),
  Preview34Indicator(
      'volume', 'Volume', 'الحجم', Preview34IndicatorCategory.volume,
      panelPlots: ['Volume'], body: 'plot(volume, "Volume")\n'),
  Preview34Indicator(
      'donchian', 'Donchian Channels', 'قنوات دونشيان', Preview34IndicatorCategory.volatility,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'hi = ta.highest(high, n)\nlo = ta.lowest(low, n)\n'
          'plot(hi, "Upper", color=color.red)\nplot((hi + lo) / 2.0, "Middle", color=color.blue)\n'
          'plot(lo, "Lower", color=color.green)\n'),
  Preview34Indicator(
      'hma', 'HMA', 'متوسط هال', Preview34IndicatorCategory.trend,
      inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.hma(close, n), "HMA", color=color.blue)\n'),
  Preview34Indicator(
      'rvol', 'Relative Volume', 'الحجم النسبي', Preview34IndicatorCategory.volume,
      panelPlots: ['RVOL'], inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'basis = ta.sma(volume, n)\nplot(basis > 0 ? volume / basis : na, "RVOL")\n'),
  Preview34Indicator(
      'stoch-rsi', 'Stochastic RSI', 'القوة النسبية العشوائية', Preview34IndicatorCategory.momentum,
      panelPlots: ['Stoch RSI'], inputs: [_length14],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'r = ta.rsi(close, n)\nlo = ta.lowest(r, n)\nhi = ta.highest(r, n)\n'
          'plot(hi == lo ? na : 100.0 * (r - lo) / (hi - lo), "Stoch RSI")\n'),
  Preview34Indicator(
      'mfi', 'MFI', 'تدفق الأموال', Preview34IndicatorCategory.volume,
      panelPlots: ['MFI'], inputs: [_length14],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'plot(ta.mfi(hlc3, n), "MFI")\n'),
  Preview34Indicator(
      'avwap', 'Anchored VWAP', 'المتوسط المرجح من شمعة محددة', Preview34IndicatorCategory.volume,
      inputs: [Preview34IndicatorInput('Anchor bar index', 'ترتيب شمعة البداية من الصفر', 0, 1000000, min: 0)],
      body: 'n = input.int(0, "Anchor bar index", minval=0, maxval=1000000)\n'
          'plot(ta.vwap(hlc3, bar_index == n), "Anchored VWAP", color=color.blue)\n'),
  Preview34Indicator(
      'vwap', 'VWAP', 'متوسط مرجح بالحجم', Preview34IndicatorCategory.volume,
      body: 'anchor = timeframe.change("1D")\n'
          'plot(ta.vwap(hlc3, bar_index == 0 or anchor), "VWAP", color=color.blue)\n'),
  // Price studies using the existing Pine runtime. Seed each EMA stage at its first full SMA.
  Preview34Indicator(
      'roc', 'ROC', 'معدل التغير', Preview34IndicatorCategory.momentum,
      panelPlots: ['ROC'],
      inputs: [Preview34IndicatorInput('Length', 'الطول', 14, 250, min: 2)],
      body: 'n = input.int(14, "Length", minval=2, maxval=250)\n'
          'plot(ta.roc(close, n), "ROC")\n'),
  Preview34Indicator(
      'dema', 'DEMA', 'المتوسط الأسي المزدوج', Preview34IndicatorCategory.trend,
      inputs: [Preview34IndicatorInput('Length', 'الطول', 14, 250, min: 2)],
      body: 'n = input.int(14, "Length", minval=2, maxval=250)\n'
          'seed1 = ta.sma(close, n)\n'
          'e1 = ta.ema(bar_index < 1 * (n - 1) ? na : bar_index == 1 * (n - 1) ? seed1 : close, n)\n'
          'seed2 = ta.sma(e1, n)\n'
          'e2 = ta.ema(bar_index < 2 * (n - 1) ? na : bar_index == 2 * (n - 1) ? seed2 : e1, n)\n'
          'plot(2 * e1 - e2, "DEMA", color=color.blue)\n'),
  Preview34Indicator(
      'tema', 'TEMA', 'المتوسط الأسي الثلاثي', Preview34IndicatorCategory.trend,
      inputs: [Preview34IndicatorInput('Length', 'الطول', 14, 250, min: 2)],
      body: 'n = input.int(14, "Length", minval=2, maxval=250)\n'
          'seed1 = ta.sma(close, n)\n'
          'e1 = ta.ema(bar_index < 1 * (n - 1) ? na : bar_index == 1 * (n - 1) ? seed1 : close, n)\n'
          'seed2 = ta.sma(e1, n)\n'
          'e2 = ta.ema(bar_index < 2 * (n - 1) ? na : bar_index == 2 * (n - 1) ? seed2 : e1, n)\n'
          'seed3 = ta.sma(e2, n)\n'
          'e3 = ta.ema(bar_index < 3 * (n - 1) ? na : bar_index == 3 * (n - 1) ? seed3 : e2, n)\n'
          'plot(3 * e1 - 3 * e2 + e3, "TEMA", color=color.blue)\n'),
  Preview34Indicator(
      'kama', 'KAMA', 'متوسط كوفمان التكيفي', Preview34IndicatorCategory.trend,
      inputs: [Preview34IndicatorInput('Length', 'الطول', 14, 250, min: 2)],
      body: 'n = input.int(14, "Length", minval=2, maxval=250)\n'
          'distance = math.sum(math.abs(close - close[1]), n)\n'
          'ratio = distance > 0.00000000000001 ? math.min(1.0, math.abs(close - close[n]) / distance) : 1.0\n'
          'sc = 2.0 / 31.0 + ratio * (2.0 / 3.0 - 2.0 / 31.0)\n'
          'var float value = na\n'
          'float prev = nz(value[1], close[1])\n'
          'value := bar_index < n ? na : prev + sc * sc * (close - prev)\n'
          'plot(value, "KAMA", color=color.orange)\n'),
  Preview34Indicator(
      'bbw', 'Bollinger Bands Width', 'عرض نطاقات بولينجر',
      Preview34IndicatorCategory.volatility,
      panelPlots: ['BBW'],
      inputs: [
        _length20,
        Preview34IndicatorInput('Multiplier', 'المضاعف', 2.0, 10,
            min: .1, integer: false),
      ],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'k = input.float(2.0, "Multiplier", minval=0.1, maxval=10.0)\n'
          'plot(ta.bbw(series=close, length=n, mult=k), "BBW", color=color.blue)\n'),
  Preview34Indicator(
      'stdev', 'Standard Deviation', 'الانحراف المعياري',
      Preview34IndicatorCategory.volatility,
      panelPlots: ['StdDev'], inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.stdev(close, n), "StdDev", color=color.blue)\n'),
  Preview34Indicator(
      'dev', 'Mean Absolute Deviation', 'متوسط الانحراف المطلق',
      Preview34IndicatorCategory.volatility,
      panelPlots: ['MAD'], inputs: [_length20],
      body: 'n = input.int(20, "Length", minval=1, maxval=250)\n'
          'plot(ta.dev(close, n), "MAD", color=color.orange)\n'),
  Preview34Indicator(
      'linreg', 'Linear Regression', 'الانحدار الخطي',
      Preview34IndicatorCategory.trend,
      inputs: [Preview34IndicatorInput('Length', 'الفترة', 20, 250, min: 2)],
      body: 'n = input.int(20, "Length", minval=2, maxval=250)\n'
          'plot(ta.linreg(close, n, 0), "LinReg", color=color.blue)\n'),
  Preview34Indicator(
      'mom', 'Momentum', 'الزخم السعري',
      Preview34IndicatorCategory.momentum,
      panelPlots: ['MOM'], inputs: [_length14],
      body: 'n = input.int(14, "Length", minval=1, maxval=250)\n'
          'plot(ta.mom(close, n), "MOM", color=color.purple)\n'),
];

const _pricedStudies = {
    'ema','sma','wma','hma','bb','rsi','macd','stoch-rsi','kc','kcw',
    'dema','tema','kama','roc','bbw','stdev','dev','linreg','mom',
  };

/// Apply library settings only to an unchanged owned script. A concurrent
/// rename or visibility toggle is independent; newer source/inputs win.
PineWorkspaceScript? mergePreviewIndicatorSelection(
  PineWorkspaceSnapshot atOpen,
  PineWorkspaceSnapshot current,
  PineWorkspaceScript selection,
) {
  Preview34Indicator? managed;
  for (final item in preview34Indicators) {
    if (item.owns(selection) && item.priceOf(selection.source) != null) {
      managed = item;
      break;
    }
  }
  if (managed == null) return null;
  PineWorkspaceScript? find(PineWorkspaceSnapshot workspace) {
    for (final script in workspace.scripts) {
      if (script.id == selection.id) return script;
    }
    return null;
  }

  final opened = find(atOpen);
  final saved = find(current);
  if ((opened == null) != (saved == null)) return null;
  if (opened != null && saved != null) {
    if (!managed.owns(opened) ||
        !managed.owns(saved) ||
        opened.source != saved.source ||
        opened.inputs.length != saved.inputs.length ||
        opened.inputs.entries.any(
          (entry) =>
              saved.inputs[entry.key].runtimeType != entry.value.runtimeType ||
              saved.inputs[entry.key] != entry.value,
        ) ||
        saved.inputs.keys.any((key) => !selection.inputs.containsKey(key))) {
      return null;
    }
  }
  final values = <String, num>{};
  for (final entry in selection.inputs.entries) {
    final value = entry.value;
    if (value is! num) return null;
    values[entry.key] = value;
  }
  try {
    return managed.bind(values, existing: saved, price: managed.priceOf(selection.source));
  } on ArgumentError {
    return null;
  }
}

/// Owned full-height discovery route. Keeps a separately scrollable catalog
/// usable when Android offers only a short viewport above the keyboard.
Future<PineWorkspaceScript?> showPreviewIndicatorLibrary(
  BuildContext context,
  PineWorkspaceSnapshot workspace,
) => Navigator.of(context).push<PineWorkspaceScript>(
  PageRouteBuilder<PineWorkspaceScript>(
    fullscreenDialog: true,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, __, ___) =>
        Preview34IndicatorLibrary(workspace: workspace, pinnedControls: true),
  ),
);

final _arabicSearchMarks = RegExp(r'[\u0610-\u061a\u0640\u064b-\u065f\u0670]');
final _arabicAlif = RegExp('[أإآٱ]');
String _searchable(String input) => input
    .toLowerCase()
    .replaceAll(_arabicSearchMarks, '')
    .replaceAll(_arabicAlif, 'ا')
    .trim();

class Preview34IndicatorLibrary extends StatefulWidget {
  const Preview34IndicatorLibrary({
    super.key,
    required this.workspace,
    this.pinnedControls = false,
    this.storage = const FlutterSecureStorage(),
  });
  final PineWorkspaceSnapshot workspace;
  final bool pinnedControls;
  final FlutterSecureStorage storage;
  static const favoritesKey = 'tradelab-preview34-indicator-favorites-v1';

  @override
  State<Preview34IndicatorLibrary> createState() =>
      _Preview34IndicatorLibraryState();
}

class _Preview34IndicatorLibraryState extends State<Preview34IndicatorLibrary> {
  String _query = '';
  Preview34IndicatorCategory? _category;
  bool _onlyFavorites = false;
  Set<String> _favorites = {};
  bool _favoritesReady = false;
  bool _canPersistFavorites = false;
  String? _observed;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final stored = await widget.storage
          .read(key: Preview34IndicatorLibrary.favoritesKey)
          .timeout(const Duration(seconds: 2));
      if (!mounted) return;
      if (stored == null) {
        _canPersistFavorites = true;
      } else if (stored.length <= 1024) {
        final saved = jsonDecode(stored);
        if (saved is List) {
          final ids = preview34Indicators.map((item) => item.id).toSet();
          if (saved.any((v) => v is! String || !ids.contains(v)) ||
              saved.toSet().length != saved.length) return;
          _observed = stored;
          _favorites = saved.cast<String>().toSet();
          _canPersistFavorites = true;
        }
      }
    } on Object {
      // Favorites remain local to this view if the saved list is unknown.
    } finally {
      if (mounted) setState(() => _favoritesReady = true);
    }
  }

  void _toggle(String id) {
    if (!_favoritesReady) return;
    setState(() {
      if (!_favorites.remove(id)) _favorites.add(id);
    });
    if (!_canPersistFavorites) return;
    final value = jsonEncode(_favorites.toList()..sort());
    final before = _observed;
    _observed = value;
    final storage = widget.storage;
    unawaited(SecureRecordQueue.replace(storage,
        Preview34IndicatorLibrary.favoritesKey, before, value,
        () => _canPersistFavorites).catchError((Object _) {
      _canPersistFavorites = false;
    }));
  }

  bool _opening = false;

  Future<void> _open(
    Preview34Indicator item,
    PineWorkspaceScript? existing,
  ) async {
    if (_opening || ModalRoute.of(context)?.isCurrent != true) return;
    _opening = true;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final result = await showPreview34IndicatorSettings(
        context, item, existing: existing,
      );
      if (mounted &&
          result != null &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, result);
      }
    } finally {
      _opening = false;
    }
  }

  bool _customized(Preview34Indicator item, PineWorkspaceScript? existing) =>
      existing != null && !item.owns(existing);

  List<Preview34Indicator> _results(String raw) {
    final words = _searchable(raw)
        .split(RegExp(r'\s+'))
        .where((x) => x.isNotEmpty);
    return preview34Indicators
        .where((item) {
          final name = _searchable('${item.name} ${item.arabic}');
          return (_category == null || item.category == _category) &&
              (!_onlyFavorites || _favorites.contains(item.id)) &&
              words.every(name.contains);
        })
        .toList(growable: false);
  }

  static const _categories = [
    null,
    ...Preview34IndicatorCategory.values,
  ];

  static String _categoryLabel(
    BuildContext context, Preview34IndicatorCategory? category,
  ) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return switch (category) {
      null => l('الكل', 'All'),
      Preview34IndicatorCategory.trend => l('الاتجاه', 'Trend'),
      Preview34IndicatorCategory.momentum => l('الزخم', 'Momentum'),
      Preview34IndicatorCategory.volatility => l('التذبذب', 'Volatility'),
      Preview34IndicatorCategory.volume => l('الحجم', 'Volume'),
    };
  }

  bool _scopeOpen = false;
  Future<void> _editScope() async {
    if (_scopeOpen || ModalRoute.of(context)?.isCurrent != true) return;
    _scopeOpen = true;
    var category = _category;
    var favorites = _onlyFavorites;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final result = await showPreviewPanel<({
        Preview34IndicatorCategory? category, bool favorites,
      })>(
        context,
        previewLabel(context, 'نطاق المؤشرات', 'Indicator scope'),
        StatefulBuilder(builder: (panel, update) {
          String l(String ar, String en) => previewLabel(panel, ar, en);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: PreviewAction(
                  key: const Key('preview34-indicator-scope-apply'),
                  label: l('تطبيق النطاق', 'Apply scope'),
                  visibleLabel: l('تطبيق', 'Apply'),
                  showLabel: true,
                  onPressed: () {
                    if (ModalRoute.of(panel)?.isCurrent == true) {
                      Navigator.of(panel).pop((
                        category: category, favorites: favorites,
                      ));
                    }
                  },
                )),
                Expanded(child: PreviewAction(
                  key: const Key('preview34-indicator-scope-reset'),
                  label: l('إعادة ضبط النطاق', 'Reset scope'),
                  visibleLabel: l('إعادة ضبط', 'Reset'),
                  showLabel: true,
                  onPressed: category == null && !favorites ? null
                      : () => update(() {
                          category = null;
                          favorites = false;
                        }),
                )),
              ]),
              PreviewAction(
                key: const Key('preview34-indicator-scope-favorites'),
                label: l('المفضلة فقط', 'Favorites only'),
                selected: favorites,
                icon: favorites ? Icons.check : Icons.star_border,
                showLabel: true,
                contentAlignment: AlignmentDirectional.centerStart,
                onPressed: _favoritesReady ? () => update(() => favorites = !favorites) : null,
              ),
              for (final option in _categories)
                PreviewAction(
                  key: ValueKey('preview34-indicator-scope-${option?.name ?? "all"}'),
                  label: _categoryLabel(panel, option),
                  selected: category == option,
                  icon: category == option ? Icons.check : null,
                  showLabel: true,
                  contentAlignment: AlignmentDirectional.centerStart,
                  onPressed: () => update(() => category = option),
                ),
            ],
          );
        }),
        fitContent: true,
      );
      if (!mounted || result == null ||
          ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _category = result.category;
        _onlyFavorites = result.favorites;
      });
    } finally {
      _scopeOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    final current = {
      for (final script in widget.workspace.scripts) script.id: script,
    };
    final visible = _results(_query);
    Widget search({bool compact = false}) => Padding(
      padding: EdgeInsetsDirectional.fromSTEB(compact ? 8 : 14, 8, compact ? 2 : 14, 4),
      child: PreviewSearch(
        key: const Key('preview34-indicator-search'),
        showLeadingIcon: !compact,
        label: l('ابحث عن مؤشر', 'Search indicators'),
        onChanged: (text) => setState(() => _query = text),
        onSubmitted: (text) {
          if (_searchable(text).isEmpty) return;
          final results = _results(text);
          // EMA also matches DEMA and TEMA. Only resolve an unambiguous
          // exact label or the sole result within the active filters.
          final label = _searchable(text);
          final matches = results.length == 1 ? results : results.where(
            (item) => _searchable(item.name) == label ||
                _searchable(item.arabic) == label).toList();
          if (matches.length != 1) return;
          final item = matches.single;
          final existing = current[item.workspaceId];
          if (item.attachable && !_customized(item, existing)) {
            unawaited(_open(item, existing));
          }
        },
      ),
    );
    final filters = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          PreviewAction(
            key: const Key('preview34-indicator-favorites'),
            label: l('المفضلة', 'Favorites'),
            showLabel: true,
            icon: _onlyFavorites ? Icons.star : Icons.star_border,
            selected: _onlyFavorites,
            onPressed: _favoritesReady
                ? () => setState(() => _onlyFavorites = !_onlyFavorites)
                : null,
          ),
          for (final category in _categories)
            PreviewAction(
              key: ValueKey(
                'preview34-indicator-category-${category?.name ?? "all"}',
              ),
              label: _categoryLabel(context, category),
              showLabel: true,
              selected: _category == category,
              onPressed: () => setState(() => _category = category),
            ),
        ],
      ),
    );
    final disclosure = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 8),
      child: Text(
        l(
          'تنفيذ محلي على الشموع المغلقة؛ مطابقة TradingView غير معتمدة.',
          'Local execution on closed candles; TradingView parity not qualified.',
        ),
        style: TextStyle(color: p.muted, fontSize: 11),
      ),
    );
    Widget row(int index) {
      if (visible.isEmpty) {
        return PreviewRow(
          title: l('لا توجد مؤشرات مطابقة', 'No matching indicators'),
          subtitle: l(
            'جرّب كلمة أخرى أو غيّر الفلتر.',
            'Try another search or change the filter.',
          ),
          trailing: _category != null || _onlyFavorites
              ? PreviewAction(
                  label: l('إزالة الفلاتر', 'Clear filters'),
                  icon: Icons.close,
                  onPressed: () => setState(() {
                    _category = null;
                    _onlyFavorites = false;
                  }),
                )
              : null,
        );
      }
      final item = visible[index];
      final existing = current[item.workspaceId];
      final customized = _customized(item, existing);
      final subtitle = !item.attachable
          ? l('مرساة الجلسة غير مؤهلة', 'Session anchor not qualified')
          : customized
          ? l(
              'عُدّل الكود؛ افتحه من مكتبة السكربتات',
              'Source edited; open from the script workspace',
            )
          : existing?.enabled == true
          ? l('مضاف إلى الشارت', 'On chart')
          : existing != null
          ? l('محفوظ · مخفي من الشارت', 'Saved · hidden on chart')
          : item.panelOnly
          ? l('لوحة بمقياس مستقل عن السعر', 'Independently scaled study pane')
          : l(item.arabic, 'Price overlay');
      final favorite = _favorites.contains(item.id);
      return PreviewRow(
        key: ValueKey('preview34-indicator-${item.id}'),
        title: item.name,
        subtitle: subtitle,
        onTap: item.attachable && !customized
            ? () => unawaited(_open(item, existing))
            : null,
        trailing: PreviewAction(
          key: ValueKey('preview34-favorite-${item.id}'),
          icon: favorite ? Icons.star : Icons.star_border,
          selected: favorite,
          label: favorite
              ? l('إزالة من المفضلة', 'Unfavorite')
              : l('إضافة إلى المفضلة', 'Favorite'),
          onPressed: _favoritesReady ? () => _toggle(item.id) : null,
        ),
      );
    }

    final count = visible.isEmpty ? 1 : visible.length;
    if (!widget.pinnedControls) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          search(),
          filters,
          disclosure,
          for (var i = 0; i < count; i++) row(i),
        ],
      );
    }
    return Scaffold(
      backgroundColor: p.surface,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, room) {
            final roomy = room.maxHeight >= 310;
            final heading = room.maxHeight >= 160;
            final compactScope = room.maxWidth < 300 || room.maxHeight < 200;
            final scopeTitle = l('نطاق المؤشرات', 'Indicator scope');
            final scopeParts = [
              scopeTitle,
              _categoryLabel(context, _category),
              if (_onlyFavorites) l('المفضلة فقط', 'Favorites only'),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (heading)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: p.line)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 16,
                            ),
                            child: Semantics(
                              header: true,
                              child: Text(
                                l('مكتبة المؤشرات', 'Indicator library'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: p.ink,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        PreviewAction(
                          label: l('إغلاق', 'Close'),
                          icon: Icons.close,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ),
                // The heading is removed above the keyboard. Key this row at
                // the Column level so Flutter moves its element instead of
                // recreating the search controller and focus node.
                Row(key: const ValueKey('preview34-indicator-pinned-controls'), children: [
                  Expanded(child: search(compact: compactScope)),
                  if (compactScope)
                    PreviewAction(
                      key: const Key('preview34-indicator-compact-scope'),
                      label: scopeParts.join(' · '),
                      icon: Icons.filter_list,
                      selected: _category != null || _onlyFavorites,
                      onPressed: _editScope,
                    ),
                  if (!heading)
                    PreviewAction(
                      key: const Key('preview34-indicator-compact-close'),
                      label: l('إغلاق المكتبة', 'Close library'),
                      icon: Icons.close,
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                ]),
                if (!compactScope) filters,
                if (roomy) disclosure,
                if (room.maxHeight >= 245)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 2, 16, 4),
                    child: Text(
                      l('${visible.length} نتيجة', '${visible.length} results'),
                      key: const Key('preview34-indicator-results-count'),
                      style: TextStyle(color: p.muted, fontSize: 11),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    key: ValueKey((_query, _category, _onlyFavorites)),
                    primary: false,
                    padding: const EdgeInsets.only(bottom: 6),
                    itemCount: count + (roomy ? 0 : 1),
                    itemBuilder: (_, index) =>
                        index == count ? disclosure : row(index),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Both catalog and active-indicator management use the same numeric binding
/// form. Customized source is never silently replaced by a catalog revision.
Future<PineWorkspaceScript?> showPreview34IndicatorSettings(
  BuildContext context,
  Preview34Indicator item, {
  PineWorkspaceScript? existing,
  bool draft = false,
}) async {
  if (!item.attachable ||
      (existing != null && !item.owns(existing)) ||
      ModalRoute.of(context)?.isCurrent != true) return null;
  return showPreviewPanel<PineWorkspaceScript>(
    context,
    previewLabel(context, item.arabic, item.name),
    _IndicatorSettings(item: item, existing: existing, draft: draft),
  );
}

class _IndicatorSettings extends StatefulWidget {
  const _IndicatorSettings({required this.item, required this.existing, required this.draft});
  final Preview34Indicator item;
  final PineWorkspaceScript? existing;
  final bool draft;

  @override
  State<_IndicatorSettings> createState() => _IndicatorSettingsState();
}

class _IndicatorSettingsState extends State<_IndicatorSettings> {
  late final fields = {
    for (final spec in widget.item.inputs)
      spec.name: TextEditingController(
        text: (widget.existing?.inputs[spec.name] ?? spec.initial).toString(),
      ),
  };
  late final _focus = {
    for (final spec in widget.item.inputs) spec.name: FocusNode(),
  };
  late StudyPrice _price = widget.item.priceOf(widget.existing?.source) ?? StudyPrice.close;
  final _invalidFields = <String>{};

  void _reset() {
    for (final spec in widget.item.inputs) {
      fields[spec.name]!.text = spec.initial.toString();
    }
    setState(() { _price = StudyPrice.close; _invalidFields.clear(); });
  }

  @override
  void dispose() {
    for (final field in fields.values) field.dispose();
    super.dispose();
  }

  void _submit() {
    final values = <String, num>{};
    final invalid = <String>{};
    for (final spec in widget.item.inputs) {
      final value = spec.parse(fields[spec.name]!.text);
      if (value == null) {
        invalid.add(spec.name);
      } else {
        values[spec.name] = value;
      }
    }
    if (invalid.isNotEmpty) {
      setState(() => _invalidFields
        ..clear()
        ..addAll(invalid));
      _focus[invalid.first]!.requestFocus();
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context)
        .pop(widget.item.bind(values, existing: widget.existing, price: _price));
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final spec in widget.item.inputs)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                key: ValueKey('preview34-indicator-input-${spec.name}'),
                controller: fields[spec.name],
                focusNode: _focus[spec.name],
                textInputAction: spec == widget.item.inputs.last
                    ? TextInputAction.done : TextInputAction.next,
                onEditingComplete: () {
                  if (spec == widget.item.inputs.last) {
                    _submit();
                    return;
                  }
                  if (spec.parse(fields[spec.name]!.text) == null) {
                    setState(() => _invalidFields.add(spec.name));
                    return;
                  }
                  final next = widget.item.inputs.indexOf(spec) + 1;
                  _focus[widget.item.inputs[next].name]!.requestFocus();
                },
                keyboardType: TextInputType.numberWithOptions(
                  decimal: !spec.integer,
                ),
                textDirection: TextDirection.ltr,
                maxLength: 8,
                onChanged: (raw) {
                  if (_invalidFields.contains(spec.name) && spec.parse(raw) != null) {
                    setState(() => _invalidFields.remove(spec.name));
                  }
                },
                decoration: InputDecoration(
                  labelText: l(spec.arabic, spec.name),
                  errorText: _invalidFields.contains(spec.name)
                      ? l('خارج النطاق', 'Out of range')
                      : null,
                  counterText: '',
                  helperText: '\u2066${spec.min} – ${spec.max}\u2069',
                ),
              ),
            ),
          if (_invalidFields.isNotEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                l(
                  'أدخل قيمة ضمن النطاق المحدد.',
                  'Enter a value within the shown range.',
                ),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (widget.item.inputs.isNotEmpty)
            Row(children: [
              if (widget.item.priceSelectable)
                Expanded(
                  child: PopupMenuButton<StudyPrice>(
                    key: const Key('indicator-price-source'),
                    tooltip: l('مصدر السعر', 'Price source'),
                    initialValue: _price,
                    onSelected: (value) => setState(() => _price = value),
                    itemBuilder: (_) => [
                      for (final price in StudyPrice.values)
                        PopupMenuItem(
                          value: price,
                          child: Text(l(price.arabic, price.name.toUpperCase())),
                        ),
                    ],
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(children: [
                        Expanded(child: Text(
                          l(_price.arabic, _price.name.toUpperCase()),
                          key: const Key('selected-indicator-price'),
                          softWrap: true,
                        )),
                        const Icon(Icons.arrow_drop_down),
                      ]),
                    ),
                  ),
                ),
              Expanded(
                flex: widget.item.priceSelectable ? 1 : 2,
                child: PreviewAction(
                  key: const Key('preview34-indicator-reset'),
                  label: l('إعادة ضبط', 'Reset'),
                  showLabel: true,
                  icon: Icons.refresh,
                  onPressed: _reset,
                ),
              ),
            ]),
          if (_price == StudyPrice.hl2 || _price == StudyPrice.hlc3)
            Text(
              _price == StudyPrice.hl2 ? 'HL2 = (H + L) / 2' : 'HLC3 = (H + L + C) / 3',
              key: const Key('indicator-source-formula'),
              textDirection: TextDirection.ltr,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: PreviewAction(
              key: const Key('preview34-indicator-add'),
              label: widget.draft ? l('حفظ في المسودة', 'Save to draft') : switch (widget.existing?.enabled) {
                true => l('تطبيق على الشارت', 'Apply to chart'),
                false => l('حفظ الإعدادات', 'Save settings'),
                null => l('أضف للشارت', 'Add to chart'),
              },
              showLabel: true,
              icon: Icons.add,
              selected: true,
              onPressed: _submit,
            ),
          ),
          Text(
            l('لا تُرسل الطلبات إلى وسيط.', 'No broker requests are sent.'),
            style: TextStyle(color: p.muted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
