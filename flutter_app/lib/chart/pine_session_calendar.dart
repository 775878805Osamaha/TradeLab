import 'dart:math' as math;
import 'pine_runtime_core.dart';

/// Authoritative source-session boundaries in UTC milliseconds, calculated
/// from the instrument's exchange calendar (including DST, early closes,
/// holidays). The calendar is metadata, not inferred from future OHLCV.
/// No default UTC anchoring for requested higher timeframes.
final class PineSessionWindow {
  const PineSessionWindow(this.openMs,this.closeMs);
  final int openMs,closeMs;
}

typedef PineSessionBucket=({int openMs,int closeMs,int chartCloseMs});

final class PineSessionCalendar {
  PineSessionCalendar({required this.symbol,required this.timezone,
    required this.provenance,required List<PineSessionWindow> windows})
    :windows=List.unmodifiable(windows){
    if(symbol.isEmpty||timezone.isEmpty||provenance.isEmpty||windows.isEmpty){
      throw const PineRuntimeException('security_calendar','Explicit symbol, timezone, provenance and sessions required');
    }
    for(var i=0;i<windows.length;i++){
      final w=windows[i];
      if(w.openMs>=w.closeMs||w.openMs%60000!=0||w.closeMs%60000!=0||
          (i>0&&windows[i-1].closeMs>w.openMs)){
        throw const PineRuntimeException('security_calendar','Invalid or overlapping verified session windows');
      }
    }
  }
  final String symbol,timezone,provenance;
  final List<PineSessionWindow> windows;
  int _index(int stamp){
    var lo=0,hi=windows.length;
    while(lo<hi){
      final mid=(lo+hi)~/2;
      if(windows[mid].openMs<=stamp){lo=mid+1;}else{hi=mid;}
    }
    final i=lo-1;
    if(i<0||stamp>=windows[i].closeMs){
      throw const PineRuntimeException('security_session_coverage','Candle is outside verified session calendar');
    }
    return i;
  }
  PineSessionBucket bucket(int stamp,int chartMs,int requestedMs){
    final w=windows[_index(stamp)],delta=stamp-w.openMs;
    if(chartMs<=0||requestedMs<chartMs||requestedMs%chartMs!=0||delta%chartMs!=0){
      throw const PineRuntimeException('security_session_alignment','Candle is not aligned to verified session anchor');
    }
    final start=w.openMs+(delta~/requestedMs)*requestedMs;
    return (openMs:start,closeMs:math.min(w.closeMs,start+requestedMs),
      chartCloseMs:math.min(w.closeMs,stamp+chartMs));
  }
  /// Detect missing source bars inside an open session, or entire skipped
  /// scheduled sessions. A legitimate calendar gap is not fabricated.
  int? nextOpen(int stamp,int chartMs){
    final i=_index(stamp),w=windows[i];
    if(stamp+chartMs<w.closeMs)return stamp+chartMs;
    return i+1<windows.length?windows[i+1].openMs:null;
  }
}
