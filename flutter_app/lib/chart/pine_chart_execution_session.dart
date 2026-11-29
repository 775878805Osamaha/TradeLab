import 'package:flutter/foundation.dart';
import '../data/tradelab_data.dart';
import 'candle_prefix.dart';
import 'pine_broker_emulator.dart';
import 'pine_display_runtime.dart';
import 'pine_execution_context.dart';
import 'pine_runtime_core.dart';
import 'pine_subset_program.dart';
import 'pine_v6_language_runtime.dart';
import 'pine_strategy_preview_settings.dart';


/// Selects only verified closed STANDARD intraday candles. In Replay the
/// revealed cutoff is mandatory; in the ordinary chart all loaded closed
/// source bars are eligible. Never read a hidden suffix or a forming candle.
/// Source provenance and closed-bar validation belong to the chart loader.
CandlePrefix? selectHistoricalPinePrefix({
  required List<TradeCandle> closedSource,
  required bool sourceVerified,
  required bool standardCandles,
  required bool loading,
  required int? stepMs,
  required bool replay,
  required bool playing,
  required bool selectingStart,
  required int revealed,
}) {
  if (!sourceVerified || !standardCandles || loading ||
      stepMs == null || stepMs < 60000 || stepMs >= 86400000 ||
      stepMs % 60000 != 0 || playing || selectingStart) return null;
  final count = replay ? revealed : closedSource.length;
  if (count <= 0 || count > closedSource.length) return null;
  return CandlePrefix(closedSource, count);
}

/// One explicitly selected general-engine instance per chart/script context.
/// Never falls back to the old evaluator, and never sends orders to a broker.
/// Caller must provide authentic closed standard bars and verified metadata.
final class PineChartExecutionSession {
  PineChartExecutionSession({required String source,required PineExecutionContext context,
      PineBrokerConfig? brokerConfig,PineRuntimeLimits limits=const PineRuntimeLimits()})
    :_instance=PineV6LanguageProgram.compile(source,preferGeneral:true,
      context:context,brokerConfig:brokerConfig,enableDisplay:true).newInstance(limits:limits);
  final PineV6LanguageInstance _instance;
  bool _closed=false,_failed=false;
  int? _lastStamp;
  int get completedBars=>_instance.completedBars;
  int get workSteps=>_instance.budget.steps;
  int get storedValues=>_instance.budget.storedValues;
  bool get available=>!_closed&&!_failed;
  void _requireOpen(){
    if(_closed)throw const PineRuntimeException('chart_session_closed','Pine chart session is closed');
  }
  void _validate(TradeCandle bar,int? prev){
    final t=bar.timestampMs;
    if(t==null||(prev!=null&&t<=prev)||
        [bar.open,bar.high,bar.low,bar.close].any((x)=>!x.isFinite)||
        bar.high<bar.open||bar.high<bar.close||bar.low>bar.open||
        bar.low>bar.close||bar.low>bar.high||
        (bar.volume!=null&&(!bar.volume!.isFinite||bar.volume!<0))){
      throw const PineRuntimeException('chart_source_invalid','Ordered, verified standard OHLCV bars required');
    }
  }
  void replacePrefix(List<TradeCandle> source,int cutoff){
    _requireOpen();
    if(cutoff<0||cutoff>source.length){
      _failed=true;throw const PineRuntimeException('invalid_cutoff','Invalid chart replay cutoff');
    }
    final prefix=CandlePrefix(source,cutoff);
    try{
      int? stamp;
      for(var i=0;i<prefix.length;i++){final b=prefix[i];_validate(b,stamp);stamp=b.timestampMs;}
      _instance.rebuild(prefix,prefix.length);
      _lastStamp=stamp;_failed=false;
    }catch(_){_failed=true;rethrow;}
  }
  void advance(TradeCandle confirmed){
    _requireOpen();
    if(_failed)throw const PineRuntimeException('chart_session_failed','Rebuild chart session after a failed run');
    try{_validate(confirmed,_lastStamp);_instance.advance(confirmed);_lastStamp=confirmed.timestampMs;}
    catch(_){_failed=true;rethrow;}
  }
  PineChartPreviewResult snapshot(){
    _requireOpen();
    if(_failed)throw const PineRuntimeException('chart_session_failed','No publishable result after failed execution');
    return PineChartPreviewResult(completedBars:completedBars,plots:_instance.outputs,
      display:_instance.displaySnapshot!,broker:_instance.brokerSnapshot,
      workSteps:workSteps,storedValues:storedValues,overlay:_instance.program.overlay);
  }
  void close(){if(!_closed){_closed=true;_instance.close();}}
}
final class PineChartPreviewResult {
  const PineChartPreviewResult({required this.completedBars,required this.plots,required this.display,
    required this.broker,required this.workSteps,required this.storedValues,this.overlay=false});
  final int completedBars,workSteps,storedValues;
  final bool overlay;
  final List<PineSubsetPlot> plots;
  final PineDisplaySnapshot display;
  final PineBrokerSnapshot? broker;
}
typedef _PreviewInput=({String source,String ticker,String timeframe,String? symbolType,int? rightVisibleBarTime,List<TradeCandle> bars,Map<String,Object> overrides,PineStrategyPreviewSettings? strategySettings});

/// Explicit historical preview only. The current chart does not yet supply
/// verified exchange-qualified tickerId, session calendar, external coverage,
/// mintick/pointvalue or broker Properties. Do NOT invent them to run SMT/HTF
/// or strategy orders. No source access from the worker beyond this prefix.
Future<PineChartPreviewResult> previewClosedChartPine({
  required String source,required String ticker,required String timeframe,
  required List<TradeCandle> closedPrefix,
  String? verifiedSymbolType,
  int? rightVisibleBarTime,
  Map<String,Object> overrides=const {},
  PineStrategyPreviewSettings? strategySettings,
}) {
  strategySettings?.validate();
  if(rightVisibleBarTime!=null&&!closedPrefix.any((bar)=>bar.timestampMs==rightVisibleBarTime)){
    throw const PineRuntimeException('missing_context','Right visible bar must belong to confirmed prefix');
  }
  final input=(source:source,ticker:ticker,timeframe:timeframe,symbolType:verifiedSymbolType,rightVisibleBarTime:rightVisibleBarTime,
    bars:List<TradeCandle>.unmodifiable(closedPrefix),overrides:Map<String,Object>.unmodifiable(overrides),strategySettings:strategySettings);
  return compute<_PreviewInput,PineChartPreviewResult>(_previewWorker,input,
    debugLabel:'tradelab-pine-confirmed-prefix-preview');
}
PineChartPreviewResult _previewWorker(_PreviewInput input){
  final session=PineChartExecutionSession(source:input.source,
    context:PineExecutionContext(ticker:input.ticker,symbolType:input.symbolType,rightVisibleBarTime:input.rightVisibleBarTime,timeframePeriod:input.timeframe,isStandard:true,overrides:input.overrides,
      minTick:input.strategySettings?.minTick),brokerConfig:input.strategySettings?.brokerConfig);
  try{session.replacePrefix(input.bars,input.bars.length);return session.snapshot();}
  finally{session.close();}
}
