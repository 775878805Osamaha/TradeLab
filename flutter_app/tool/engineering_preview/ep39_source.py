"""Rehearse the integrated EP39 host in a disposable generated project only."""
import json
from pathlib import Path
from xml.etree import ElementTree as ET

import ep39_lock
import preview_ctrader_android as broker

LABEL = 'TradeLab Engineering Preview 39'
BUILD = 590001
ARM64_OFFSET = 2000
# Public certificate digest printed by apksigner in run 50635332235, job 156243171630.
EP38_CERT = '7cbca427e30f209d05bd20d1b1ffa5ab475c2fcf6866596eb440e2110a9d4468'


NOTICE_PIN = '8ca29e068eb7586f8816d1d6c39d4379f0bc9ef325a0b0217abdd2bcdda7d144'


def stage_notices(app):
    name = 'THIRD-PARTY-NOTICES.zip'
    source = ep39_lock.EVIDENCE / name
    if source.is_symlink() or ep39_lock.digest(source) != NOTICE_PIN:
        raise ValueError('unreviewed notice candidate')
    assets = app / 'src/main/assets'
    if assets.resolve() != assets.absolute():
        raise ValueError('redirected assets')
    assets.mkdir(parents=True, exist_ok=True)
    target = assets / name
    with target.open('xb') as dest:
        dest.write(source.read_bytes())
    if ep39_lock.digest(target) != NOTICE_PIN:
        raise ValueError('staged notice drift')
    return target


def stage(root, out):
    ep39_lock.verify(out)
    app = root / "android/app"
    ep39_lock.check_lock(app / "gradle.lockfile")
    if (ep39_lock.digest(root / 'pubspec.yaml') != ep39_lock.PUBSPEC or
            ep39_lock.digest(root / 'pubspec.lock') != ep39_lock.PUBLOCK or
            broker.REGISTERED_VERCEL_SIGNER.replace(':','').lower() != EP38_CERT or
            BUILD + ARM64_OFFSET <= broker.EP38_ARM64_CODE):
        raise ValueError('registration, build number or dependency mismatch')
    manifest = app / 'src/main/AndroidManifest.xml'
    tag = broker.TAG
    origin = "https://" + broker.REGISTERED_VERCEL_HOST
    public = broker.prepare(root, origin, broker.REGISTERED_VERCEL_SIGNER)
    node = ET.parse(manifest).getroot().find('application')
    services = {s.get(tag+'name').split('.')[-1]: (s.get(tag+'process'), s.get(tag+'exported'))
                for s in node.findall('service')}
    links = node.findall('.//intent-filter/data')
    config = app / 'build.gradle.kts'
    text = broker.one(config.read_text(), '    buildTypes {', '''    buildTypes {
        getByName("profile").apply {
            signingConfig = signingConfigs.getByName("brokerPreview")
            isDebuggable = false
        }''')
    if (len(services) != 2 or len(node.findall('service')) != 2 or services != {
            'PreviewFullReplayService': (':full_replay', 'false'),
            'PreviewQuantResearchService': (':quant_research', 'false')}
            or node.get(tag+'label') != LABEL
            or any(node.get(tag+k) != 'false' for k in ('usesCleartextTraffic','allowBackup'))
            or public['package'] != 'com.tradelab.integratedpreview.ctrader'
            or public['scope'] != 'accounts' or len(links) != 1
            or links[0].get(tag+'host') != broker.REGISTERED_VERCEL_HOST
            or links[0].get(tag+'path') != broker.RETURN_PATH or links[0].get(tag+'scheme') != 'https'
            or text.count('signingConfigs.getByName("brokerPreview")') != 2
            or 'getByName("debug")' in text or text.count('applicationId = "'+public['package']+'"') != 1):
        raise ValueError('EP39 template differs from the reviewed contract')
    stage_notices(app)
    config.write_text(text)
    (out / 'host.json').write_text(json.dumps({
        'scope':'generated profile source after dependency resolution, without signing',
        'label':LABEL, 'package':public['package'], 'ep38_signer_sha256':EP38_CERT,
        'flutter_build':BUILD, 'expected_arm64_version_code':BUILD+ARM64_OFFSET,
        'services':services, 'scope_requested':public['scope'], 'app_link':public['android_return_uri'],
        'signed':False, 'device_tested':False}, indent=2)+'\n')


if __name__ == '__main__':
    import sys
    stage(Path(sys.argv[1]), Path(sys.argv[2]))
