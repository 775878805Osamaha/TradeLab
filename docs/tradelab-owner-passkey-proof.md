# Trusted-owner passkey proof (unmounted)

This builds the verifier behind a future self-service cTrader flow. It does **not** enroll the user, expose an HTTP route, change Vercel, or authorize a broker. Without an existing, privately enrolled owner credential the service is closed. The pre-existing manual owner invitation path still works. Android App Links is a separate signed-package gate, not the human's identity.

## Actual invariants tested here

- The pinned SimpleWebAuthn server verifies real ES256 assertions, device user verification, actual RP ID, HTTPS origin, and challenge; the configured discoverable passkey ID and any userHandle in the assertion must match the private current owner record. Options do not disclose the pinned credential ID.
- Redis consumes one short-lived browser challenge atomically before verification. A second CAS bound to the exact enrolled owner epoch, record revision, account and credential fences revocation and competing zero-counter authenticators. Redis TIME prevents write receipts for an expired challenge, and KEEPTTL cannot extend enrollment.
- Only the in-process original proof object is usable once by the server-only authorization-state adapter. Clones/raw browser data cannot mint a redirect. The resulting cTrader URL restricts scope to accounts, pins the registered callback and stores a short signed state carrying the owner epoch. Exact-host callback rechecks same enrolled owner/account/epoch before allowing the existing provider exchange path.
- Real isolated loopback Redis plus two separate proof instances and actual signed WebAuthn fixtures pass. None of these tests phones home, installs an owner credential, calls an OAuth provider, or establishes Android or hosted Redis acceptance.

## How this reaches the app

An operator-approved passkey enrollment and protected device/browser admission must be added before exposing any browser options path. Do not expose a public enrollment, challenge mint, raw invite, or operator endpoint. Before deployment, the prebuilt function's reviewed runtime manifest must explicitly include any new WebAuthn dependencies, and isolated artifact tests must prove imports and disabled-by-default behavior without repository node_modules. Real Android Chrome/passkey, registered-host OAuth callback, App Links and companion device proof require their own acceptance checks. Selecting from more than one eligible DEMO account after provider approval still needs a protected scoped chooser; this proof intentionally admits only an already pinned DEMO identity.

References: [SimpleWebAuthn Server](https://simplewebauthn.dev/docs/packages/server/) and [public-key request options](https://developer.mozilla.org/en-US/docs/Web/API/PublicKeyCredential/parseRequestOptionsFromJSON).

## Android handoff contract (local candidate; not released)

The self-service build flag is separate from the owner-data flag. When both
are enabled and Android verifies the installed application link, the account
center reads the exact origin's `/auth/ctrader/preview34/owner-connect/readiness`.
That response must declare the versioned protocol, accounts-only access,
DEMO-only data and required passkey user verification. The current public
deployment does not serve this route and the application fails closed; it
does not switch to a manual invitation after rejecting readiness.

A qualified build opens only `/auth/ctrader/preview34/owner-connect` in the
external browser. The URL's fragment carries a public PKCE challenge, not
an authorization or PIN. This must enter the enrolled-owner verifier and
must not open provider OAuth before a fresh signed proof with user
verification. The short-lived verifier remains in the app's secure store;
active app session credentials do not enter it. A pending manual session
cannot be restored in self-service mode. A fixture verifies pending proof is
persisted before launch and erased before one-time redeemption after restart.

The standalone Vercel output builder rejects any addition to its audited
mount set, including this future endpoint. Browser admission, a trusted
operator enrollment surface, positive exact-origin hosted validation
and Android package validation are still gates. Local integration fixtures
do not authorize anyone and are not evidence of a linked broker account.


## Private enrollment implementation

Unbundled scripts now implement a one-time registration ceremony followed by a
different live assertion with user verification. The exact RP/origin and
admitted operator installation, release, authorization epoch, owner, and DEMO
VIEW account are pinned. Only a successful signed assertion can install the
public credential; Redis atomically checks expiry, the same current operator
authority, and no previous record. The authority itself is an operator
provisioning input, not created by these scripts. They do not mount URLs or
enable the app build flag.

Testing covers signed ES256 attestation-object and authentication fixtures,
revocation, duplicate/stale proof, wrong origin, no UV, cross-origin context,
and real isolated Redis; this is not the hosted owner enrollment. An approved
operator control plane and browser at the exact origin remain necessary before
using the owner flow. See [SimpleWebAuthn server verification](https://simplewebauthn.dev/docs/packages/server).


Private custody now maintains a permanent revisioned installation record. The
controlled operator grants an expiring registration epoch only after release
qualification; retrying the same operation does not extend it. Enrolling
requires that both the current authority and the durable armed custody record
still match. Retirement revokes the registration epoch and replaces the key's
enrollment with a permanent disabled tombstone. That denies pending passkey
registration, stale callbacks, and future use of this passkey. This is not
revocation of an already linked broker or mobile session. No HTTP handler,
deployment configuration, or live custodian credentials are provided.


An unbundled Request-to-Response fixture now exercises the Android readiness
contract and the subsequent same-origin browser challenge, across the existing
WebAuthn proof and signed OAuth callback boundary. Even a successful signed
assertion can only return a URL containing the unusable fixture client ID.
The fixture rejects non-Boolean or revoked test admission, wrong origin,
unbound app intent, stale/challenge reuse and nonfixture destinations. It does
not start a network listener and is explicitly excluded from Vercel packaging.
This does not qualify the owner browser admission or OAuth with real accounts.
