import 'pine_runtime_core.dart';

/// The general engine can live across user pauses in Replay. The inherited
/// budget's step, history and storage caps stay identical; only measure
/// time actually spent executing bars, rather than idle wall time.
/// Standalone legacy PineRuntimeBudget is deliberately unchanged.
final class PineActiveRuntimeBudget extends PineRuntimeBudget {
  PineActiveRuntimeBudget(PineRuntimeLimits limits):super(limits);
  final Stopwatch _active=Stopwatch();
  Duration get activeElapsed=>_active.elapsed;
  void startWork(){
    if(_active.isRunning)throw StateError('Nested general Pine work window');
    _active.start();
  }
  void pauseWork()=>_active.stop();
  @override void checkTime(){
    if(_active.elapsed>=limits.timeout){
      throw const PineRuntimeException('timeout','Pine execution deadline exceeded');
    }
  }
  @override void stop(){_active.stop();super.stop();}
}
