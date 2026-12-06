import 'dart:math' as math;
import '../data/tradelab_data.dart';
import 'chart_study_engine.dart';
import 'chart_rolling_extrema.dart';

/// Advance every native pane study exactly once per newly revealed bar.
/// Retained output is append-only. Rewind exposes fixed-length read-only
/// views, and never re-evaluates or exposes the retained suffix.
class ChartReplayStudy {
  Object? _source;
  ChartStudy? _study;
  ChartStudyParameters? _parameters;
  _StudyState? _state;
  List<ChartStudyLine> _templates=[];
  List<List<double?>> _buffers=[];
  int _processed=0,_published=-1;
  List<ChartStudyLine>? _view;
  int get processedBars=>_processed;
  /// Scratch storage only; published output remains available for rewind.
  int get retainedWindowSamples=>_state?.retainedWindowSamples??0;

  List<ChartStudyLine> valuesFor(List<TradeCandle> revealed,Object source,
      ChartStudy study,ChartStudyParameters parameters){
    if(!study.accepts(parameters))throw ArgumentError('Invalid study lengths');
    if(!identical(_source,source)||_study!=study||_parameters!=parameters){
      final templates=ChartStudyEngine.calculate(const [],study,parameters:parameters);
      _state=_StudyState(study,parameters);
      _source=source;_study=study;_parameters=parameters;
      _templates=templates;_buffers=List.generate(templates.length,(_)=><double?>[]);
      _processed=0;_published=-1;
    }
    for(var i=_processed;i<revealed.length;i++){
      final row=_state!.step(revealed,i);
      for(var j=0;j<row.length;j++){_buffers[j].add(row[j]);}
      _processed++;
    }
    if(_published!=revealed.length){
      _view=List.unmodifiable([for(var j=0;j<_templates.length;j++)
        ChartStudyLine.appendView(_templates[j],_buffers[j],revealed.length)]);
      _published=revealed.length;
    }
    return _view!;
  }
}

class _SeededEma {
  _SeededEma(this.period);
  final int period;
  int count=0;
  double sum=0;
  double? previous;
  double? step(double? value){
    if(value==null)return null;
    final alpha=2.0/(period+1);
    final last=previous;
    if(last==null){
      sum+=value;
      if(++count==period)previous=sum/period;
    }else{
      previous=alpha*value+(1-alpha)*last;
    }
    return previous;
  }
}

class _Wilder {
  _Wilder(this.length);
  final int length;
  int count=0;
  double sum=0;
  double? value;
  double? step(double sample){
    final last=value;
    if(last==null){
      sum+=sample;
      if(++count==length)value=sum/length;
    }else{
      value=(sample+(length-1)*last)/length;
    }
    return value;
  }
}

/// Match the reference smoothing operation order, including missing values.
class _Smooth {
  _Smooth(this.length);
  final int length;
  final List<double?> _ring=[];
  int _index=0,_valid=0;
  double _sum=0;
  double? add(double? value){
    if(value!=null&&value.isFinite){_sum+=value;_valid++;}
    if(_ring.length==length){
      final old=_ring[_index];
      if(old!=null&&old.isFinite){_sum-=old;_valid--;}
      _ring[_index]=value;
      _index=(_index+1)%length;
    }else{
      _ring.add(value);
    }
    return _valid==length?_sum/length:null;
  }
}

class _StudyState {
  _StudyState(this.study,this.p);
  final ChartStudy study;
  final ChartStudyParameters p;
  late final _window=ChartRollingExtrema(p.length);
  late final _fastEma=_SeededEma(p.length),_slowEma=_SeededEma(p.slow),
    _signalEma=_SeededEma(p.signal);
  late final _trWilder=_Wilder(p.length),_plusWilder=_Wilder(p.length),
    _minusWilder=_Wilder(p.length),_adxWilder=_Wilder(p.signal);
  late final _k=_Smooth(p.slow),_d=_Smooth(p.signal);
  late final _fastSmooth=_Smooth(p.length),_slowSmooth=_Smooth(p.slow);
  late final _chopTr=List<double?>.filled(p.length,null);
  late final _cciTypical=List<double>.filled(p.length,0);
  int _windowSamples=0;
  int get retainedWindowSamples=>_windowSamples;
  double _up=0,_down=0,_atrInitial=0,_atrLast=0,_chopTotal=0;
  int _chopValid=0;

  double _trueRange(List<TradeCandle> c,int i){
    final bar=c[i];
    if(i==0)return bar.high-bar.low;
    final previous=c[i-1].close;
    return math.max(bar.high-bar.low,math.max((bar.high-previous).abs(),(bar.low-previous).abs()));
  }

