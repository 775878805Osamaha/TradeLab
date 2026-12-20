// Policy preflight for the named project's synthetic preview only.
// Does not authenticate, deploy, read credentials, or verify a runtime.
const projectId='prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm';
const protectedModes=new Set(['all','all_except_custom_domains','preview']);
const vercelGenerated=/^tradelab-ctrader-preview(?:-ro)?-[a-z0-9]+-775878805osamaha\.vercel\.app$/;
const externalConfig=/^(?:PREVIEW_CTRADER_|CTRADER_|REDIS_|KV_|UPSTASH_|WEBAUTHN_|VERCEL_AUTOMATION_BYPASS_SECRET)[A-Z0-9_]*$/;

export function qualifyOwnerProtectedPreview(snapshot){
  const {project,deployment,environment,syntheticFixtureSourceVerified}=snapshot??{};
  const checks={
    namedProject:project?.id===projectId&&deployment?.projectId===projectId,
    generatedPreviewOnly: deployment?.target===null&&typeof deployment.url==='string'&&
      vercelGenerated.test(deployment.url)&&Array.isArray(deployment.alias)&&deployment.alias.length===0,
    ssoProtected:project?.ssoProtection?.enabled===true&&
      protectedModes.has(project.ssoProtection.deploymentType),
    isolatedConfiguration:environment?.inventoryComplete===true&&environment?.hiddenPreviewKeyCount===0&&
      Array.isArray(environment.previewNames)&&environment.previewNames.length<=256&&
      environment.previewNames.every(name=>typeof name==='string'&&/^[A-Za-z_][A-Za-z0-9_]{0,127}$/.test(name)&&
        !externalConfig.test(name.toUpperCase())),
    reviewedFixtureOnly:syntheticFixtureSourceVerified===true,
  };
  return {checks,previewPolicyQualified:Object.values(checks).every(Boolean),
    ownerOAuthQualified:false,productionQualified:false};
}
