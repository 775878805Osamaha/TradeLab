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
