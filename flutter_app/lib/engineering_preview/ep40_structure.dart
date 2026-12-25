// Local, read-only projections of quant_lab/ict_research.py, closed_intelligence.py
// and smart_scenarios.py. No orders, imports, provider calls or reusable signal.
// The Chan inclusion/fractal rules follow the modified structural excerpt in
// quant_lab/chan/structure.mjs. Trend Workbench, Copyright 2026 DeFi狙击手,
// Apache-2.0 (quant_lab/chan/LICENSE and NOTICE). Dart adaptation by TradeLab.
import 'dart:math' as math;

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_viewport_gesture_pane.dart';
import 'ep40_mtf_layout.dart' show ep40AggregateCloses;

typedef Ep40Pivot = ({bool top, double price, int index, int merged, int known});
typedef _Range = ({double hi, double lo, int highAt, int lowAt, int first});
typedef Ep40Swing = ({Ep40Pivot start, Ep40Pivot end, int confirmed});
typedef Ep40Frame = ({double atr, double rsi, double ema, double low, double high,
    int trend, int momentum, int at});
typedef Ep40Level = ({bool up, double edge, double trigger, double stop,
    double target1, double target2, double invalidation});
enum Ep40EventType { imbalance, sweep, block, change }
typedef Ep40Event = ({Ep40EventType kind, int at, int origin, bool up, double low, double high});

/// Recomputed from the revealed prefix. Do not persist the last unconfirmed
/// pen, move a previously published point, or backdate a signal to a pivot.
(Ep40Pivot?,Ep40Swing?) _chan(List<TradeCandle> bars) {
  final ranges = <_Range>[];
  for (final (i,c) in bars.indexed) {
    final last = ranges.lastOrNull;
    if (last == null || c.high > last.hi && c.low > last.lo ||
        c.high < last.hi && c.low < last.lo) {
      ranges.add((hi:c.high,lo:c.low,highAt:i,lowAt:i,first:i));
      continue;
    }
    final up = ranges.length == 1 ? c.close >= bars.first.close
        : last.hi > ranges[ranges.length-2].hi;
    final h = up ? c.high >= last.hi : c.high <= last.hi;
    final l = up ? c.low >= last.lo : c.low <= last.lo;
    ranges.last = (hi:h?c.high:last.hi, lo:l?c.low:last.lo, highAt:h?i:last.highAt,
        lowAt:l?i:last.lowAt, first:last.first);
  }
  final swings = <Ep40Pivot>[];
  Ep40Pivot? latest;
  Ep40Swing? confirmed;
  for (var i=1;i+1<ranges.length;i++) {
    final a=ranges[i-1], b=ranges[i], c=ranges[i+1];
    final top=b.hi>a.hi && b.hi>c.hi && b.lo>a.lo && b.lo>c.lo;
    final bottom=b.hi<a.hi && b.hi<c.hi && b.lo<a.lo && b.lo<c.lo;
    if (!top && !bottom) continue;
    final p=(top:top,price:top?b.hi:b.lo,index:top?b.highAt:b.lowAt,
        merged:i,known:c.first);
    latest=p;
    final previous=swings.lastOrNull;
    if (previous==null) {
      swings.add(p);
    } else if (previous.top==top) {
      if (top?p.price>=previous.price:p.price<=previous.price) swings.last=p;
    } else if (p.merged-previous.merged>=3 && p.index-previous.index>=4 &&
        (top?p.price>previous.price:p.price<previous.price)) {
      if (swings.length>=2) {
        confirmed=(start:swings[swings.length-2],end:previous,confirmed:p.known);
      }
      swings.add(p);
    }
  }
  return (latest,confirmed);
}

