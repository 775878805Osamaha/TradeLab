"""Offline host source rehearsal only. Never calls Gradle, signs or builds."""
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch
from xml.etree import ElementTree as ET

APP = Path(__file__).resolve().parents[3] / "flutter_app"
sys.path.insert(0, str(APP / "tool/engineering_preview"))
import ep39_profile
import prepare
import preview_ctrader_android as broker


def rehearse(root):
    main = root / "android/app/src/main"
    kotlin = main / "kotlin/com/example/tradelab_flutter"
    kotlin.mkdir(parents=True)
    (kotlin / "MainActivity.kt").touch()
    manifest = main / "AndroidManifest.xml"
    manifest.write_text(
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
        '<application><activity android:name=".MainActivity" android:exported="true"/>'
        '</application></manifest>')
    gradle = root / "android/app/build.gradle.kts"
    gradle.write_text('''android {
    defaultConfig {
        applicationId = "com.example.tradelab_flutter"
        minSdk = flutter.minSdkVersion
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}
''')
    source = (APP / 'pubspec.yaml').read_text()
    staged = ep39_profile.product_manifest(source)
    (root / 'pubspec.yaml').write_text(staged)
    label = 'TradeLab Engineering Preview 39'
    with patch.object(prepare, 'FULL_REPLAY_LABEL', label):
        prepare.host(root, full_replay=True, research=True)
    public = broker.prepare(root, 'https://' + broker.REGISTERED_VERCEL_HOST,
                            broker.REGISTERED_VERCEL_SIGNER)
    config = broker.one(gradle.read_text(), '    buildTypes {', '''    buildTypes {
        getByName("profile").apply {
            signingConfig = signingConfigs.getByName("brokerPreview")
            isDebuggable = false
        }''')
    gradle.write_text(config)
    tag = broker.TAG
    app = ET.parse(manifest).getroot().find('application')
    services = {s.get(tag+'name').split('.')[-1]: (s.get(tag+'process'), s.get(tag+'exported'))
                for s in app.findall('service')}
    checks = {
        'identity': public['package'] == 'com.tradelab.integratedpreview.ctrader'
                    and config.count('applicationId = "' + public['package'] + '"') == 1,
        'signing_config_only': config.count('signingConfigs.getByName("brokerPreview")') == 2
                    and 'getByName("debug")' not in config and 'isDebuggable = false' in config,
        'label': app.get(tag+'label') == label,
        'services': len(app.findall('service')) == 2 and services == {
            'PreviewFullReplayService': (':full_replay', 'false'),
            'PreviewQuantResearchService': (':quant_research', 'false')},
        'cleartext_and_backup_disabled': all(app.get(tag+k) == 'false'
                                            for k in ('usesCleartextTraffic', 'allowBackup')),
        'scope': public['scope'] == 'accounts',
        'test_isolation': 'integration_test:' not in staged and 'integration_test:' in source,
        'source_unchanged': source == (APP / 'pubspec.yaml').read_text(),
    }
    if not all(checks.values()):
        raise RuntimeError([name for name, passed in checks.items() if not passed])
    return dict(scope='temporary template only, no compilation or device access',
                label=label, application_id=public['package'], checks=checks,
                previous_code_floor=broker.EP38_ARM64_CODE, candidate_code=None,
                installed_signer_verified=False, apk_built=False)


if __name__ == '__main__':
    with TemporaryDirectory() as temp:
        print(json.dumps(rehearse(Path(temp)), indent=2))
