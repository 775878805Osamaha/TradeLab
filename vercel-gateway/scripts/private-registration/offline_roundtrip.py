"""Offline WebAuthn to real registrar to ephemeral Redis. No public route."""
import json
import os
import re
import secrets
import socket
from pathlib import Path
from subprocess import Popen, PIPE
from tempfile import TemporaryDirectory
from time import sleep
from playwright.sync_api import sync_playwright

here = Path(__file__).resolve().parent
# Preserve argv[0] for Debian's multicall redis-server symlink.
server = Path(os.environ["TRADELAB_REDIS_FIXTURE_BINARY"]).absolute()
origin = 'https://tradelab-ctrader-preview-ro.vercel.app'


def exercise_resume(ctx, page, call):
    # Fulfill only offline requests. A redirect to any other host fails.
    init = call('resume-init')
    start = origin + '/auth/ctrader/preview34/owner-connect'
    end = origin + '/tradelab-preview34/ctrader-return'
    ctx.add_cookies([dict(name='__Host-tl-owner', value=init['cookie'], url=origin + '/',
                          secure=True, httpOnly=True, sameSite='Strict')])
    paths = []

    def serve(route):
        req = route.request
        url = req.url.split('#')[0]
        if url == end:
            paths.append('return')
            return route.fulfill(content_type='text/html', body='<p>Offline return</p>')
        if url not in [start, start + '/options', start + '/verify']:
            if req.is_navigation_request():
                paths.append('unexpected')
            return route.abort()
        suffix = url[len(start):]
        paths.append(suffix)
        allowed = {'cookie', 'origin', 'sec-fetch-site', 'content-type'}
        headers = {k: v for k, v in req.all_headers().items() if k in allowed}
        if req.method == 'POST':
            # Chromium intercepts requests before final Fetch Metadata headers.
            # Model that header only after checking the exact initiating frame,
            # target, method, document origin and browser-provided Origin.
            assert req.frame == page.main_frame and req.frame.url == start
            assert req.url in [start + '/options', start + '/verify']
            assert headers.get('origin') == origin and req.resource_type == 'fetch'
            assert headers.setdefault('sec-fetch-site', 'same-origin') == 'same-origin'
        reply = call('resume-http', dict(method=req.method, suffix=suffix, headers=headers, body=req.post_data))
        return route.fulfill(**reply)

    page.route('**/*', serve)
    page.goto(start + '#challenge=' + init['challenge'])
    # Never evaluate a string predicate under the production nonce CSP.
    # Observe real navigation and parse the fragment outside the page.
    page.locator('#continue:enabled').wait_for(timeout=8000)
    if page.url != start:
        raise RuntimeError('owner challenge not cleared')
    page.click('#continue')
    page.wait_for_url(lambda url: url.split('#')[0] == end, timeout=10000)
    assert paths == ['', '/options', '/verify', 'return'], paths
    ticket = re.fullmatch(re.escape(end) + r'#data_ticket=([a-zA-Z0-9_-]{43})', page.url)
    if not ticket or call('resume-accept', ticket.group(1)) is not True:
        raise RuntimeError('handoff unavailable')


def exercise(node, mode):
    def call(step, body=None):
        print(json.dumps(dict(step=step, body=body)), file=node.stdin, flush=True)
        return json.loads(node.stdout.readline())

    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.getenv('TRADELAB_TEST_CHROMIUM'), args=['--disable-background-networking'])
        ctx = browser.new_context(offline=True, service_workers='block')
        ctx.route('**/*', lambda r: r.fulfill(content_type='text/html', body='<button>Go</button>')
                  if r.request.url == origin + '/' else r.abort())
        page = ctx.new_page()
        page.goto(origin)
        cdp = ctx.new_cdp_session(page)
        cdp.send('WebAuthn.enable')
        cdp.send('WebAuthn.addVirtualAuthenticator', {'options': dict(
            protocol='ctap2', transport='internal', hasResidentKey=True,
            hasUserVerification=True, isUserVerified=True, automaticPresenceSimulation=True)})
        page.expose_function('rpc', call)
        page.add_script_tag(type='module', content=(here/'enroll-browser.mjs').read_text()+"""
          window.ui=enrollmentUI({begin:()=>rpc('begin'),
            register:data=>rpc('register',data), prove:data=>rpc('prove',data)});
        """)
        page.wait_for_function('!!window.ui')
        for step, expected in [('create', 'proof_required'), ('prove', 'unconfirmed' if mode == 'loss' else 'verified')]:
            page.evaluate("""step=>{
              window.result='';
              document.querySelector('button').onclick=async()=>window.result=await ui[step]();
            }""", step)
            page.click('button')
            page.wait_for_function('!!window.result', timeout=8000)
            assert page.evaluate('result') == expected, step
        if mode == 'normal':
            exercise_resume(ctx, page, call)
            page.unroute('**/*')
            page.goto(origin)
        page.evaluate("""()=>{
          window.result=false;
          document.querySelector('button').onclick=async()=>{
            const publicKey=PublicKeyCredential.parseRequestOptionsFromJSON(await rpc('options'));
            const assertion=await navigator.credentials.get({publicKey});
            window.result=await rpc('verify',assertion.toJSON());
          };
        }""")
        page.click('button')
        page.wait_for_function('window.result===true', timeout=8000)
        browser.close()


with TemporaryDirectory() as directory:
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        port = str(listener.getsockname()[1])
    password = secrets.token_hex(32)
    with Popen([server, '--port', port, '--bind', '127.0.0.1', '--requirepass', password,
                '--dir', directory, '--save', '', '--appendonly', 'no']) as redis:
        try:
            for _ in range(100):
                with socket.socket() as probe:
                    if probe.connect_ex(('127.0.0.1', int(port))) == 0:
                        break
                sleep(.02)
            assert redis.poll() is None
            for mode in ('normal', 'loss'):
                with Popen(['node', here/'offline-registrar.mjs', server.with_name('redis-cli'), port, mode],
                           env={'PATH': os.environ['PATH'], 'REDISCLI_AUTH': password},
                           stdin=PIPE, stdout=PIPE, text=True) as node:
                    try:
                        exercise(node, mode)
                    finally:
                        node.stdin.close()
                    assert node.wait(timeout=5) == 0
        finally:
            redis.terminate()
print('Offline Chromium UV, fixed App Link, single redemption and no provider redirect PASS')
print('Virtual enrollment, runtime verification, replay denial and permanent retirement PASS')
print('Lost installation acknowledgement, read-only reconciliation and retirement PASS')
