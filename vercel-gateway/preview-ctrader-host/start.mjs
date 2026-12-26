// Standalone preview process. Never import this entry point in production API.
import { createServer } from 'node:http';
import { createPreviewCTraderHandler } from './host.mjs';
import { redisClaimOnce, createStrictBrokerPorts } from './services.mjs';

const wanted = process.env.PREVIEW_CTRADER_ENABLE === 'true';
let handler = createPreviewCTraderHandler({enabled:false});
if (wanted) {
  try {
    const config = {
      enabled:true,
      origin:process.env.PREVIEW_CTRADER_ORIGIN,
      registeredApplicationId:process.env.PREVIEW_CTRADER_REGISTERED_APPLICATION_ID,
      registeredCallback:process.env.PREVIEW_CTRADER_REGISTERED_CALLBACK,
      productionOrigin:process.env.PREVIEW_CTRADER_PRODUCTION_ORIGIN,
      originVerified:process.env.PREVIEW_CTRADER_ORIGIN_VERIFIED === 'true',
      signerVerified:process.env.PREVIEW_CTRADER_SIGNER_VERIFIED === 'true',
      providerVerified:process.env.PREVIEW_CTRADER_PROVIDER_VERIFIED === 'true',
      signer:process.env.PREVIEW_CTRADER_ANDROID_CERT_SHA256,
      clientId:process.env.PREVIEW_CTRADER_CLIENT_ID,
      productionClientId:process.env.PREVIEW_CTRADER_PRODUCTION_CLIENT_ID,
      encryptionSalt:process.env.PREVIEW_CTRADER_ENCRYPTION_SALT,
      brokerSecret:process.env.PREVIEW_CTRADER_CLIENT_SECRET,
    };
    const claimOnce = redisClaimOnce({
      origin:process.env.PREVIEW_CTRADER_REDIS_ORIGIN,
      token:process.env.PREVIEW_CTRADER_REDIS_TOKEN,
    });
    const { CTraderGateway } = await import('../ctrader.mjs');
    const upstream = new CTraderGateway(config.clientId,config.brokerSecret);
    handler = createPreviewCTraderHandler(config,{
      claimOnce,...createStrictBrokerPorts({upstream,clientId:config.clientId,clientSecret:config.brokerSecret}),
    });
  } catch {
    // No raw env values, account material or provider URLs in logs.
    console.error('TradeLab cTrader Preview configuration rejected. OAuth disabled.');
  }
}
const port = Number(process.env.PORT ?? 8080);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('invalid_listen_port');
const server = createServer({maxHeaderSize:8192,requestTimeout:20000,headersTimeout:8000},handler);
server.listen(port,process.env.PREVIEW_CTRADER_BIND ?? '127.0.0.1');