List<Ep40Event> _events(List<TradeCandle> bars) {
  final result=<Ep40Event>[];
  final recorded=<(Ep40EventType,bool,int,int)>{};
  final pivots=<bool,int>{};
  var run=0, color=0, previous=0, previousColor=0;
  for (final (i,c) in bars.indexed) {
    void emit(Ep40EventType kind,bool up,int origin,double lo,double hi,[int swing=-1]) {
      if (recorded.add((kind,up,origin,swing))) {
        result.add((kind:kind,at:i,origin:origin,up:up,low:lo,high:hi));
      }
    }
    if (i>=2) {
      final a=bars[i-2];
      if (c.low>a.high) emit(Ep40EventType.imbalance,true,i-2,a.high,c.low);
      if (c.high<a.low) emit(Ep40EventType.imbalance,false,i-2,c.high,a.low);
    }
    for (final high in [true,false]) {
      final p=pivots[high];
      if (p==null) continue;
      final level=high?bars[p].high:bars[p].low;
      if (high ? c.high>level && c.close<level : c.low<level && c.close>level) {
        emit(Ep40EventType.sweep,!high,p,high?level:c.low,high?c.high:level);
      }
      if (i<5) continue;
      final crossed=high ? c.close>c.open && bars[i-1].close<=level && c.close>level
          : c.close<c.open && bars[i-1].close>=level && c.close<level;
      if (!crossed) continue;
      final avg=bars.getRange(i-5,i).fold<double>(0,(s,v)=>s+(v.close-v.open).abs()/5);
      if ((c.close-c.open).abs()<=avg) continue;
      for (var j=i-1;j>=0 && j>=i-12;j--) {
        final v=bars[j];
        if (high?v.close<v.open:v.close>v.open) {
          emit(Ep40EventType.block,high,j,v.low,v.high,p);
          break;
        }
      }
    }
    final next=c.close.compareTo(c.open);
    if (next!=0 && next!=color) {
      previous=run;
      previousColor=color;
      run=i;
      color=next;
    }
    if (i>0 && next!=0 && next == -previousColor) {
      final edge=bars[previous].open;
      if (next>0 ? bars[i-1].close<=edge && c.close>edge
          : bars[i-1].close>=edge && c.close<edge) {
        emit(Ep40EventType.change,next>0,previous,edge,edge);
      }
    }
    // The two candles on the right have just closed. Only subsequent
    // decisions can use this swing as a reference.
    if (i>=4) {
      final mid=bars[i-2];
      final other=[bars[i-4],bars[i-3],bars[i-1],c];
      if (other.every((v)=>v.high<mid.high)) pivots[true]=i-2;
      if (other.every((v)=>v.low>mid.low)) pivots[false]=i-2;
    }
  }
  return List.unmodifiable(result);
}

(double,double) _bounds(List<TradeCandle> bars,int i) {
  final prior=bars.getRange(i-14,i);
  return (prior.map((c)=>c.low).reduce(math.min),
      prior.map((c)=>c.high).reduce(math.max));
}

Ep40Frame? _frame(List<PineChartCandle> input) {
  if (input.length<29) return null;
  final bars=input.map((r)=>r.candle).toList(growable:false);
  final (lo,hi)=_bounds(bars,bars.length-1);
  var ema=bars.take(14).fold<double>(0,(s,c)=>s+c.close/14);
  double gain=0,loss=0,atr=0;
  for (var i=1;i<bars.length;i++) {
    final c=bars[i],prev=bars[i-1].close;
    final tr=math.max(c.high-c.low,math.max((c.high-prev).abs(),(c.low-prev).abs()));
    final delta=c.close-prev;
    if (i>=14) ema+=(c.close-ema)*2/15;
    final decay=i<=14?1.0:13/14;
    gain=gain*decay+math.max(0.0,delta)/14;
    loss=loss*decay+math.max(0.0,-delta)/14;
    atr=atr*decay+tr/14;
  }
  final rsi=gain+loss<1e-14 ? 0.0 : 100*(gain/(gain+loss));
  if (![atr,rsi,ema].every((v)=>v.isFinite)) return null;
  int side(double a,double b) => a.compareTo(b);
  return (atr:atr,rsi:rsi,ema:ema,low:lo,high:hi,trend:side(bars.last.close,ema),
      momentum:hi>lo?side(rsi,50):0,at:input.last.closeUtcMs);
}

