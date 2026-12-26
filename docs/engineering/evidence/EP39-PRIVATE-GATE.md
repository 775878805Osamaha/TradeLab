# Private candidate contract

## Current decision · 2026-12-22

[Protected signer](https://github.com/775878805Osamaha/TradeLab/actions/runs/51074632765/job/157703763283) · [Inert CI](https://github.com/775878805Osamaha/TradeLab/actions/runs/51083853377/job/157735717243). Certificate comparison passed. The earlier EP38 recipient is unavailable and must not be used. Any older request to approve that signer comparison or recover that recipient is superseded. [Proposed private route](recipient-v2/README.md). 12/12 synthetic Linux recipient checks passed locally and on GitHub at bf0707b1258cf1963d3d607631c766b175849514 using the byte-pinned sender. CI job 157735717243 ran all 12. No owner device, real recipient or package tested. Route approval, live enrollment, recipient possession and verified private handoff remain open. NO-GO.

## Historical notes

The real build is disabled. No signing secret or public artifact upload is part of the current rehearsal. The separate [workflow](../../../.github/workflows/ep39-private-preflight.yml) only tests non-installable data.

## Profile and source

Only integration/ai-quant-lab is permitted by the observed ctrader-signing branch policy. A named required reviewer exists. Prevention of self-review was off at observation. Confirm the effective policy immediately before any future activation. Do not change it or rely on the EP38 private branch. No build activation until explicit authorization naming the exact reviewed source SHA. Reject an advanced branch, reruns, unsigned alternate inputs and a failed, cancelled or incomplete required run.

The 3.50.3 Linux SDK release index and Temurin 17.0.21.1+2 release provide the pins in ep39_sdk.sh. The Android platform 36 r02 and 35.0.0 verifier tools are independently downloaded. Their presence does not establish the actual selected compile SDK. The NDK r27d, CPython 3.14.11 and Gradle 9.5.0 pins apply to the tested paths. The isolated profile job no longer uses the Flutter composite with a floating cache dependency. Other test workflows still can.

## Future protected step

- Run the protected job only for a one-time reviewed source on the authorized branch with ctrader-signing. Verify an independently confirmed recipient certificate fingerprint and recovery access before signing. Do not reuse an EP38 recipient by assumption.
- Apply the exact product pubspec and strict locks to the generated source. Inspect merged manifests, verify the actual profile compiler and plugin outputs against the reviewed tools and notices, include the final attribution bundle and verify state preservation. Refuse all unresolved holds.
- Preserve the public EP38 history anchor separately from APK signing. Compare both neutral and owner-enabled archives. Refuse drift in JNI, source modules, ABI, archive and the signed history trust digest.
- Check the keystore public certificate against EP38 privately, never print passwords, sign once only after explicit owner approval, then verify the canonical TradeLab-EP39-592001-arm64-v8a.apk via ep39_delivery.verify_apk plus forbidden payload, DEX, merged permissions, owner link and notice review. The checker is unexecuted on APKs.
- Only the verified bytes may enter private transport. Bind the manifest to the approved source, plaintext and ciphertext SHA256, byte count and recipient. Authenticate the manifest independently. No plaintext artifact, public release, long-lived private key or public storage links. A GitHub login is not access control for this repository.
- On the authorized private workstation, authenticate the manifest before decryption. Recheck identity and payload after recovery before offering the installable APK directly in a private channel. The encrypted container is never the user deliverable. Stop on any failure and retain the existing installation.

[Post-build acceptance](EP39-SAMSUNG.md) is entirely pending.

## 2026-12-22 · Protected state

GitHub environment metadata for ctrader-signing showed one required reviewer, self-review prevention false, admin bypass disabled, custom branch integration/ai-quant-lab only. No permission changes. Reviewer configuration does not establish approval. The [historical EP38 job](https://github.com/775878805Osamaha/TradeLab/actions/runs/50635332235/job/156243171630) contains 582001 and the same certificate digest pinned by ep39_source.py. It cannot attest a current private key. No protected key or owner data accessed.

[Private fixture](https://github.com/775878805Osamaha/TradeLab/actions/runs/51067285381/job/157678532547) ran six coverage and seven delivery tests. Output rejects pre-existing locations, checks canonical bytes and an independent manifest digest, certificate date interval, hashes and recipient, then verifies recovered inert data. No production recipient or installable file. Obtain a protected signer comparison with EP38, review the exact source and confirm recipient and recovery on an authenticated private channel before authorizing a build. Keep signing, material verification and actual delivery disabled until separate approval. Never send credentials in chat.

## 2026-12-22 · OWNER_ACTION_REQUIRED

Owner authorized only the public certificate comparison and the same EP38 recipient after verification. Public recipient PEM matched 386bf543688b45c03b72a08c14d947277d44d6df0563599c73c24eb1a2990c05 from 2dd89f5b. Valid through 2027-01-19 11:24:38 UTC. Encrypted [inert challenge](EP39-RECIPIENT-CHECK.md) with AES-256-GCM and RSA OAEP SHA-256 using ep39_delivery.seal. Proof requires the original recipient to decrypt the nonce locally and return only its SHA-256. Validate the second hash in the instructions. Never transfer a private key. If access was lost, keep the gate closed and request a new public recipient through a separately authorized channel.

[Certificate-only run](https://github.com/775878805Osamaha/TradeLab/actions/runs/51074632765) targets c2431573. It has no checkout, repository permissions, signing, publishing or build steps. It is limited to the original push and first run. Environment ctrader-signing allows only integration/ai-quant-lab, admin bypass disabled, one required reviewer 775878805Osamaha, self-review prevention off. The reviewer must use Review deployments for this run alone. A pending request is not a pass. Do not rerun this one-shot comparison as a skipped job. Actual package signing and release remain disabled.
