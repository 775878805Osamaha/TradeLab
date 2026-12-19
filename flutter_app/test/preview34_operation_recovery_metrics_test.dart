import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview_operation_metrics.dart';

void main() {
  test('only requested bounded recovery times enter the scoped receipt', () async {
    final metrics = PreviewOperationMetrics();
    metrics.recordBinanceSequenceRecovery(1777);
    expect(metrics.snapshot()['binance_sequence_recovery'], isNull);
    metrics.setRecording(true);
    metrics.recordBinanceSequenceRecovery(-1);
    metrics.recordBinanceSequenceRecovery(125001);
    expect(metrics.snapshot()['binance_sequence_recovery'], isNull);
    await Future<void>.delayed(const Duration(milliseconds: 8));
    metrics.recordBinanceSequenceRecovery(1);
    final checked = metrics.snapshot()['binance_sequence_recovery'] as Map;
    expect(checked['completed'], 1);
    expect(checked['p50'], 1000);
    expect(checked['at_least_one_second'], 0);
    metrics.setRecording(false);
    metrics.recordBinanceSequenceRecovery(100);
    expect(metrics.snapshot()['binance_sequence_recovery'], checked);
    metrics.setRecording(true);
    expect(metrics.snapshot()['binance_sequence_recovery'], isNull);
  });
}
