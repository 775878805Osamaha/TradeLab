"""EP40 opt-in source overlay. Only operate on a disposable generated host."""
import json
from pathlib import Path
from xml.etree import ElementTree as ET

HERE = Path(__file__).resolve().parent
PACKAGE = "com.tradelab.integratedpreview.ctrader"
ORIGIN = "https://tradelab-ctrader-preview-ro.vercel.app"
RETURN_PATH = "/tradelab-preview34/ctrader-return"
SIGNER = "7cbca427e30f209d05bd20d1b1ffa5ab475c2fcf6866596eb440e2110a9d4468"
BUILD = 590002
ARM64_CODE = BUILD + 2000
TARGET = "lib/engineering_preview/main_preview40.dart"
JAVA_FILES = ("Ep40Protocol.java", "Ep40Device.java")
NS = "com/example/tradelab_flutter"
LABEL = "TradeLab Engineering Preview 40"
TAG = "{http://schemas.android.com/apk/res/android}"
CONFIGURE = """    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)"""
DESTROY = '    override fun onDestroy() {'
WORKER = """    private val ep40Worker = Executors.newSingleThreadExecutor()
    private val ep40Busy = java.util.concurrent.atomic.AtomicBoolean(false)

"""
CHANNEL = """
        MethodChannel(engine.dartExecutor.binaryMessenger, "tradelab.ep40.device")
            .setMethodCallHandler { call, reply ->
                if (call.method !in setOf("proof", "store", "load", "retire", "retiring", "clear", "installation")) {
                    reply.notImplemented()
                    return@setMethodCallHandler
                }
                if (!ep40Busy.compareAndSet(false, true)) {
                    reply.error("DEVICE_BUSY", null, null)
                    return@setMethodCallHandler
                }
                val app = applicationContext
                try {
                    ep40Worker.execute {
                        val result = runCatching { Ep40Device.invoke(app, call.method, call.arguments) }
                        mainHandler.post {
                            ep40Busy.set(false)
                            if (!isDestroyed) {
                                if (result.isSuccess) reply.success(result.getOrNull())
                                else reply.error("DEVICE_UNAVAILABLE", null, null)
                            }
                        }
                    }
                } catch (_: java.util.concurrent.RejectedExecutionException) {
                    ep40Busy.set(false)
                    reply.error("DEVICE_UNAVAILABLE", null, null)
                }
            }"""


def _plain(path):
    if path.absolute() != path.resolve() or path.is_symlink():
        raise ValueError("redirected source")
    return path


def _overlay(root, out):
    app = root / "android/app"
    main = app / "src/main"
    host = json.loads(_plain(out / "host.json").read_text())
    expected = dict(package=PACKAGE, label="TradeLab Engineering Preview 39",
                    ep38_signer_sha256=SIGNER, flutter_build=590001,
                    expected_arm64_version_code=592001, scope_requested="accounts",
                    app_link=ORIGIN + RETURN_PATH)
    if (any(host.get(k) != v for k, v in expected.items()) or
            host.get("signed") is not False or host.get("device_tested") is not False):
        raise ValueError("EP39 receipt mismatch")
    activity = _plain(main / "kotlin" / NS / "MainActivity.kt")
    kt = activity.read_text()
    gradle = _plain(app / "build.gradle.kts").read_text()
    manifest = _plain(main / "AndroidManifest.xml")
    tree = ET.parse(manifest)
    node = tree.getroot().find("application")
    links = node.findall('activity/intent-filter/[@' + TAG + 'autoVerify="true"]/data')
    if (kt != (HERE / activity.name).read_text() or
            kt.count(CONFIGURE) != 1 or kt.count(DESTROY) != 1 or
            'tradelab.ep40.device' in kt or
            gradle.count('applicationId = "' + PACKAGE + '"') != 1 or
            gradle.count('signingConfigs.getByName("brokerPreview")') != 2 or
            'getByName("debug")' in gradle or 'isDebuggable = false' not in gradle or
            node.get(TAG + 'label') != host['label'] or
            any(node.get(TAG + k) != 'false' for k in ('usesCleartextTraffic', 'allowBackup')) or
            len(links) != 1 or len(node.findall('.//intent-filter/data')) != 1 or
            links[0].attrib != {TAG+'scheme': 'https', TAG+'host': ORIGIN[8:], TAG+'path': RETURN_PATH}):
        raise ValueError("unexpected Android host")
    sources = {_plain(main / "java" / NS / name): _plain(HERE / "ep40" / name).read_bytes()
               for name in JAVA_FILES}
    receipt = _plain(out / "ep40-host.json")
    if any(path.exists() for path in [receipt, *sources]):
        raise ValueError("EP40 overlay already present")
    new_kt = kt.replace(CONFIGURE, WORKER + CONFIGURE + CHANNEL).replace(
        DESTROY, DESTROY + '\n        ep40Worker.shutdownNow()')
    ET.register_namespace("android", TAG[1:-1])
    node.set(TAG + "label", LABEL)
    for path, data in sources.items():
        with path.open("xb") as dest:
            dest.write(data)
    activity.write_text(new_kt)
    tree.write(manifest, encoding="utf-8", xml_declaration=True)
    record = dict(host, label=LABEL, flutter_build=BUILD, expected_arm64_version_code=ARM64_CODE,
                  scope="EP40 generated unsigned source only", target=TARGET,
                  attestation_verified=False, installation_verified=False)
    with receipt.open("x") as dest:
        dest.write(json.dumps(record, indent=2) + "\n")


def stage(root, out):
    # Keep all EP39 dependency, guarded plugin, ABI and template gates.
    import ep39_source
    ep39_source.stage(_plain(root), _plain(out))
    _overlay(root, out)


if __name__ == "__main__":
    import sys
    stage(Path(sys.argv[1]), Path(sys.argv[2]))
