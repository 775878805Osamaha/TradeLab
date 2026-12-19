# Android Quant: optional native payload qualification

Source profile: prepare.py --full-replay --research. This adds one non-exported
worker in :quant_research alongside Replay. Prior release configurations do
not opt into Python SQLite and remain unchanged. No APK was built.

- Exact official [Python 3.14.11 Android archive](https://www.python.org/ftp/python/3.14.11/python-3.14.11-aarch64-linux-android.tar.gz),
  the existing release pin 7d4ee7897a964d7045a4f0938d19491583a5e747165d69ad25dfa038189e8ab4.
  Embedded Python retains its bundled LICENSE.txt (PSF license).
- SQLite 3.53.4 is in the approved prefix's sqlite3.h.
  [SQLite is dedicated to the public domain](https://www.sqlite.org/copyright.html).
- Android [NDK r27d](https://developer.android.com/ndk/downloads/revision_history),
  revision 27.3.13750724. Existing flags enforce API 24 and 16-KiB LOAD
  alignment for TradeLab JNI and the existing Pine and Replay C.
- The pinned upstream _sqlite3 extension needs libsqlite3_python.so, not
  Android's private system SQLite. The official engine ELF is ARM64/API 21
  but contains one DT_RUNPATH of /usr/local/lib. The existing no-RUNPATH
  policy rejected it. This profile verifies the exact raw hash, removes that
  one ELF entry, retains the terminating entry and segment layout, then
  verifies the fixed normalized hash and the full existing ELF policy. No
  default ELF rules change and no aliases to platform SQLite are allowed.
- The extension remains byte-identical, ARM64/API 24, 16-KiB aligned;
  dependency closure, SONAME and expected native exports are audited.
- Research project inventory is explicit. No datasets, Holdout, credentials
  or private strategies are bundled. The research source fingerprint does
  not depend on the synthetic Replay import scope.
- Static source composition also applies the existing cTrader packaging
  transform locally using only its public registered metadata; it preserves
  both private services, checks the integrated ID and accounts scope, and
  does not contact the gateway, load signing secrets or sign anything.

Run bash flutter_app/tool/engineering_preview/verify_android_quant_native.sh
<ndk> <pinned-prefix> <fresh-output>. The gate cross-compiles actual AArch64
native libraries, drives both host-generation modes using an isolated source
template, audits the declared services and native/CPython inventory, and
imports the exact staged project closure in isolated Linux CPython. It does
not run Bionic, start an Android process or test SQLite on a phone.

On Samsung Android 13 ARM64, after explicit APK authorization only: confirm
extension import and WAL; signed archive admission and bounded desk research;
close/reopen without re-execution; worker death/restart; separate Replay/Pine
regression; first/steady request times; native RSS and process limits. The
test package must not grant new broker/trading capabilities.
