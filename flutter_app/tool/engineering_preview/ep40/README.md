# Android device bridge for EP40

The optional `ep40_source.stage(root, out)` runs the existing source qualification on a disposable generated Full Replay and Research host, then layers in these two Java files and a serial MethodChannel on MainActivity. The inherited lock, package, certificate digest, App Link, services, Gradle signing settings and no-backup policy remain intact. Existing EP39 generation has no dependency on this overlay. The separate unsigned source receipt records the intended Flutter target `lib/engineering_preview/main_preview40.dart`, base build 590002 and ARM64 code 592002. No build or signing workflow is added.

## Local contract

`tradelab.ep40.device` accepts exact argument sets. Binary strings use canonical unpadded base64url. The three 32-byte values are distinct types of data, a server nonce, an app verifier digest and an opaque rotating reference. No broker tokens or private keys belong on this channel.

| Operation | Arguments | Result |
|---|---|---|
| installation | none | Reports fresh, incomplete, bound or disconnected after record validation. No key material or device ID is returned. |
| proof | operation (pair, resume or disconnect), challenge, appChallenge | keyId (SPKI SHA-256), signature (DER ECDSA) and chain (leaf-first DER certificates) |
| load | none | Current reference or null |
| store | expected (nullable), reference | True on an authenticated compare-and-swap with a fresh reference |
| retire | expected | Seal a pending disconnect before remote revocation. Resume disabled even after process restart |
| retiring | none | True if an authenticated pending disconnect must be retried |
| clear | expected | True on replacement with an authenticated tombstone after confirmed server disconnect |

The P-256 key signs the UTF-8 lines below joined by a single LF, without a final newline. Values occupy the last three lines in order.

```text
tradelab.ep40.device.v1
https://tradelab-ctrader-preview-ro.vercel.app
<operation>
<challenge>
<appChallenge>
```

A sealed disconnect record rejects delayed initial stores, new pair proofs and automatic enrollment. An existing signing alias without a record also blocks new pair proofs. Both cases require separate owner reconciliation. There is no key replacement or implicit account reauthorization.

First pairing passes the decoded server challenge into Android Key Attestation once. A retry must preserve that original challenge association on the server or enter an explicit recovery flow. Existing keys never acquire a fresh attestation merely by signing another nonce. The caller must validate server approval before storing or clearing a reference. A lost acknowledgement requires server reconciliation. An unreadable record or key fails closed. AES-GCM authenticates the stored reference against the installation key ID, package, origin and schema. Server-side one-time use and revocation are still required to reject old file snapshots.

## Independent release checks

The runtime guard requires API 31+, the intended non-debuggable main process, secure unlocked device and hardware security levels. These checks do not authenticate a person. A trusted server must verify the attestation path, current official roots and revocation state, extension placement, original challenge, attested package/version/signer, hardware origin and capabilities, verified locked boot and patch policy. It must independently check every signature, nonce expiry, operation, verifier and session binding, owner approval, WebAuthn UV and Demo VIEW entitlement. No device enrollment, trading, OAuth or network calls are performed by the generator.

Host JVM tests use ephemeral software keys with stub certificate bytes and an in-memory backend. A real Android test must cover OS Keystore behavior, signed in-place update from EP39, background/foreground lock transitions, process death, interrupted writes, replay, lost device recovery and confirmed disconnect.

- [Android Key Attestation](https://developer.android.com/privacy-and-security/security-key-attestation)
- [Android Keystore](https://developer.android.com/privacy-and-security/keystore)
- [AtomicFile](https://developer.android.com/reference/android/util/AtomicFile)
