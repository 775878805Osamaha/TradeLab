import 'dart:math' as math;
import 'pine_broker_emulator.dart';

/// Explicit point size, independent of price tick and currency P&L.
/// Closed-trade drawdown (not intrabar equity drawdown).
final class PineStrategyMetrics {
  const PineStrategyMetrics(this.netPoints,this.wins,this.losses,this.breakeven,this.profitFactor,this.maxClosedDrawdown);
  final double netPoints,maxClosedDrawdown;
  final int wins,losses,breakeven;
  final double? profitFactor;
  double get winRate=>wins+losses==0?0:100*wins/(wins+losses);
  static PineStrategyMetrics from(List<PineBrokerTrade> trades,double pointSize){
    if(!pointSize.isFinite||pointSize<=0)throw ArgumentError('Explicit positive point size required');
    double net=0,win=0,loss=0,peak=0,dd=0;int wins=0,losses=0,be=0;
    for(final t in trades){
      final pts=(t.exitPrice-t.entryPrice)*t.size.sign/pointSize;
      if(pts>0){wins++;win+=pts;}else if(pts<0){losses++;loss-=pts;}else{be++;}
      net+=pts;peak=math.max(peak,net);dd=math.max(dd,peak-net);
    }
    return PineStrategyMetrics(net,wins,losses,be,loss>0?win/loss:win>0?double.infinity:null,dd);
  }
}
