"""Derive owner-enabled runtime digest from the verified neutral ZIP, no keys or APK."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import sys
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

from ep39_delivery import MEMBER, ANCHOR, require
from ep39_native import verify
from ep39_payload import inventory


def derive(path, report, mode):
    verify(report, mode)
    require(sha256(path.read_bytes()).hexdigest() == report["runtime_sha256"])
    target = BytesIO()
    with ZipFile(path) as original, ZipFile(target, "w") as output:
        require(MEMBER not in original.namelist())
        for name in sorted(original.namelist()+[MEMBER]):
            payload = bytes.fromhex(ANCHOR) if name == MEMBER else original.read(name)
            output.writestr(ZipInfo(name, (1980,1,1,0,0,0)), payload, compress_type=ZIP_DEFLATED)
    info = inventory(target)
    require(info["project_hashes"] == dict(report["project_hashes"],
                **{MEMBER:sha256(bytes.fromhex(ANCHOR)).hexdigest()}))
    require(info["inspected_member_count"] == report["runtime_members"]+1)
    for key in ("extension_sha256", "python_license_sha256"):
        require(info[key] == report[key])
    return {"mode":mode, "scope":"predicted zip with public owner digest only",
            "neutral_sha256":report["runtime_sha256"],
            "runtime_sha256":sha256(target.getvalue()).hexdigest(),
            "members":info["inspected_member_count"],"anchor_sha256":ANCHOR}


if __name__ == "__main__":
    root, path, mode = sys.argv[1:]
    root = Path(root)
    result = derive(Path(path),json.loads((root/f"{mode}-abi-evidence.json").read_text()),mode)
    (root/f"{mode}-owner.json").write_text(json.dumps(result,indent=2)+"\n")
