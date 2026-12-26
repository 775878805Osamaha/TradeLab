import {strict as assert} from 'node:assert';
import {test} from 'node:test';
import {qualifyOwnerProtectedPreview as qualify} from './qualify-owner-protected-preview.mjs';

const id='prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm';
function snapshot(){
  return {
    project:{id,ssoProtection:{enabled:true,deploymentType:'all_except_custom_domains'}},
    deployment:{projectId:id,target:null,url:'tradelab-ctrader-preview-test-775878805osamaha.vercel.app',alias:[]},
    environment:{inventoryComplete:true,hiddenPreviewKeyCount:0,previewNames:['LAB_PREVIEW_FIXTURE']},
    syntheticFixtureSourceVerified:true,
  };
}
test('qualified preview policy never implies OAuth or production readiness',()=>{
  const result=qualify(snapshot());
  assert.equal(result.previewPolicyQualified,true);
  assert.equal(result.ownerOAuthQualified,false);
  assert.equal(result.productionQualified,false);
});
test('deny unqualified source and fail closed on unknown preview settings',()=>{
  const s=snapshot();
  assert.equal(qualify({...s,syntheticFixtureSourceVerified:false}).previewPolicyQualified,false);
  for(const env of [{hiddenPreviewKeyCount:1},{hiddenPreviewKeyCount:undefined},{inventoryComplete:false},
      {previewNames:['PREVIEW_CTRADER_CLIENT_ID']},{previewNames:['redis_url']},
      {previewNames:['VERCEL_AUTOMATION_BYPASS_SECRET']}]){
    assert.equal(qualify({...s,environment:{...s.environment,...env}}).previewPolicyQualified,false);
  }
});
test('deny missing protection, production target, aliases and unrelated projects',()=>{
  const s=snapshot();
  assert.equal(qualify({...s,project:{...s.project,ssoProtection:{enabled:false}}}).previewPolicyQualified,false);
  for(const deployment of [{target:'production'},{target:undefined},{alias:['public.example']},
      {url:'tradelab-ctrader-preview-ro.vercel.app'},{projectId:'prj_other'}]){
    assert.equal(qualify({...s,deployment:{...s.deployment,...deployment}}).previewPolicyQualified,false);
  }
});
