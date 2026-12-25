"""Offline WebAuthn to real registrar to ephemeral Redis. No public route."""
import json
import os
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
print('Virtual enrollment, runtime verification, replay denial and permanent retirement PASS')
print('Lost installation acknowledgement, read-only reconciliation and retirement PASS')
