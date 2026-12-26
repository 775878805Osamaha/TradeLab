// Request bodies can stop mid-chunk. Cancelling the reader wakes a pending
// read even when the sender never closes the stream. Never log the payload.
export async function readEp40Json(request,signal,maxBytes){
  const requireBody=ok=>{if(!ok)throw Error('invalid_request_body');};
  requireBody(request.body&&Number.isSafeInteger(maxBytes)&&maxBytes>0&&maxBytes<=36000);
  const reader=request.body.getReader();
  const cancel=()=>{void reader.cancel().catch(()=>{});};
  signal.addEventListener('abort',cancel,{once:true});
  try{
    signal.throwIfAborted();
    const length=request.headers.get('content-length');
    requireBody(length===null||(/^[1-9][0-9]{0,4}$/.test(length)&&Number(length)<=maxBytes));
    const bytes=new Uint8Array(length===null?maxBytes:Number(length));
    let filled=0;
    for(;;){
      const {done,value}=await reader.read();
      signal.throwIfAborted();
      if(done)break;
      requireBody(value instanceof Uint8Array&&value.length>0&&value.length<=bytes.length-filled);
      bytes.set(value,filled);
      filled+=value.length;
    }
    requireBody(filled>0&&(length===null||filled===bytes.length));
    return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes.subarray(0,filled)));
  }finally{
    signal.removeEventListener('abort',cancel);
    cancel();
    reader.releaseLock();
  }
}
