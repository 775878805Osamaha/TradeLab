# GO — EP39 PRIVATE BUILD READY

GO — EP39 PRIVATE BUILD READY · Product `b80486f9cf147aefc411a05a4ff90e6ac213d627` only. All four pre-build gates CLOSED. Await explicit owner approval for one private ARM64 EP39 build and encrypted delivery. No build or signing authorized yet.

Package com.tradelab.integratedpreview.ctrader, Android 13 ARM64, Samsung SM-G981U. Private engineering use by owner only. This record supersedes earlier pending recipient and signer entries.

[18/18 synthetic Linux transport checks](https://github.com/775878805Osamaha/TradeLab/actions/runs/51156635083/job/157990787845) at 9c2fc6f0e984decc3f6312cb04cbce9710642a32, also 18/18 locally. Owner-confirmed public PEM hash and independent 48-byte challenge proof matched. Challenge consumed once.

The private verifier checked the canonical manifest, recipient, ciphertext and exact source before constant-time comparison of the hash of the returned 64-character proof with its previously retained commitment. The consumed marker is private. The owner supplied the phone output. No independent device attestation, APK transfer or production credentials were involved. The sender used RSA-OAEP with SHA-256 and AES-256-GCM. The local public certificate passed the final binding check. Do not reuse this challenge.

## Exact inputs and execution boundary

- Use a clean product checkout of b80486f9cf147aefc411a05a4ff90e6ac213d627. [Product pins](../product-592001/candidate.sha256) and [workflow and native evidence](../EP39-SOURCE-BOUNDARY.md). Rechecked all eight jobs across the four successful push runs. Skips remain excluded. The seven intervening commits through ed40c9a6 changed documentation and the inert-only workflow. No product changes.
- Keep the [protected signer comparison](https://github.com/775878805Osamaha/TradeLab/actions/runs/51074632765/job/157703763283) and reviewer protection. No signing permission changes. Require separate owner build approval. Do not run a legacy recipient upload.
- On the private workstation use the [offline adapter](https://github.com/775878805Osamaha/TradeLab/blob/9c2fc6f0e984decc3f6312cb04cbce9710642a32/docs/engineering/evidence/recipient-v2/bound_transport.py) SHA-256 213a1027af52666316528c131ae8331b185362af61b57c30075d6de0751e99bf and its phone_receiver.py from 9c2fc6f0e984decc3f6312cb04cbce9710642a32, outside the product tree. Load ep39_delivery.py and dependencies from the exact candidate. Use the protected build provenance SHA as source. Revalidate recipient before assembly and handoff. Current certificate expires 2027-01-21 19:51:22 UTC. Requalify if expired, lost or changed.
- Only after approval and assembly call bound_transport.handoff(cert, source, output, signed=signed, sdk=sdk) with absolute private paths, restricted parent and fresh 0700 output. sdk is the trusted Android build-tools directory. Require candidate verification of package, version, signer, alignment, native contents and notices. Never use the fixture flag for a package. Transmit only encrypted CMS and canonical manifest privately. Authenticate the returned manifest digest separately. Reject any mismatch. The phone challenge helper only accepts fixtures.
- After authorization inspect the signed artifact and final notices, then privately seal for the proven recipient. Verify recovery before installation. Samsung upgrade from 582001 to 592001, EP38 data preservation, installed App Links and device performance remain untested.

P06-29 diagnostic branch 711c2930 remains isolated. No main merge, publication, live trading or change to cTrader scope. AHV10 BLOCKED_SOURCE_MISSING.
