"""Check the isolated source manifest and compile the app-only classes, without packaging."""
from pathlib import Path
import subprocess
import sys
from xml.etree import ElementTree
from stage_fixture import stage
from stage_caller import caller

here = Path(__file__).resolve().parent


def check(root):
    tag = "{http://schemas.android.com/apk/res/android}"
    if root.attrib.get("package") != "com.tradelab.storageprobe.ep39" or tag+"sharedUserId" in root.attrib:
        raise ValueError("unexpected UID or package")
    if [child.tag for child in root] != ["uses-sdk", "application"]:
        raise ValueError("unexpected permission or component")
    app = root.find("application")
    if (any(app.get(tag+k) != "false" for k in ["debuggable", "allowBackup", "usesCleartextTraffic"])
            or [c.tag for c in app] != ["activity"] or app[0].get(tag+"name") != ".ProbeActivity"
            or root.findall(".//data") or app.get(tag+"name")):
        raise ValueError("unexpected app surface")


if __name__ == "__main__":
    archive, sdk, folder = map(Path, sys.argv[1:])
    check(ElementTree.parse(here/"AndroidManifest.xml").getroot())
    folder.mkdir()
    stage(archive, folder/"vendor")
    (folder/"caller").mkdir()
    caller(archive, folder/"caller")
    files = [here/f for f in ("ProbeActivity.java","Probe.java","DefaultStore.java","LegacyBridge.java")]
    subprocess.run(["java","-m","jdk.compiler/com.sun.tools.javac.Main","-proc:none","-cp",sdk,
                    "-d",folder,*files,*(folder/"vendor").glob("*.java"),*(folder/"caller").glob("*.java")], check=True)
    print("PASS independent manifest and compilation only")
