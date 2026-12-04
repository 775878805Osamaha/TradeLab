import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/reference_parity_lab.dart';

void main(){
  test('full historical experimental diagnostics; not strict acceptance or fill parity',(){
    final files=[labV2,labSecurity,labSignals,labSource].map((p)=>File(p).readAsStringSync()).toList();
    final r=runReferenceLab(LabInput(files[0],files[1],files[2],files[3],labCount,true));
    final diff=r.differences.map((d)=><String,Object?>{
      'time_ms':d.time,'expected_direction':d.expected,'actual_direction':d.actual,
      'stop_abs_error':d.stopError,'target_abs_error':d.targetError}).toList();
    final report=<String,Object?>{
      'scope':'experimental existing fractional crossing tier, unverified owner Properties; not strict acceptance',
      'source':'V2 original confirmed 5334 rows, TLSEC1 external/session context',
      'completed':r.completed,'required':labCount,'reference_signals_in_completed_prefix':r.expected,
      'matched_reference_signals':r.matched,'total_expected_reference_signals':84,
      'differences':diff,'blocker':r.blocker,'work_steps':r.steps,
      'simulated_closed_trades_not_compared':r.trades.length,
      'strict_acceptance_passed':false,'trade_parity_verified':false,
      'git_sha':Platform.environment['GITHUB_SHA'],'run_id':Platform.environment['GITHUB_RUN_ID'],
    };
    final dir=Directory('build/reference_full')..createSync(recursive:true);
    File('${dir.path}/report.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
    // Export actual emulator trades, not a fabricated TradingView list.
    // The canonical table stores bar OPEN timestamps, not claimed native
    // intrabar fill timestamps; the manifest records this distinction.
    final ledger=<Map<String,Object?>>[];
    for(var i=0;i<r.trades.length;i++){
      final t=r.trades[i];
      expect(t.entryBar,inInclusiveRange(0,r.completed-1));
      expect(t.exitBar,inInclusiveRange(t.entryBar,r.completed-1));
      expect(t.size.isFinite&&t.size!=0,isTrue);
      expect(t.entryPrice.isFinite&&t.exitPrice.isFinite&&t.profit.isFinite,isTrue);
      expect(t.profit,closeTo((t.exitPrice-t.entryPrice)*t.size,1e-9));
      ledger.add({'trade_number':i+1,'entry_time':r.bars[t.entryBar].timestampMs!,
        'exit_time':r.bars[t.exitBar].timestampMs!,
        'entry_price':t.entryPrice.toString(),'exit_price':t.exitPrice.toString(),
        'quantity':t.size.toString(),'profit':t.profit.toString(),
        'entry_id':t.entryId,'exit_id':t.exitId,'entry_bar':t.entryBar,'exit_bar':t.exitBar});
    }
    final ledgerReport={'kind':'trades','rows':ledger,'schema_version':1,
      'scope':'experimental emulator only; signed quantity; bar-open epoch milliseconds',
      'native_reference_available':false,'native_comparison_permitted':false,
      'runtime_blocker':r.blocker,'source_git_sha':Platform.environment['GITHUB_SHA'],
      'provisional_properties':{'initial_capital':10000,'default_qty':1,'point_value':1,
        'min_tick':0.001,'process_on_close':true,'fractional_exit_crossing':true}};
    File(dir.path+'/emulator_trades.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(ledgerReport));
    final grossProfit=r.trades.where((t)=>t.profit>0).fold<double>(0,(sum,t)=>sum+t.profit);
    final grossLoss=r.trades.where((t)=>t.profit<0).fold<double>(0,(sum,t)=>sum-t.profit);
    final wins=r.trades.where((t)=>t.profit>0).length;
    final losses=r.trades.where((t)=>t.profit<0).length;
    final summary={'scope':'realized emulator ledger only; no native statistics comparison',
      'closed_trades':r.trades.length,'wins':wins,'losses':losses,
      'breakeven':r.trades.length-wins-losses,'gross_profit':grossProfit,
      'gross_loss_positive_magnitude':grossLoss,'net_realized_profit':grossProfit-grossLoss,
      'profit_factor':grossLoss>0?grossProfit/grossLoss:null,
      'win_rate_percent':r.trades.isEmpty?null:100*wins/r.trades.length,
      'max_drawdown':null,'drawdown_reason':'Native drawdown semantics and equity history not established',
      'native_trade_parity_verified':false,'runtime_blocker':r.blocker};
    File(dir.path+'/emulator_realized_summary.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(summary));
    print('REFERENCE_EMULATOR_LEDGER '+jsonEncode(summary));
    print('FULL_REFERENCE_LAB '+jsonEncode(report));
    expect(r.completed,labCount,reason:'Experimental runtime must complete the historical input');
    expect(r.blocker,isNull);
    expect(r.expected,84);
    expect(r.matched,84,reason:'Regression against the observed experimental signal reference');
    expect(r.differences,isEmpty,reason:jsonEncode(diff));
    // This gate certifies the measured signal window only, not native fills.
    // Strict acceptance remains independent and red.
  },timeout:const Timeout(Duration(minutes:3)));
}
