# Offline verifier delta for 592001

Source b80486f9 unchanged. Apply verifier.patch with patch -p1 --fuzz=0 to a private copy of ep39_delivery.py only. Original SHA256 828a7bad10235d8cde2c156f49c1d802f70e7abb4aeec52442e862d872b0b034. Patched SHA256 37ccb69a84cb91b23ffc1b88e213051e08dd5b087f826814f3ca2ffb57c66922. Verify both before placing the copy first on the handoff import path. Run python test_inventory.py alongside the patched copy and elf.json. The test replays hashes, not the real signed archive. Preserve all other checks.

Run 51188614118 job 158101575594 emitted the 12 ELF digests in elf.json. Proof 51201471789 job 158145354778 independently built only :jni:externalNativeBuildRelease with the locked pub jni 1.3.0 (archive d8a582a3d24d7445b96497f9b0a02c6b12d58f3d8100135c35f5b0d4a6e8fdc6, LICENSE 08a004aa8956c3cf3b24f7f69c966247233953e18e6afaa61191ea47b7eb70f6). ARM64 libdartjni.so matched. No APK retained. No redispatch authorized.
