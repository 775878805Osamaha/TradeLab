"""Offline screen and WebAuthn UI check with a virtual Chromium authenticator.

A synthetic owner gate serves the real document and CSP. Browser replies below
only exercise the UI contract. The Node tests cover server authority checks.
"""
import json
import os
from pathlib import Path
import secrets
import subprocess

from playwright.sync_api import sync_playwright


HOST = "tradelab-ctrader-preview-ro.vercel.app"
URL = "https://" + HOST + "/auth/ctrader/ep40/enroll"
DOCUMENT = """
import {createEp40Enrollment} from './ep40-enrollment.mjs';
import {randomBytes, createHash} from 'node:crypto';
const id=()=>randomBytes(32).toString('base64url');
const sessionId=id(), pin={owner:'fixture',account:42,demo:true,permission:'SCOPE_VIEW',
  installation:id(),release:'a'.repeat(40),authorizationEpoch:id(),expires:Date.now()+90000};
const ports={authority:pin,sessionId,stageCommand(){},acceptBegin(){},
  authenticate:async()=>({...pin,operator:{},sessionId,ownerVerified:true,demoVerified:true,
    installationVerified:true,inventoryVerified:true,intent:'first_enrollment',leaseVersion:id(),
    pairDigest:id(),appChallenge:id()}),
  custody:{registrationReservation:async()=>({...pin,state:'initial_reserved',
    browserDigest:createHash('sha256').update(sessionId).digest('base64url')})}};
const page=createEp40Enrollment({enabled:true,device:{registration(){}},resolveOwner:async()=>ports});
const result=await page(new Request(process.argv[1],{headers:{
  cookie:'fixture=1','sec-fetch-mode':'navigate','sec-fetch-site':'none',
  'sec-fetch-dest':'document','accept-language':process.argv[2]}}));
if(!result.ok) throw Error('document denied');
console.log(JSON.stringify({headers:Object.fromEntries(result.headers),body:await result.text()}));
"""


def exercise(browser, lang, allow):
    reply = json.loads(subprocess.check_output(
        ["node", "--input-type=module", "-e", DOCUMENT, URL, lang],
        cwd=Path(__file__).resolve().parent))
    ctx = browser.new_context(offline=True, service_workers="block", viewport={"width": 360, "height": 760})
    page = ctx.new_page()
    cdp = ctx.new_cdp_session(page)
    cdp.send("WebAuthn.enable")
    cdp.send("WebAuthn.addVirtualAuthenticator", {"options": dict(
        protocol="ctap2", transport="internal", hasResidentKey=True, hasUserVerification=True,
        isUserVerified=True, automaticPresenceSimulation=True)})
    pair, first, second = [secrets.token_urlsafe(32) for _ in range(3)]
    paths = []
    created = []

    def intercept(route):
        req = route.request
        url = req.url.split("#")[0]
        if url == URL and req.method == "GET":
            return route.fulfill(**reply)
        if req.method != "POST" or url not in [URL + "/" + s for s in ("begin", "register", "prove")]:
            return route.abort()
        assert req.frame == page.main_frame and req.frame.url == URL
        assert req.all_headers().get("origin") == "https://" + HOST
        assert not req.all_headers().get("referer")
        data = req.post_data_json
        assert data["pair"] == pair and set(data) == {"body", "pair"}
        step, body = url.rsplit("/", 1)[-1], data["body"]
        paths.append(step)
        if step == "begin":
            assert body == {}
            return route.fulfill(json=dict(handle=first, options=dict(
                rp=dict(id=HOST, name="TradeLab"), challenge=secrets.token_urlsafe(32), timeout=90000,
                user=dict(id=secrets.token_urlsafe(32), name="tradelab-owner", displayName="Fixture"),
                pubKeyCredParams=[dict(type="public-key", alg=-7)], attestation="none",
                authenticatorSelection=dict(residentKey="required", userVerification="required"))))
        credential = body["response"]
        if step == "register":
            assert body["handle"] == first and credential["response"]["attestationObject"]
            created.append(credential["id"])
            return route.fulfill(json=dict(handle=second, options=dict(
                rpId=HOST, challenge=secrets.token_urlsafe(32), timeout=90000, userVerification="required",
                allowCredentials=[dict(type="public-key", id=created[0])])))
        assert body["handle"] == second and credential["id"] == created[0] and credential["response"]["signature"]
        return route.fulfill(json=True) if allow else route.fulfill(status=404, body="")

    ctx.route("**/*", intercept)
    page.goto(URL + "#handle=" + pair)
    page.locator("#action:enabled").wait_for(timeout=8000)
    assert page.url == URL and not paths
    assert page.locator("html").get_attribute("dir") == ("rtl" if lang == "ar" else "ltr")
    page.click("#action")
    page.locator("#action:enabled").wait_for(timeout=8000)
    assert paths == ["begin", "register"]
    page.click("#action")
    expected = ("تم التحقق" if allow else "لم يتأكد") if lang == "ar" else (
        "Passkey verified" if allow else "Enrollment is unconfirmed")
    page.locator("#status").filter(has_text=expected).wait_for(timeout=8000)
    assert paths == ["begin", "register", "prove"] and page.locator("#action").is_disabled()
    assert pair not in page.content() and page.url == URL
    assert page.locator("html").evaluate("(e)=>e.scrollWidth<=e.clientWidth")
    ctx.close()
    print(lang, "verified" if allow else "unconfirmed", "PASS")


if __name__ == "__main__":
    with sync_playwright() as pw:
        chrome = pw.chromium.launch(executable_path=os.getenv("TRADELAB_TEST_CHROMIUM"),
                                    args=["--disable-background-networking"])
        for language in ("ar", "en"):
            for ok in (True, False):
                exercise(chrome, language, ok)
        chrome.close()
