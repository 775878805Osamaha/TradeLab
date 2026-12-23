"""Local synthetic origin, virtual authenticator, no provider or real account."""
from pathlib import Path
from playwright.sync_api import sync_playwright
rp = 'tradelab-ctrader-preview-ro.vercel.app'
origin = 'https://' + rp
js = Path(__file__).with_name('enroll-browser.mjs').read_text()
with sync_playwright() as pw:
    browser = pw.chromium.launch(args=['--disable-background-networking'])
    ctx = browser.new_context(service_workers='block',offline=True)
    ctx.route('**/*',lambda r:r.fulfill(content_type='text/html',body='<button id="go">start</button>') if r.request.url == origin+'/' else r.abort())
    page=ctx.new_page()
    page.goto(origin)
    c=ctx.new_cdp_session(page)
    c.send('WebAuthn.enable')
    c.send('WebAuthn.addVirtualAuthenticator',{'options':dict(protocol='ctap2',transport='internal',hasResidentKey=True,hasUserVerification=True,isUserVerified=True,automaticPresenceSimulation=True)})
    page.add_script_tag(type='module',content=js+'\nwindow.factory=enrollmentUI;')
    page.wait_for_function('!!window.factory')
    for mode in ('ok','wrong_rp','no_uv','wrong_id','denied'):
        page.evaluate("""mode=>{
          const rp=location.hostname, nonce=()=>btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32)))).replaceAll('+','-').replaceAll('/','_').slice(0,43);
          let id;
          window.calls=0;
          window.ui=factory({
            begin:()=>({handle:nonce(),options:{challenge:nonce(),timeout:120000,
              rp:{id:mode==='wrong_rp'?'wrong.invalid':rp,name:'TradeLab'},
              user:{id:nonce(),name:'tradelab-owner',displayName:'Test'},attestation:'none',
              pubKeyCredParams:[{type:'public-key',alg:-7}],
              authenticatorSelection:{residentKey:'required',userVerification:mode==='no_uv'?'preferred':'required'}}}),
            register:({response:r})=>{
              if(!r.response.attestationObject) throw Error();
              id=r.id;
              return {handle:nonce(),options:{challenge:nonce(),timeout:120000,rpId:rp,userVerification:'required',
                allowCredentials:[{type:'public-key',id:mode==='wrong_id'?nonce():id}]}};
            },
            prove:({response:r})=>{window.calls++;return mode!=='denied'&&r.id===id&&!!r.response.signature;}
          });
          window.result='';
          document.querySelector('button').onclick=async()=>window.result=await ui.create();
        }""",mode)
        page.click('button')
        page.wait_for_function('!!window.result',timeout=8000)
        if mode in ('ok','denied'):
            assert page.evaluate('result')=='proof_required',mode
            page.evaluate("()=>{window.result='';document.querySelector('button').onclick=async()=>window.result=await ui.prove()}")
            page.click('button')
            page.wait_for_function('!!window.result',timeout=8000)
            assert page.evaluate('result')==('verified' if mode=='ok' else 'unconfirmed')
            assert page.evaluate("ui.prove().then(()=>false,()=>true)") and page.evaluate('calls')==1
        else:
            assert page.evaluate('result')=='stopped' and not page.evaluate('calls')
        print(mode,'PASS')
    browser.close()
