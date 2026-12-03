import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/pine_symbol_sessions.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'pine_security_real_reference_test.dart' as fixture;
void main(){
  test('per-symbol preference preserves explicit unset and survives storage/other edits',(){
    const original=ChartSymbolSettings();
    expect(original.pineSessions.forSymbol('XAUUSD')!.anchor,'18:00');
    expect(original.pineSessions.forSymbol('EURUSD'),isNull);
    final custom=original.copyWith(pineSessions:original.pineSessions.withSymbol('XAUUSD',null)
      .withSymbol('BTCUSDT',const PineSymbolSession('Etc/UTC',0)));
    final decoded=ChartSymbolSettings.decode(custom.withPrecision(3).encode());
    expect(decoded.pineSessions.forSymbol('XAUUSD'),isNull);
    expect(decoded.pineSessions.forSymbol('BTCUSDT')!.anchor,'00:00');
    expect(decoded.pineSessions.warning('EURUSD'),contains('غير متاح'));
  });
  test('configured gold anchor validates all actual 2810 HTF starts and NY DST',(){
    final pref=const PineSymbolSessions().forSymbol('XAUUSD')!;
    final cal=fixture.calendar();pref.requireCalendar(cal);
    final rows=const LineSplitter().convert(File(fixture.file).readAsStringSync()).skip(1)
      .map((line)=>fixture.Row(line.substring(line.indexOf(',')+1).split('|')));
    int n=0;final hours=<int>{};
    for(final r in rows){
      if(r.n(24)==null)continue;
      final b=cal.bucket(r.open,fixture.hour,2*fixture.hour);
      expect(b.openMs,r.n(24)!.toInt());
      final local=pref.local(b.openMs);
      expect(local.hour%2,0);expect(local.minute,0);
      final utc=fixture.utc(b.openMs);
      if(local.hour==18)hours.add(utc.hour);
      n++;
    }
    expect(n,2810);expect(hours,{22,23});
    expect(()=>const PineSymbolSession('Etc/UTC',0).requireCalendar(cal),throwsA(isA<PineRuntimeException>()));
  });
}
