// Binding validation is separate from proof of ACL enforcement.
export function previewStorage(env){
  const origin=env.TL_EP39_PREVIEW_B_REDIS_URL,token=env.TL_EP39_PREVIEW_B_REDIS_TOKEN;
  if(env.VERCEL_ENV!=='preview'||env.VERCEL_PROJECT_ID!=='prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm'||
     env.TL_EP39_PREVIEW_B_STORAGE!=='shared-restricted')throw Error('not_configured');
  if(typeof origin!=='string'||!/^https:\/\/[a-z0-9-]+\.upstash\.io$/.test(origin)||
     typeof token!=='string'||!/^[-A-Za-z0-9_+/=]{16,2048}$/.test(token)||
     Object.keys(env).some(k=>/^(?:KV_REST_API_(?:READ_ONLY_)?TOKEN|REDIS_URL|KV_URL|UPSTASH_REDIS_REST_(?:READ_ONLY_)?TOKEN|PREVIEW_CTRADER_OWNER_.*_KEY_B64)$/.test(k)))
    throw Error('invalid_binding');
  return Object.freeze({origin,token,partition:'ep39-preview-b'});
}
