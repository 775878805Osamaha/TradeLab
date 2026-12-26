import {createOwnerConnectBrowser}
  from '../preview-ctrader-host/read-data/owner-connect-browser.mjs';

export function createOwnerConnectBrowserFixture(ports={}){
  const browser=createOwnerConnectBrowser({...ports,clientId:'46509_fixture'});
  if(!browser)return null;
  return Object.freeze({cancel:browser.cancel,async run(){
    const result=await browser.run();
    return result.status==='verified'?{...result,status:'verified_fixture'}:result;
  }});
}
