// cTrader wire prices are integers in 1/100000 units. Never merge one
// generation's stale side with a quote from a new subscription.
const pos = x => Number.isSafeInteger(x)&&x>0;
export function createSpotObservation({account,symbol,digits,now=Date.now,staleMs=2000}) {
  if(!pos(account)||!pos(symbol)||!Number.isInteger(digits)||digits<0||digits>10||
     !pos(staleMs)||staleMs>10000)throw Error('invalid_spot_scope');
  let last=0,bid,ask,bt=0,at=0;
  return function receive(packet) {
    const t=packet?.timestamp,current=now();
    if(String(packet?.ctidTraderAccountId)!==String(account)||String(packet?.symbolId)!==String(symbol)||
       !pos(t)||t<last||t>current||current-t>staleMs ||
       (packet.bid!=null&&!pos(packet.bid))||(packet.ask!=null&&!pos(packet.ask))||
       (packet.bid==null&&packet.ask==null))return null;
    last=t;
    if(packet.bid!=null){bid=packet.bid;bt=t;}
    if(packet.ask!=null){ask=packet.ask;at=t;}
    if(current-bt>staleMs||current-at>staleMs||bid>ask)return null;
    const scale=x=>Number((x/100000).toFixed(digits));
    const b=scale(bid),a=scale(ask);
    return {provider:'ctrader',symbol,timestamp:t,bid:b,ask:a,spread:Number((a-b).toFixed(digits))};
  };
}
