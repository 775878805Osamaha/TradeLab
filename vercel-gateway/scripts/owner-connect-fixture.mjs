// Private, unbundled test composition. It can only return a fixture client ID.
import {createOwnerConnectTransport}
  from '../preview-ctrader-host/read-data/owner-connect-transport.mjs';

export function createPrivateOwnerConnectFixture({proof,flow,qualifiedFixture,authorizeBrowser}={}){
  return createOwnerConnectTransport({proof,flow,clientId:'46509_fixture',
    isQualified:qualifiedFixture,authorizeBrowser});
}