/// Historical geometry, not a tradable instruction. Touching an edge on the
/// qualifying candle cannot activate the subsequent-close condition.
Ep40Level? _level(Ep40Frame f,double close,bool up) {
  final sign=up?1:-1;
  final edge=up?f.high:f.low, other=up?f.low:f.high;
  if ((up?close>edge:close<edge) || f.atr<=0) return null;
  final trigger=edge+sign*.1*f.atr,stop=edge-sign*.9*f.atr;
  final a=trigger+sign*1.5*f.atr,b=trigger+sign*2.5*f.atr;
  final invalidation=other-sign*.5*f.atr;
  if (![trigger,stop,a,b,invalidation].every((v)=>v.isFinite && v>0)) return null;
  return (up:up,edge:edge,trigger:trigger,stop:stop,target1:a,target2:b,invalidation:invalidation);
}

class Ep40Structure {
  const Ep40Structure._(this.rows,this.pivot,this.swing,this.events,this.base,this.slow,
      this.rvol,this.anchor,this.vwap,this.levels);
  final List<PineChartCandle> rows;
  final Ep40Pivot? pivot;
  final Ep40Swing? swing;
  final List<Ep40Event> events;
  final Ep40Frame? base,slow;
  final double? rvol,vwap;
  final int? anchor;
  final List<Ep40Level> levels;

  /// Input is a raw 3-minute Spot prefix, never a transformed chart.
  /// Higher bars can end only at or before the decision close.
  static Ep40Structure at(List<PineChartCandle> data,int through) {
    if (through<2 || through>=data.length) throw const FormatException('Insufficient bars');
    final rows=List<PineChartCandle>.unmodifiable(data.getRange(math.max(0,through-199),through+1));
    final higher=ep40AggregateCloses(rows,3,15);
    final base=_frame(rows),slow=_frame(higher);
    final bars=rows.map((r)=>r.candle).toList(growable:false);
    final (pivot,swing)=_chan(bars);
    final events=_events(bars);
    double? rvol;
    if (bars.length>20) {
      final prior=bars.getRange(bars.length-21,bars.length-1).map((b)=>b.sourceVolume!);
      final last=bars.last.sourceVolume!;
      final mean=prior.fold<double>(0,(s,v)=>s+v/20);
      if (last>0 && prior.every((v)=>v>0) && mean.isFinite && mean>0 && (last/mean).isFinite) {
        rvol=last/mean;
      }
    }
    int? anchor;
    for(var i=28;i<bars.length;i++) {
      final (lo,hi)=_bounds(bars,i);
      final close=bars[i].close;
      if (close>hi || close<lo) anchor=i;
      if (bars[i].sourceVolume!<=0) anchor=null;
    }
    double? vwap;
    if (anchor!=null) {
      final point=(openUtcMs:rows[anchor].openUtcMs,price:bars[anchor].close);
      final fit=PineAnchoredVwapFit.compute(
          PineWitnessTrend(point,point,kind:PineWitnessDrawingKind.anchoredVwap,
              anchoredVwapSource:PineAnchoredVwapSource.hlc3),
          rows.map((v)=>v.openUtcMs).toList(),bars,intervalMs:180000);
      if (fit?.status==PineAnchoredVwapStatus.complete && fit?.value?.isFinite==true) {
        vwap=fit!.value;
      }
    }
    return Ep40Structure._(rows,pivot,swing,events,base,slow,rvol,anchor,vwap,
        List.unmodifiable([if(base!=null) for(final up in [true,false])
          if (_level(base,bars.last.close,up) case final level?) level]));
  }
}
