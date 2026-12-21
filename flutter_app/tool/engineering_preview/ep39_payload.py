"""Inspect the exact unsigned runtime ZIP in the no-APK qualification job."""
from hashlib import sha256
from pathlib import PurePosixPath
import re
from stat import S_ISLNK
from zipfile import ZipFile

EXCLUDED = {"nautilus_trader", "nautilus-trader", "ensurepip", "pip", "orjson", "freqtrade", "vectorbt", "site-packages", "dist-packages"}


def inventory(archive):
    with ZipFile(archive) as payload:
        items = payload.infolist()
        if not 0 < len(items) <= 3200 or sum(i.file_size for i in items) > 96 << 20:
            raise ValueError("invalid runtime size")
        seen = set()
        native = {}
        notice = None
        module_hashes = {}
        for item in items:
            path = PurePosixPath(item.filename)
            if (item.filename in seen or item.filename != path.as_posix()
                    or not re.fullmatch(r"(python|modules)(/[A-Za-z0-9_.+@-]+)+", item.filename)
                    or ".." in path.parts or S_ISLNK(item.external_attr >> 16)
                    or item.flag_bits & 1):
                raise ValueError("invalid runtime member")
            seen.add(item.filename)
            for part in path.parts:
                name = part.lower()
                if any(name == p or name.startswith((p + ".", p + "-")) for p in EXCLUDED):
                    raise ValueError("excluded distribution in runtime")
            if path.suffix.lower() in {".whl", ".pyc", ".zip", ".egg", ".apk"}:
                raise ValueError("opaque nested distribution")
        if payload.testzip() is not None:
            raise ValueError("runtime CRC mismatch")
        for item in items:
            data = payload.read(item)
            if item.filename == "python/lib/python3.14/LICENSE.txt":
                notice = sha256(data).hexdigest()
            if item.filename.startswith("modules/"):
                module_hashes[item.filename] = sha256(data).hexdigest()
            if data.startswith((b"PK\x03\x04", b"PK\x05\x06")):
                raise ValueError("nested ZIP signature")
            if data.startswith(b"\x7fELF") and not item.filename.endswith(".so"):
                raise ValueError("unexpected ELF location")
            if item.filename.endswith(".so"):
                if (len(data) < 64 or data[:6] != b"\x7fELF\x02\x01"
                        or int.from_bytes(data[18:20], "little") != 183):
                    raise ValueError("non-ARM64 Python extension")
                native[item.filename] = sha256(data).hexdigest()
        return {"python_license_sha256": notice, "project_hashes": module_hashes,
                "runtime_crc_verified": True, "excluded_package_paths": sorted(EXCLUDED),
                "extension_sha256": native, "inspected_member_count": len(items)}