  List<double?> step(List<TradeCandle> candles,int i){
    final c=candles[i],length=p.length;
    switch(study){
      case ChartStudy.rsi:
        if(i==0)return [null];
        final change=c.close-candles[i-1].close;
        if(i<=length){
          _up+=math.max(0,change);_down+=math.max(0,-change);
          if(i<length)return [null];
          _up/=length;_down/=length;
        }else{
          _up=(_up*(length-1)+math.max(0,change))/length;
          _down=(_down*(length-1)+math.max(0,-change))/length;
        }
        return [_down==0?100.0:_up==0?0.0:100-100/(1+_up/_down)];
      case ChartStudy.atr:
        final tr=_trueRange(candles,i);
        if(i<length){
          _atrInitial+=tr;
          if(i<length-1)return [null];
          _atrLast=_atrInitial/length;
        }else{
          _atrLast=(_atrLast*(length-1)+tr)/length;
        }
        return [_atrLast];
      case ChartStudy.macd:
        final fast=_fastEma.step(c.close),slow=_slowEma.step(c.close);
        final line=fast==null||slow==null?null:fast-slow;
        final signal=_signalEma.step(line);
        return [line,signal,line==null||signal==null?null:line-signal];
      case ChartStudy.dmi:
        if(i==0)return [null,null,null];
        final previous=candles[i-1];
        final up=c.high-previous.high,down=previous.low-c.low;
        final t=_trWilder.step(_trueRange(candles,i));
        final gain=_plusWilder.step(up>down&&up>0?up:0.0);
        final loss=_minusWilder.step(down>up&&down>0?down:0.0);
        if(t==null||t<=0||gain==null||loss==null)return [null,null,null];
        final plus=100*gain/t,minus=100*loss/t,total=plus+minus;
        final adx=_adxWilder.step(total==0?0.0:(plus-minus).abs()/total);
        return [plus,minus,adx==null?null:100*adx];
      case ChartStudy.stochastic:
      case ChartStudy.williamsR:
        final range=_window.add(c.high,c.low);
        double? raw;
        if(range!=null&&range.high>range.low&&c.close.isFinite){
          raw=study==ChartStudy.williamsR?
            -100*(range.high-c.close)/(range.high-range.low):
            100*(c.close-range.low)/(range.high-range.low);
        }
        if(study==ChartStudy.williamsR)return [raw];
        final k=_k.add(raw),d=_d.add(k);
        return [k,d];
      case ChartStudy.roc:
      case ChartStudy.momentum:
        if(i<length)return [null];
        final base=candles[i-length].close,change=c.close-base;
        if(study==ChartStudy.momentum)return [change.isFinite?change:null];
        return [base.isFinite&&base!=0&&c.close.isFinite?100*change/base:null];
      case ChartStudy.cci:
        final typical=(c.high+c.low+c.close)/3;
        _cciTypical[i%length]=typical;
        _windowSamples=math.min(i+1,length);
        if(i<length-1)return [null];
        final first=(i-length+1)%length;
        // Preserve the original left-to-right floating-point accumulation.
        // Calculate each typical price once, without changing the formula.
        var sum=0.0;
        for(var j=0;j<length;j++){sum+=_cciTypical[(first+j)%length];}
        final mean=sum/length;
        var deviation=0.0;
        for(var j=0;j<length;j++){deviation+=(_cciTypical[(first+j)%length]-mean).abs();}
        deviation/=length;
        return [deviation.isFinite&&deviation>0&&mean.isFinite?
          (typical-mean)/(.015*deviation):null];
      case ChartStudy.awesomeOscillator:
        final median=(c.high+c.low)/2;
        final a=_fastSmooth.add(median),b=_slowSmooth.add(median);
        return [a==null||b==null?null:a-b];
      case ChartStudy.choppiness:
        final range=_window.add(c.high,c.low);
        final value=_trueRange(candles,i);
        final tr=value.isFinite&&value>=0&&c.high>=c.low?value:null;
        final slot=i%length,old=_chopTr[slot];
        // Keep add-then-subtract order identical to the batch calculation.
        if(tr!=null){_chopTotal+=tr;_chopValid++;}
        if(i>=length&&old!=null){_chopTotal-=old;_chopValid--;}
        _chopTr[slot]=tr;
        _windowSamples=math.min(i+1,length);
        if(range==null||_chopValid!=length||range.high<=range.low||_chopTotal<=0)return [null];
        final ratio=_chopTotal/(range.high-range.low);
        return [ratio.isFinite&&ratio>0?100*math.log(ratio)/math.log(length):null];
    }
  }
}
