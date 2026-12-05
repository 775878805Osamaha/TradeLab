// One read-only snapshot. Even if a broker event or deadline arrives before
// subscription acknowledgement, release the eventual subscription exactly once.
export function getSpot(channel,id,access,symbol,{timeoutMs=16000}={}) {
  return new Promise((resolve,reject)=>{
    let finished=false,unsubscribe=null,acknowledged=false;
    let bid=null,ask=null,lastTimestamp=null;
    const cleanup=()=>{
      const release=unsubscribe;
      unsubscribe=null;
      if(release)release();
    };
    const finish=(error,quote)=>{
      if(finished)return;
      finished=true;
      clearTimeout(timer);
      try{cleanup();}catch{/* cleanup cannot change the verified result */}
      if(error)reject(error);else resolve(quote);
    };
    const timer=setTimeout(()=>finish(Error('quote_timeout')),timeoutMs);
    const publish=()=>{
      if(finished||!acknowledged)return;
      if(Number.isFinite(bid)&&Number.isFinite(ask)&&bid>0&&ask>=bid&&
        Number.isSafeInteger(lastTimestamp)&&lastTimestamp>0){
        finish(null,{bid,ask,timestamp:lastTimestamp});
      }
    };
    const callback=p=>{
      if(finished)return;
      if(p.bid!=null)bid=Number(p.bid);
      if(p.ask!=null)ask=Number(p.ask);
      if(p.timestamp!=null)lastTimestamp=Number(p.timestamp);
      publish();
    };
    Promise.resolve().then(()=>channel.subscribe(id,access,symbol,callback))
      .then(release=>{
        unsubscribe=release;
        if(finished){cleanup();return;}
        acknowledged=true;
        publish();
      }).catch(error=>finish(error));
  });
}
