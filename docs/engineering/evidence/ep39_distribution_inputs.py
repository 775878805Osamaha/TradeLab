"""Offline checks on exact reviewed public input files. No assembly, installs or private data."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import sys
from zipfile import ZipFile

D = Path(__file__).resolve().parent
JCIP = ["GuardedBy", "Immutable", "NotThreadSafe", "ThreadSafe"]


def verify(folder):
    def pinned(file, pin):
        data = (folder/file).read_bytes()
        if sha256(data).hexdigest() != pin:
            raise ValueError(file)
        return ZipFile(BytesIO(data))

    def equal(a, b):
        if a != b:
            raise ValueError("distribution input drift")

    with ZipFile(D/"THIRD-PARTY-NOTICES.zip") as bundle:
        dist = pinned("arm64", "2f6bb4700dbb8393e7e65649dc11c4f62a1e2cd5f16ce952b45b82c3d07ea630")
        android = pinned("flutter_jar", "ebcc4cca64373efba4603f61d3fe2626aa5b5aa2b0154db9bd30a9acf3050f9f")
        native = pinned("engine-jar", "2457f188f3d765c16e38f6de59cae5e2884d7e3057a264699ba07d42102cf1bc")
        sky = pinned("sky", "38d5df22f53306ae0cbf57e55dd6f5c1ff0ada4e4b0346d8e64fca105eb0182b")
        equal(bundle.read("engine/LICENSE.flutter_jar_zip.md"), dist.read("LICENSE.flutter_jar_zip.md"))
        equal(bundle.read("engine/sky_engine-LICENSE.txt"), sky.read("sky_engine/LICENSE"))
        merged = ZipFile(BytesIO(dist.read("flutter.jar")))
        files = {n: sha256(jar.read(n)).hexdigest() for jar in (android, native)
                 for n in jar.namelist() if n.endswith((".class", ".so"))}
        equal(files, {n: sha256(merged.read(n)).hexdigest() for n in merged.namelist() if not n.endswith("/")})
        equal(sum(k.endswith(".class") for k in files), 454)
        equal(sum(k.endswith(".so") for k in files), 2)
        jsr = pinned("jsr", "766ad2a0783f2687962c8ad74ceecc38a28b9f72a2d085ee438b7813e928d0c7")
        src = pinned("jsr-src", "1c9e85e272d0708c6a591dc74828c71603053b48cc75ae83cce56912a2aa063b")
        names = sorted(n for n in src.namelist() if b"Brian Goetz" in src.read(n))
        equal(names, ["javax/annotation/concurrent/"+s+".java" for s in JCIP])
        credit = bundle.read("native/GuardedBy-ATTRIBUTION.txt")
        for name in names:
            equal(name[:-5]+".class" in jsr.namelist(), True)
            equal(name.encode() in credit, True)
            equal(src.read(name).split(b"*/", 1)[0]+b"*/" in credit, True)
        return dict(engine_classes=454, native_libraries=2, jcip=names,
                    combined_payload_sha256=sha256(json.dumps(files, sort_keys=True).encode()).hexdigest(),
                    notices_sha256=sha256(bundle.read("engine/sky_engine-LICENSE.txt")).hexdigest())


if __name__ == "__main__":
    print(json.dumps(verify(Path(sys.argv[1])), indent=2))
