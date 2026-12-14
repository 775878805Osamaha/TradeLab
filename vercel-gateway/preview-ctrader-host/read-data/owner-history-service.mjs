import {createHmac,timingSafeEqual} from 'node:crypto';
const valid=s=>typeof s==='string'&&/^[A-Za-z0-9_-]{1,100}$/.test(s);
const handleOk=s=>typeof s==='string'&&/^[A-Za-z0-9_-]{43}$/.test(s);

// No routes are installed here. Accept only an authenticated owner identity
// from the isolated host, not an identity supplied by an HTTP caller.
export function createOwnerHistoryService({authorizeOwner,bindingKey,market,journal}){
  if(!Buffer.isBuffer(bindingKey)||bindingKey.length!==32)throw Error('binding_key_required');
  const key=Buffer.from(bindingKey);
  const sign=(owner,lease,account,ends)=>createHmac('sha256',key)
    .update(JSON.stringify(['ctrader.demo.owner.binding.v1',owner,lease,account,ends])).digest('base64url');
  async function ownerOf(context){
    const owner=await authorizeOwner(context);
    if(!valid(owner))throw Error('owner_required');
    return owner;
  }
  async function admitted(context,binding){
    const owner=await ownerOf(context);
    const {lease,account,ends,signature}=binding??{};
    if(!handleOk(lease)||!handleOk(signature)||!Number.isSafeInteger(account)||account<1||
       !Number.isSafeInteger(ends)||ends<=Date.now()||
       !timingSafeEqual(Buffer.from(signature),Buffer.from(sign(owner,lease,account,ends))))
      throw Error('owner_session_mismatch');
    return {owner,lease,account};
  }
  return {
    // Invoke only after the dedicated verified OAuth flow has issued the lease.
    async bindAfterExchange(context,{sessionId,expires},brokerAccount){
      const owner=await ownerOf(context);
      if(!handleOk(sessionId)||!Number.isSafeInteger(brokerAccount)||brokerAccount<1||
        !Number.isSafeInteger(expires)||expires<=Date.now())throw Error('invalid_grant_binding');
      return {lease:sessionId,account:brokerAccount,ends:expires,signature:sign(owner,sessionId,brokerAccount,expires)};
    },
    async revoke(context,binding){const {lease}=await admitted(context,binding);return market.revokeSession(lease);},
    async symbols(context,binding){const {lease}=await admitted(context,binding);return market.symbols(lease);},
    async historyStep(context,binding,{symbol,period,from,to},signal){
      const {owner,lease,account}=await admitted(context,binding);
      const scope={owner,account,symbol,period};
      signal?.throwIfAborted();
      const run=journal.start(scope,from,to);
      if(run.cursor===null)return {status:run.status,cursor:null};
      const page=await market.historyPage(lease,{symbol,period,from:run.workStart??from,to:run.cursor},signal);
      signal?.throwIfAborted();
      await market.assertSessionActive(lease);
      return journal.commit(scope,run.cursor,page);
    },
    async gaps(context,binding,{symbol,period,from,to,limit}){
      const {owner,lease,account}=await admitted(context,binding);
      await market.assertSessionActive(lease);
      return journal.gaps({owner,account,symbol,period},{from,to,limit});
    },
    async readClosed(context,binding,{symbol,period,from,to,limit}){
      const {owner,lease,account}=await admitted(context,binding);
      await market.assertSessionActive(lease);
      return journal.rows({owner,account,symbol,period},{from,to,limit});
    },
  };
}
