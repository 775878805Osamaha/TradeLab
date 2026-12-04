import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/chart/chart_price_scale_cache.dart';
import 'package:tradelab_flutter/chart/chart_indicator_engine.dart';
import 'package:tradelab_flutter/chart/chart_indicator_library.dart';
import 'package:tradelab_flutter/chart/chart_indicator_autoscale.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  test('visible range agrees with projected candle cells at every zoom and margin', () {
    const n=150;
    for(final w in <double>[3,10,60]){
      for(final m in <double>[0,4,30]){
        for(final scroll in <double>[-40,-.4,0,12.3,50,149,180]){
          final v=ChartViewport(barWidth:w,scrollBars:scroll,rightMarginBars:m);
          const plot=259.0;
          final exact=v.visibleIndices(plotWidth:plot,candleCount:n,overdraw:0);
          final padded=v.visibleIndices(plotWidth:plot,candleCount:n);
          for(var i=0;i<n;i++){
            final x=v.chartX(index:i,candleCount:n,plotWidth:plot);
            final intersects=x+w/2>1e-8&&x-w/2<plot-1e-8;
            if(intersects){
              expect(i,inInclusiveRange(exact.$1,exact.$2-1));
              expect(i,inInclusiveRange(padded.$1,padded.$2-1));
            } else if(x+w/2 < -1e-8 || x-w/2 > plot+1e-8){
              expect(i>=exact.$1&&i<exact.$2,isFalse);
            }
          }
          expect(exact.$1,inInclusiveRange(0,n));
          expect(exact.$2,inInclusiveRange(exact.$1,n));
        }
      }
    }
  });

  test('offscreen spike cannot stretch automatic price scale or relative baseline',(){
    final candles=List<TradeCandle>.generate(20,(i){
      final p=100.0+i;
      return TradeCandle(p,i==8?9999:p+1,p-1,p);
    });
    const v=ChartViewport(barWidth:10);
    expect(v.visibleIndices(plotWidth:100,candleCount:20),(8,20));
    expect(v.visibleIndices(plotWidth:100,candleCount:20,overdraw:0),(10,20));
    final scale=ChartPriceScale.visible(candles,v,100,300,
      referenceMode:ChartPriceReferenceMode.percent);
    expect(scale.sourceMaximum,120);
    expect(scale.referencePrice,110);
    expect(scale.maximum,lessThan(130));
    final cache=ChartPriceScaleCache();
    ChartPriceScale resolve(ChartViewport v)=>cache.resolve(candles:candles,
      viewport:v,plotWidth:100,plotHeight:300,topMarginPercent:8,bottomMarginPercent:8);
    expect(resolve(v).sourceMaximum,120);
    final shifted=v.pan(deltaX:20,plotWidth:100,candleCount:20);
    expect(resolve(shifted).sourceMaximum,9999);
  });

  test('indicator autoscale excludes values on wholly offscreen overdraw columns',(){
    final candles=List<TradeCandle>.generate(20,(i){
      final p=i==8?10000.0:100.0;
      return TradeCandle(p,p+1,p-1,p);
    });
    const v=ChartViewport(barWidth:10);
    final base=ChartPriceScale.visible(candles,v,100,300);
    final result=ChartIndicatorAutoScale.include(base:base,candles:candles,
      viewport:v,plotWidth:100,
      indicators:const [ChartIndicatorDefinition('ema-1','EMA',1)],
      cache:ChartIndicatorSeriesCache());
    expect(result.maximum,lessThan(110));
  });
}
