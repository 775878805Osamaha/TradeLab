# EP39 guarded profile input evidence

Source a651c9ed · [profile job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51058070034/job/157646955222) · [original ZIP](https://github.com/775878805Osamaha/TradeLab/actions/runs/51058070034/artifacts/17546537395). ZIP SHA256 e6c46c0f4af2a6440f5f27b4c602bcedff2f5a33e084f3c07284d2482af1a835 matched the runner digest. SHA256SUMS refers to the 13 original ZIP members, all checked. Selected JSON receipts are archived here without changes.

[SBOM](product.cdx.json) includes 317 top-level source inputs, not installed package contents. Reconciled 52 Maven and 67 hosted Pub names and versions against the [OSV snapshot](osv.json). No advisory IDs returned for those queries. Checked 48 binary hashes against [actual inputs](binaries.json), with four metadata selectors. Separate shaded Protobuf 4.33.6 runtime check passed alongside bidirectional JVM compatibility and six negative cases. Native inputs remain scoped to static review.

The [register](product-licenses.csv) records upstream metadata. The [product bundle](THIRD-PARTY-NOTICES.zip) supersedes the candidate archive for staging. SHA-256 6ee68038e59150bec3f9cf3ce23e078aa0c5aa1c488e0acb03c766931e230fb7. Retain all 157 entries including the Apache terms, shaded Protobuf 4.33.6 BSD text and modified plugin attribution. The guard now checks commit acknowledgement on the background thread. The SBOM distinguishes the upstream archive from six staged files, the guard generator and the product notice ZIP. The original SHA256SUMS only describes the original runner archive.

The two Flutter modules without direct POM terms were matched against the pinned engine distribution (454 embedding classes and both native objects). The original sky_engine/LICENSE (1,331,982 bytes) is bundled. The earlier missing sources URL does not prevent notice matching. Flutter input SHA-256 values for independent comparison

- sky_engine ZIP 38d5df22f53306ae0cbf57e55dd6f5c1ff0ada4e4b0346d8e64fca105eb0182b
- ARM64 profile JAR 2457f188f3d765c16e38f6de59cae5e2884d7e3057a264699ba07d42102cf1bc
- embedding JAR ebcc4cca64373efba4603f61d3fe2626aa5b5aa2b0154db9bd30a9acf3050f9f

[Native job](https://github.com/775878805Osamaha/TradeLab/actions/runs/51064332018/job/157668416580) artifact 17548578622 SHA-256 9ff0981598394b33bb2729d76d2991ca78802705a0ce258cd216aca73e6dfd10 contains the [Research](research-links.json) and [Replay](replay-links.json) DT_NEEDED reports. These establish dynamic dependency closure for 60 and 58 objects respectively, not source ownership or static dependency terms. CPython 3.14.11 includes LICENSE.txt. SQLite and _sqlite3 are required for Research. No installed APK was examined.

## CPython extension attribution

Review of the two dependency maps exposed hash extension inputs that do not appear as independent shared libraries. [HACL.txt](HACL.txt) is the verbatim MIT header common to the pinned [CPython 3.14.11 sources](https://github.com/python/cpython/tree/v3.14.11/Modules/_hacl) for Blake2b, Blake2s, MD5, SHA1, SHA2, SHA3 and HMAC. Matched 28 top-level C/header files against upstream Git blob IDs and checked the seven common headers. Retain this notice in the generated archive. Expat and libmpdec notices are in native/Python-3.14.11-license.rst. TradeLab JNI, Python FFI, tape and graph bridge source includes were checked against the dependency reports. No extra direct third-party shared library was identified in these four bridges. This does not certify every statically embedded component.
