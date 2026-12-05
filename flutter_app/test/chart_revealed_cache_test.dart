import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/candle_prefix.dart';
import 'package:tradelab_flutter/chart/chart_revealed_cache.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_sma.dart';
import 'package:tradelab_flutter/chart/chart_ema.dart';
import 'package:tradelab_flutter/chart/chart_supertrend.dart';
import 'package:tradelab_flutter/chart/chart_bollinger.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  final source = List.generate(150, (i) {
    final p = 100.0 + (i % 17) * 2 + i * .03;
    return TradeCandle(p,p+3,p-2,p+1);
  });
  test('all eleven studies preserve every revealed value after seek and rewind', () {
    for (final study in ChartStudy.values) {
      final cache = ChartRevealedCache<List<ChartStudyLine>>();
      var calls = 0;
      for (final n in [20,80,12,80,130,55,130]) {
        final revealed = CandlePrefix(source,n);
        final result = cache.valuesFor(revealed,source,study,
          (bars) { calls++; expect(bars.length,n); return ChartStudyEngine.calculate(bars,study); },
          (v,count) => List.unmodifiable(v.map((line)=>line.prefix(count))));
        final expected = ChartStudyEngine.calculate(revealed,study);
        for (var i=0;i<result.length;i++) {
          expect(result[i].values,expected[i].values,reason: '$study at $n');
          expect(()=>result[i].values[n],throwsRangeError);
        }
      }
      expect(calls,3);
    }
  });
  test('incremental SMA and EMA match fresh calculations exactly at every seek', () {
    for (final exponential in [false,true]) {
      final cache=ChartReplayMovingAverage(exponential:exponential);
      final old=cache.valuesFor(CandlePrefix(source,20),source,12);
      for (final n in [21,22,80,15,100,100,60,150]) {
        final revealed=CandlePrefix(source,n);
        final values=cache.valuesFor(revealed,source,12);
        final expected=exponential ? ChartEma.calculate(revealed,12)
          : ChartSmaCache().valuesFor(revealed,12);
        expect(values,expected);
        expect(()=>values[n],throwsRangeError);
      }
      expect(old.length,20);
      expect(()=>old[20],throwsRangeError);
      final replacement=List<TradeCandle>.of(source.reversed);
      expect(cache.valuesFor(CandlePrefix(replacement,20),replacement,5),
        exponential ? ChartEma.calculate(CandlePrefix(replacement,20),5)
          : ChartSmaCache().valuesFor(CandlePrefix(replacement,20),5));
    }
  });
  test('multi-line overlays hide suffix and retain numerical parity', () {
    final trend=ChartRevealedCache<ChartSupertrendValues>();
    final bands=ChartRevealedCache<ChartBollingerValues>();
    for (final n in [120,25,60,140,10]) {
      final bars=CandlePrefix(source,n);
      final t=trend.valuesFor(bars,source,10,(c)=>ChartSupertrend.calculate(c),(v,k)=>v.prefix(k));
      final b=bands.valuesFor(bars,source,20,(c)=>ChartBollinger.calculate(c),(v,k)=>v.prefix(k));
      final expected=ChartSupertrend.calculate(bars);
      expect(t.up,expected.up); expect(t.down,expected.down);
      expect(b.lines,ChartBollinger.calculate(bars).lines);
      expect(()=>b.basis[n],throwsRangeError);
    }
  });
}
