import '../data/tradelab_data.dart';
import 'chart_symbol_settings.dart';
import 'pine_runtime_core.dart';
import 'pine_session_calendar.dart';

/// User-configured aggregation preference, NOT proof of provider hours.
/// Actual close/holiday windows remain mandatory for HTF execution.
final class PineSymbolSession {
  const PineSymbolSession(this.zone,this.anchorMinutes);
  final String zone;
  final int anchorMinutes;
  static const zones=['America/New_York','Etc/UTC'];
  bool get valid=>zones.contains(zone)&&anchorMinutes>=0&&anchorMinutes<1440;
  String get anchor=>'${(anchorMinutes~/60).toString().padLeft(2,'0')}:${(anchorMinutes%60).toString().padLeft(2,'0')}';
  DateTime local(int ms){
    if(!valid)throw const PineRuntimeException('invalid_session_preference','Invalid session preference');
    final t=DateTime.fromMillisecondsSinceEpoch(ms,isUtc:true);
    if(zone=='America/New_York'){
      if(t.year<1987)throw const PineRuntimeException('unsupported_session_year','Historical timezone before 1987 not verified');
      return t.add(ChartTimeZone.newYorkOffset(t));
    }
    return t;
  }
  void requireCalendar(PineSessionCalendar calendar){
    if(calendar.timezone!=zone||calendar.windows.any((w){
      final t=local(w.openMs);
      return t.hour*60+t.minute!=anchorMinutes;
    })){
      throw const PineRuntimeException('session_preference_conflict','Verified session calendar disagrees with user anchor/timezone');
    }
  }
  Map<String,Object> toJson()=>{'zone':zone,'anchorMinutes':anchorMinutes};
  static PineSymbolSession? fromJson(Object? raw){
    if(raw is! Map||raw['zone'] is! String||raw['anchorMinutes'] is! int)return null;
    final p=PineSymbolSession(raw['zone'] as String,raw['anchorMinutes'] as int);
    return p.valid?p:null;
  }
}
final class PineSymbolSessions {
  const PineSymbolSessions([this.entries=const {'XAUUSD':PineSymbolSession('America/New_York',1080)}]);
  final Map<String,PineSymbolSession> entries;
  PineSymbolSession? forSymbol(String symbol)=>entries[symbol];
  PineSymbolSessions withSymbol(String symbol,PineSymbolSession? setting){
    if(!tradeSymbols.any((s)=>s.code==symbol)||setting!=null&&!setting.valid)throw ArgumentError('Invalid symbol/session');
    final updated={...entries};
    if(setting==null){updated.remove(symbol);}else{updated[symbol]=setting;}
    return PineSymbolSessions(Map.unmodifiable(updated));
  }
  String warning(String symbol)=>forSymbol(symbol)==null
    ?'لم يُحدد توقيت ومرساة جلسة الرمز؛ تجميع Pine للفريم الأعلى غير متاح.'
    :'مرساة يدوية فقط؛ يلزم تقويم جلسات المصدر والإغلاقات والعطلات الموثقة قبل تشغيل HTF.';
  Map<String,Object> toJson()=>{for(final e in entries.entries)e.key:e.value.toJson()};
  static PineSymbolSessions fromJson(Object? raw){
    if(raw is! Map)return const PineSymbolSessions();
    final out=<String,PineSymbolSession>{};
    for(final s in tradeSymbols){
      final p=PineSymbolSession.fromJson(raw[s.code]);if(p!=null)out[s.code]=p;
    }
    return PineSymbolSessions(Map.unmodifiable(out));
  }
}
